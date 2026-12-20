//! Lighthouse's performance metrics without a browser (design 6.5, tier 3): Lantern, the load
//! simulator Lighthouse and Chrome DevTools use (bundled, `assets/lantern.js`), run in QuickJS on
//! the dependency graph lfm knows exactly (`lantern_driver.js` builds its inputs).
//!
//! One QuickJS context per worker thread holds Lantern, compiled to bytecode once per process:
//! Lantern keeps no state between pages, so every page reuses it.

use rquickjs::{Context, Function, Module, Runtime};
use std::cell::RefCell;

const LANTERN: &str = include_str!("../assets/lantern.js");
const DRIVER: &str = include_str!("lantern_driver.js");

/// The bundle and the driver as one module, its bytecode written once.
fn bytecode() -> &'static [u8] {
    static BYTES: std::sync::OnceLock<Vec<u8>> = std::sync::OnceLock::new();
    BYTES.get_or_init(|| {
        let rt = Runtime::new().expect("a QuickJS runtime");
        let ctx = Context::full(&rt).expect("a QuickJS context");
        // The bundle declares `var Lantern`: in a module that is the module's own, so it is made
        // global for the driver.
        let source = format!("{LANTERN}\nglobalThis.Lantern = Lantern;\n{DRIVER}");
        ctx.with(|ctx| {
            Module::declare(ctx.clone(), "lfm:lantern", source)
                .and_then(|m| m.write(rquickjs::WriteOptions { strip_source: true, strip_debug: true, ..Default::default() }))
                .unwrap_or_else(|e| {
                    let m = ctx.catch();
                    panic!("Lantern does not compile: {e} {}", m.as_exception().and_then(|x| x.message()).unwrap_or_default())
                })
        })
    })
}

thread_local! {
    static ENGINE: RefCell<Option<(Runtime, Context)>> = const { RefCell::new(None) };
}

/// The thread's Lantern, loaded on first use.
fn engine() -> rquickjs::Result<(Runtime, Context)> {
    if let Some(e) = ENGINE.with(|e| e.borrow().clone()) { return Ok(e); }
    let rt = Runtime::new()?;
    rt.set_memory_limit(256 << 20);
    let ctx = Context::full(&rt)?;
    ctx.with(|ctx| -> rquickjs::Result<()> {
        // SAFETY: the bytes are QuickJS's own bytecode of the module above, written by this build.
        let (_, done) = unsafe { Module::load(ctx.clone(), bytecode()) }?.eval()?;
        done.finish::<()>()
    })?;
    ENGINE.with(|e| *e.borrow_mut() = Some((rt.clone(), ctx.clone())));
    Ok((rt, ctx))
}

/// The metrics of one load (the driver's JSON in, its JSON out).
pub(crate) fn simulate(model: &str) -> Result<String, String> {
    let (_rt, ctx) = engine().map_err(|e| format!("Lantern does not start: {e}"))?;
    ctx.with(|ctx| {
        let run: Function = ctx.globals().get("lfmLantern").map_err(|e| e.to_string())?;
        run.call::<_, String>((model,)).map_err(|e| {
            let m = ctx.catch();
            let why = m.as_exception().map(|x| format!("{} {}", x.message().unwrap_or_default(), x.stack().unwrap_or_default().lines().next().unwrap_or("").trim())).unwrap_or_else(|| e.to_string());
            format!("Lantern failed on this page: {why}")
        })
    })
}

// ── The load lfm knows ──
//
// Costs of the observed main thread, in milliseconds on a desktop-class CPU (Lighthouse's
// simulation multiplies them by its mobile slowdown), calibrated against Lighthouse 12.8 on
// Chrome's own traces of the same pages.
const PARSE_MS_PER_KB: f64 = 0.08;
const STYLE_MS_PER_ELEMENT: f64 = 0.02;
const CSS_MS_PER_KB: f64 = 0.02;
const PAINT_MS_PER_ELEMENT: f64 = 0.008;
const REPAINT_MS: f64 = 1.0;
const COMPILE_MS_PER_KB: f64 = 0.03;
/// QuickJS's work units (about 10 000 operations each) as V8 runs them.
pub(crate) const MS_PER_WORK: f64 = 0.01;
/// How much slower Lighthouse's phone runs the main thread (its mobile CPU slowdown, as the
/// driver's `MOBILE` settings give it).
pub(crate) const PHONE_SLOWDOWN: f64 = 4.0;
/// A layout a script forces after a change: Chrome lays out only what changed.
const FORCED_LAYOUT_MS: f64 = 0.3;
/// Lighthouse's mobile screen: 412 CSS px wide at a device pixel ratio of 1.75.
const DPR: f64 = 1.75;
const PHONE_WIDTH: f64 = 412.0;
/// How far below the screen lazy images still load at once (Chrome on a slow connection).
const LAZY_MARGIN: f64 = 2500.0;

use crate::script::Run;
use crate::style::{client_rect_in, MemNet, Places};
use blitz_dom::{local_name, BaseDocument, LocalName, NodeId};
use serde_json::{json, Value};
use std::collections::HashMap;

/// What a request for `url` transfers: its size as shipped, text compressed as hosts serve it.
fn transfer(net: &MemNet, url: &str) -> (u64, u64) {
    let plain = url.split(['?', '#']).next().unwrap_or(url);
    let bytes = net.sizes.get(plain).copied().or_else(|| net.files.get(plain).map(|b| b.len() as u64)).unwrap_or(0);
    let text = [".css", ".js", ".mjs", ".json", ".svg", ".html", ".txt", ".xml", ".webmanifest"].iter().any(|e| plain.ends_with(e));
    match (text, net.files.get(plain)) {
        (true, Some(body)) => (gzipped(net, plain, body), bytes.max(body.len() as u64)),
        (true, None) => (bytes / 4, bytes),
        _ => (bytes, bytes),
    }
}

/// A shared file's gzipped size, compressed once per call: every page of the call links the same files.
fn gzipped(net: &MemNet, url: &str, body: &[u8]) -> u64 {
    if let Some(&n) = crate::util::lock(&net.gzipped).get(url) { return n; }
    let n = gzip_len(body);
    crate::util::lock(&net.gzipped).insert(url.to_string(), n);
    n
}

pub(crate) fn gzip_len(body: &[u8]) -> u64 {
    use std::io::Write;
    let mut e = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::new(6));
    let _ = e.write_all(body);
    e.finish().map(|v| v.len() as u64).unwrap_or(body.len() as u64)
}

/// The URL an `<img>` (or `<source>`) loads on Lighthouse's phone: the smallest `srcset` candidate
/// that covers its width at the device pixel ratio, else `src`.
fn chosen(srcset: Option<&str>, src: Option<&str>, sizes: Option<&str>, width: f64) -> Option<String> {
    let want = |w: f64| w * DPR;
    if let Some(set) = srcset.filter(|s| !s.trim().is_empty()) {
        let slot = sizes.and_then(|s| {
            // The last entry without a media condition, or 100vw.
            let last = s.rsplit(',').next()?.trim().to_string();
            if last.ends_with("vw") { last.trim_end_matches("vw").parse::<f64>().ok().map(|v| v / 100.0 * PHONE_WIDTH) }
            else { last.trim_end_matches("px").parse::<f64>().ok() }
        }).unwrap_or(if width > 0.0 { width } else { PHONE_WIDTH });
        let mut cands: Vec<(f64, String)> = set.split(',').filter_map(|c| {
            let mut it = c.split_whitespace();
            let url = it.next()?.to_string();
            let d = it.next().unwrap_or("1x");
            let v = if let Some(w) = d.strip_suffix('w') { w.parse::<f64>().ok()? / slot.max(1.0) } else { d.trim_end_matches('x').parse::<f64>().ok()? };
            Some((v, url))
        }).collect();
        cands.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
        let need = want(1.0);
        if let Some((_, u)) = cands.iter().find(|(v, _)| *v >= need).or(cands.last()) { return Some(u.clone()); }
    }
    src.map(str::to_string)
}

/// The requests of a load, each URL once, numbered from 1.
#[derive(Default)]
struct Requests { list: Vec<Value>, by_url: HashMap<String, usize> }

impl Requests {
    #[allow(clippy::too_many_arguments)]
    fn add(&mut self, net: &MemNet, url: String, kind: &str, priority: &str, blocking: bool, initiator: &str, by: Option<String>, extra: Value) -> usize {
        // A URL named twice (a preload, then the stylesheet or script it preloads) is one request:
        // what the later use adds (its parse or evaluation cost, that it blocks rendering) joins
        // the first.
        if let Some(&k) = self.by_url.get(&url) {
            let r = &mut self.list[k - 1];
            if blocking { r["blocking"] = json!(true); }
            if let (Some(o), Some(e)) = (r.as_object_mut(), extra.as_object()) {
                for (key, v) in e { o.entry(key.clone()).or_insert_with(|| v.clone()); }
            }
            return k;
        }
        let data = url.starts_with("data:");
        let (transfer, bytes) = if data { (0, url.len() as u64 * 3 / 4) } else { transfer(net, &url) };
        let k = self.list.len() + 1;
        let mut r = json!({"id": k, "url": url, "type": kind, "transfer": transfer, "bytes": bytes, "priority": priority, "blocking": blocking, "initiator": initiator, "dataUrl": data});
        if let Some(b) = by { r["by"] = json!(b); }
        if let (Some(o), Some(e)) = (r.as_object_mut(), extra.as_object()) { for (key, v) in e { o.insert(key.clone(), v.clone()); } }
        self.list.push(r);
        self.by_url.insert(url, k);
        k
    }
}

/// Whether a media query holds on Lighthouse's phone (412×823, light, no preference for reduced
/// motion): widths and heights (with min-/max- or a range), orientation, the colour scheme and
/// motion preferences. A feature it does not know does not hold, as browsers treat a query they
/// cannot read.
pub(crate) fn media_matches(query: &str) -> bool {
    const W: f64 = 412.0;
    const H: f64 = 823.0;
    let len = |v: &str| -> Option<f64> {
        let v = v.trim();
        if let Some(n) = v.strip_suffix("px") { n.trim().parse().ok() }
        else if let Some(n) = v.strip_suffix("rem").or_else(|| v.strip_suffix("em")) { n.trim().parse::<f64>().ok().map(|x| x * 16.0) }
        else { v.parse().ok() }
    };
    let feature = |f: &str| -> bool {
        let f = f.trim().trim_start_matches('(').trim_end_matches(')').trim().to_ascii_lowercase();
        for op in ["<=", ">=", "<", ">"] {
            if let Some((a, b)) = f.split_once(op) {
                let (name, value) = (a.trim(), b.trim());
                let dim = match name { "width" => W, "height" => H, _ => return false };
                let Some(x) = len(value) else { return false };
                return match op { "<=" => dim <= x, ">=" => dim >= x, "<" => dim < x, _ => dim > x };
            }
        }
        let (name, value) = f.split_once(':').map(|(a, b)| (a.trim().to_string(), b.trim().to_string())).unwrap_or((f.clone(), String::new()));
        match name.as_str() {
            "min-width" => len(&value).is_some_and(|x| W >= x),
            "max-width" => len(&value).is_some_and(|x| W <= x),
            "min-height" => len(&value).is_some_and(|x| H >= x),
            "max-height" => len(&value).is_some_and(|x| H <= x),
            "width" => len(&value).is_some_and(|x| (W - x).abs() < 0.5),
            "orientation" => value == "portrait",
            "prefers-color-scheme" => value == "light",
            "prefers-reduced-motion" => value == "no-preference",
            "hover" | "any-hover" => value == "none",
            "pointer" | "any-pointer" => value == "coarse",
            "min-resolution" => value.trim_end_matches("dppx").trim_end_matches('x').parse::<f64>().is_ok_and(|x| 1.75 >= x),
            "max-resolution" => value.trim_end_matches("dppx").trim_end_matches('x').parse::<f64>().is_ok_and(|x| 1.75 <= x),
            "color" => true,
            _ => false,
        }
    };
    query.split(',').any(|part| {
        let mut p = part.trim().to_ascii_lowercase();
        if p.is_empty() { return false; }
        let not = p.starts_with("not ");
        if not { p = p[4..].to_string(); }
        let p = p.strip_prefix("only ").unwrap_or(&p).to_string();
        let ok = p.split(" and ").all(|t| {
            let t = t.trim();
            match t { "all" | "screen" => true, "print" | "speech" => false, _ => feature(t) }
        });
        ok != not
    })
}

/// The page's first load as the driver takes it, and the layout shift lfm measures itself.
pub(crate) fn model(doc: &BaseDocument, ids: &[NodeId], html: &str, base: &str, net: &MemNet, phone: [u32; 2]) -> Value {
    // Every rect below is of this document as it is: each containing block placed once.
    let mut places = Places::default();
    let base_url = url::Url::parse(base).ok();
    let abs = |u: &str| base_url.as_ref().and_then(|b| b.join(u).ok()).map(|u| u.to_string()).unwrap_or_else(|| u.to_string());
    let (vw, vh) = (phone[0] as f64, phone[1] as f64);
    let mut reqs = Requests::default();
    let mut inline: Vec<Value> = Vec::new();
    let attr = |n: NodeId, a: &str| doc.get_node(n).and_then(|x| x.attr(LocalName::from(a))).map(str::to_string);
    let rendered = |n: NodeId| doc.get_node(n).and_then(|x| x.primary_styles()).is_some_and(|s| !s.get_box().display.is_none());
    let elements = ids.len() as f64;
    let layout_ms = elements * STYLE_MS_PER_ELEMENT;
    let mut first_css: Option<String> = None;
    let mut images_in_view: Vec<(usize, f64)> = Vec::new();
    for &n in ids {
        let Some(e) = doc.get_node(n).and_then(|x| x.element_data()) else { continue };
        let name = e.name.local.as_ref();
        let in_template = { let mut up = doc.get_node(n).and_then(|x| x.parent); let mut t = false; while let Some(p) = up { let pn = doc.get_node(p); if pn.and_then(|x| x.element_data()).is_some_and(|x| x.name.local == local_name!("template")) { t = true; } up = pn.and_then(|x| x.parent); } t };
        if in_template { continue; }
        match name {
            "link" => {
                let rel = attr(n, "rel").unwrap_or_default().to_ascii_lowercase();
                let Some(href) = attr(n, "href") else { continue };
                let url = abs(&href);
                if rel.split_whitespace().any(|r| r == "stylesheet") && attr(n, "disabled").is_none() {
                    let media = attr(n, "media").unwrap_or_default().to_ascii_lowercase();
                    let blocking = media.is_empty() || media == "all" || media == "screen";
                    let (transfer, bytes) = transfer(net, &url);
                    let _ = transfer;
                    first_css.get_or_insert_with(|| url.clone());
                    reqs.add(net, url, "Stylesheet", if blocking { "VeryHigh" } else { "VeryLow" }, blocking, "parser", None, json!({"parseMs": bytes as f64 / 1024.0 * CSS_MS_PER_KB}));
                } else if rel.split_whitespace().any(|r| r == "preload" || r == "modulepreload") {
                    let as_ = attr(n, "as").unwrap_or_default();
                    // An image preload with candidates loads the one the phone picks, as <img> does.
                    let url = if as_ == "image" { chosen(attr(n, "imagesrcset").as_deref(), Some(&href), attr(n, "imagesizes").as_deref(), 0.0).map(|u| abs(&u)).unwrap_or(url) } else { url };
                    let (kind, priority) = match (rel.contains("modulepreload"), as_.as_str()) {
                        (true, _) | (_, "script") => ("Script", "High"),
                        (_, "style") => ("Stylesheet", "VeryHigh"),
                        (_, "font") => ("Font", "High"),
                        (_, "image") => ("Image", if attr(n, "fetchpriority").as_deref() == Some("high") { "High" } else { "Low" }),
                        _ => ("Other", "Low"),
                    };
                    reqs.add(net, url, kind, priority, false, "preload", None, json!({}));
                }
            }
            "script" => {
                let ty = attr(n, "type").unwrap_or_default().trim().to_ascii_lowercase();
                if !matches!(ty.as_str(), "" | "module" | "text/javascript" | "application/javascript") { continue; }
                let module = ty == "module";
                let Some(src) = attr(n, "src") else {
                    // Inline: classic ones run while the parser waits, modules after parsing.
                    inline.push(json!({"node": n.as_u64(), "module": module, "evalMs": doc.get_node(n).map(|x| x.text_content().len()).unwrap_or(0) as f64 / 1024.0 * COMPILE_MS_PER_KB}));
                    continue;
                };
                let url = abs(&src);
                let defer = module || attr(n, "defer").is_some();
                let async_ = attr(n, "async").is_some();
                let (_, bytes) = transfer(net, &url);
                let blocking = !defer && !async_;
                reqs.add(net, url, "Script", if blocking || module { "High" } else { "Low" }, blocking, "parser", None, json!({"evalMs": bytes as f64 / 1024.0 * COMPILE_MS_PER_KB, "async": async_, "node": n.as_u64()}));
            }
            "img" | "video" if rendered(n) => {
                let r = client_rect_in(doc, n, &mut places).unwrap_or([0.0; 4]);
                let lazy = attr(n, "loading").as_deref() == Some("lazy");
                if lazy && r[1] > vh + LAZY_MARGIN { continue; }
                let url = if name == "video" { attr(n, "poster") } else {
                    // A <picture>'s first <source> whose media query holds on the phone and whose
                    // type the browser shows.
                    let shows = |t: Option<&str>| t.is_none_or(|t| matches!(t.trim().to_ascii_lowercase().as_str(), "" | "image/webp" | "image/avif" | "image/png" | "image/jpeg" | "image/gif" | "image/svg+xml"));
                    let source = doc.get_node(n).and_then(|x| x.parent).and_then(|p| doc.get_node(p)).filter(|p| p.element_data().is_some_and(|e| &*e.name.local == "picture"))
                        .and_then(|p| p.children.iter().copied().find(|&c| doc.get_node(c).and_then(|x| x.element_data()).is_some_and(|e| {
                            &*e.name.local == "source" && e.attr(LocalName::from("media")).is_none_or(media_matches) && shows(e.attr(LocalName::from("type")))
                        })));
                    match source {
                        Some(sn) => chosen(attr(sn, "srcset").as_deref(), None, attr(sn, "sizes").as_deref(), r[2]),
                        None => chosen(attr(n, "srcset").as_deref(), attr(n, "src").as_deref(), attr(n, "sizes").as_deref(), r[2]),
                    }
                };
                let Some(u) = url else { continue };
                let priority = if attr(n, "fetchpriority").as_deref() == Some("high") { "High" } else if attr(n, "fetchpriority").as_deref() == Some("low") { "VeryLow" } else { "Low" };
                let k = reqs.add(net, abs(&u), "Image", priority, false, "parser", None, json!({}));
                let visible = ((r[0] + r[2]).min(vw) - r[0].max(0.0)).max(0.0) * ((r[1] + r[3]).min(vh) - r[1].max(0.0)).max(0.0);
                if visible > 0.0 { images_in_view.push((k, visible)); }
            }
            _ => {}
        }
        // CSS background images of what renders: found at the first style.
        if rendered(n)
            && let Some(st) = doc.get_node(n).and_then(|x| x.primary_styles()) {
                let bg = st.computed_value_to_string(style::properties::PropertyDeclarationId::Longhand(style::properties::LonghandId::BackgroundImage));
                for part in bg.split("url(").skip(1) {
                    let u = part.split(')').next().unwrap_or("").trim().trim_matches(['"', '\'']);
                    if u.is_empty() || u.starts_with("data:") { continue; }
                    let r = client_rect_in(doc, n, &mut places).unwrap_or([0.0; 4]);
                    let k = reqs.add(net, abs(u), "Image", "Low", false, "layout", first_css.clone(), json!({}));
                    let visible = ((r[0] + r[2]).min(vw) - r[0].max(0.0)).max(0.0) * ((r[1] + r[3]).min(vh) - r[1].max(0.0)).max(0.0);
                    if visible > 0.0 { images_in_view.push((k, visible)); }
                }
            }
    }
    // Web fonts the rendered text uses: found at the first style, VeryHigh as Chrome fetches them.
    let used: std::collections::HashSet<String> = ids.iter().filter(|&&n| rendered(n)).filter_map(|&n| doc.get_node(n))
        .filter(|x| x.children.iter().any(|&c| doc.get_node(c).and_then(|c| c.text_data()).is_some_and(|t| !t.content.trim().is_empty())))
        .filter_map(|x| x.primary_styles().map(|s| s.computed_value_to_string(style::properties::PropertyDeclarationId::Longhand(style::properties::LonghandId::FontFamily))))
        .flat_map(|f| f.split(',').map(|x| x.trim().trim_matches(['"', '\'']).to_ascii_lowercase()).collect::<Vec<_>>())
        .collect();
    let index: crate::util::FastMap<NodeId, u32> = ids.iter().enumerate().map(|(k, &n)| (n, k as u32)).collect();
    let mut fonts: HashMap<String, Vec<usize>> = HashMap::new();
    let mut swap: HashMap<String, bool> = HashMap::new();
    for f in crate::style::faces(doc, &index) {
        let family = f.family.trim().trim_matches(['"', '\'']).to_ascii_lowercase();
        if !used.contains(&family) { continue; }
        let Some((_, url, _)) = f.sources.iter().find(|(local, _, _)| !local) else { continue };
        let k = reqs.add(net, url.clone(), "Font", "VeryHigh", false, "layout", first_css.clone(), json!({}));
        fonts.entry(family.clone()).or_default().push(k);
        swap.insert(family, matches!(f.display.as_str(), "swap" | "fallback" | "optional"));
    }
    // The largest paint on the first screen: an image, or a block of text.
    let mut best: (f64, Value) = (0.0, json!({"image": null, "needs": []}));
    for &(k, area) in &images_in_view { if area > best.0 { best = (area, json!({"image": k, "needs": [k]})); } }
    let mut parts: Vec<Value> = images_in_view.iter().map(|&(k, a)| json!({"area": a, "needs": [k]})).collect();
    for &n in ids {
        let Some(x) = doc.get_node(n) else { continue };
        if !rendered(n) || !x.children.iter().any(|&c| doc.get_node(c).and_then(|c| c.text_data()).is_some_and(|t| !t.content.trim().is_empty())) { continue; }
        let r = client_rect_in(doc, n, &mut places).unwrap_or([0.0; 4]);
        let area = ((r[0] + r[2]).min(vw) - r[0].max(0.0)).max(0.0) * ((r[1] + r[3]).min(vh) - r[1].max(0.0)).max(0.0);
        if area <= 0.0 { continue; }
        let family = x.primary_styles().map(|s| s.computed_value_to_string(style::properties::PropertyDeclarationId::Longhand(style::properties::LonghandId::FontFamily))).unwrap_or_default();
        let first = family.split(',').next().unwrap_or("").trim().trim_matches(['"', '\'']).to_ascii_lowercase();
        let needs: Vec<usize> = fonts.get(&first).cloned().unwrap_or_default();
        // Text in a font that swaps paints at once in a fallback; one that blocks waits for it.
        let waits = if swap.get(&first).copied().unwrap_or(false) { Vec::new() } else { needs.clone() };
        parts.push(json!({"area": area, "needs": needs}));
        if area > best.0 { best = (area, json!({"image": null, "needs": waits})); }
    }
    let html_transfer = gzip_len(html.as_bytes());
    json!({
        "url": base,
        "doc": {"bytes": html.len(), "transfer": html_transfer},
        "parseMs": html.len() as f64 / 1024.0 * PARSE_MS_PER_KB,
        "layoutMs": layout_ms,
        "paintMs": elements * PAINT_MS_PER_ELEMENT,
        "repaintMs": REPAINT_MS,
        "resources": reqs.list,
        "scriptTasks": [],
        "inlineScripts": inline,
        "lcp": best.1,
        "firstScreen": parts,
    })
}

/// The layout shift of images without a size of their own on the phone's first screen: when one
/// arrives, what follows it on the screen moves down by its height (Chrome's score of that shift).
pub(crate) fn unsized_shift(doc: &BaseDocument, ids: &[NodeId], phone: [u32; 2]) -> f64 {
    let mut places = Places::default();
    use style::properties::{LonghandId, PropertyDeclarationId};
    let (vw, vh) = (phone[0] as f64, phone[1] as f64);
    let mut score = 0.0;
    for &n in ids {
        let Some(node) = doc.get_node(n) else { continue };
        let Some(e) = node.element_data() else { continue };
        if e.name.local != local_name!("img") { continue; }
        let Some(st) = node.primary_styles() else { continue };
        if st.get_box().display.is_none() { continue; }
        let sized = e.attr(local_name!("width")).is_some() && e.attr(local_name!("height")).is_some();
        let get = |p: LonghandId| st.computed_value_to_string(PropertyDeclarationId::Longhand(p));
        if sized || get(LonghandId::AspectRatio) != "auto" || get(LonghandId::Height) != "auto" { continue; }
        let Some([_, y, _, h]) = client_rect_in(doc, n, &mut places) else { continue };
        if y >= vh || h <= 0.0 { continue; }
        // What below it shows on the screen, moved by its height.
        let below = (vh - (y + h).max(0.0)).max(0.0);
        let impact = ((below + h.min(below)) / vh).min(1.0);
        score += impact * (h / vh.max(vw)).min(1.0);
    }
    score.min(1.0)
}

/// The scripts' share of the load, from their first load in the engine: each script's evaluation
/// (its work and the layouts it forced), the tasks it left running, and the files it requested.
pub(crate) fn add_scripts(m: &mut Value, run: &Run, net: &MemNet, base: &str) {
    let cost = |work: u32, layouts: u32| work as f64 * MS_PER_WORK + layouts as f64 * FORCED_LAYOUT_MS;
    let evals: HashMap<u64, f64> = run.evals.iter().map(|&(n, w, l)| (n.as_u64(), cost(w, l))).collect();
    if let Some(inline) = m["inlineScripts"].as_array_mut() {
        for s in inline.iter_mut() {
            if let Some(c) = s["node"].as_u64().and_then(|n| evals.get(&n)) { s["evalMs"] = json!(s["evalMs"].as_f64().unwrap_or(0.0) + c); }
        }
    }
    let Some(list) = m["resources"].as_array_mut() else { return };
    let mut first_script: Option<(u64, String)> = None;
    for r in list.iter_mut() {
        if r["type"] != "Script" { continue; }
        let node = r["node"].as_u64().unwrap_or(u64::MAX);
        if first_script.is_none() { first_script = Some((r["id"].as_u64().unwrap_or(0), r["url"].as_str().unwrap_or("").to_string())); }
        if let Some(c) = evals.get(&node) { r["evalMs"] = json!(r["evalMs"].as_f64().unwrap_or(0.0) + c); }
    }
    let url_of: HashMap<u64, String> = list.iter().filter(|r| r["type"] == "Script").filter_map(|r| Some((r["node"].as_u64()?, r["url"].as_str()?.to_string()))).collect();
    // Files the scripts requested (fetch, files of elements they added), sent from the first script.
    if let Some((sid, surl)) = first_script {
        let known: std::collections::HashSet<String> = list.iter().filter_map(|r| r["url"].as_str().map(str::to_string)).collect();
        let mut extra = Vec::new();
        let mut sends = Vec::new();
        for u in &run.reads {
            if known.contains(u) || u.ends_with("index.html") || (!net.sizes.contains_key(u) && !net.files.contains_key(u)) { continue; }
            let (transfer, bytes) = transfer(net, u);
            let k = list.len() + extra.len() + 1;
            extra.push(json!({"id": k, "url": u, "type": "Fetch", "transfer": transfer, "bytes": bytes, "priority": "High", "blocking": false, "initiator": "script", "by": surl, "dataUrl": false}));
            sends.push(k);
        }
        if let Some(s) = list.iter_mut().find(|r| r["id"].as_u64() == Some(sid)) { s["sends"] = json!(sends); }
        list.extend(extra);
    }
    m["scriptTasks"] = json!(run.tasks.iter().map(|&(at, work, layouts, script)| {
        let url = script.and_then(|s| url_of.get(&s.as_u64()).cloned()).unwrap_or_else(|| base.to_string());
        json!({"at": at, "dur": cost(work, layouts), "url": url})
    }).collect::<Vec<_>>());
}

/// Lighthouse's metrics of a page, in milliseconds.
#[derive(serde::Serialize, serde::Deserialize, Debug, Clone)]
pub(crate) struct Metrics { pub fcp: f64, pub lcp: f64, pub si: f64, pub tbt: f64, pub tti: f64 }

/// The metrics of a load model (with its scripts' share when it has scripts).
pub(crate) fn metrics(m: &Value) -> Result<Metrics, String> {
    let out = simulate(&m.to_string())?;
    serde_json::from_str(&out).map_err(|e| format!("Lantern answered something else: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_page_with_a_blocking_stylesheet_and_a_hero_image() {
        let model = r#"{"url":"https://x.dev/","doc":{"bytes":30000,"transfer":8000},"parseMs":2,"layoutMs":20,"paintMs":8,"repaintMs":2,
          "resources":[
            {"id":1,"url":"https://x.dev/s.css","type":"Stylesheet","transfer":12000,"bytes":40000,"priority":"VeryHigh","blocking":true,"initiator":"parser","parseMs":1},
            {"id":2,"url":"https://x.dev/hero.webp","type":"Image","transfer":60000,"bytes":60000,"priority":"High","blocking":false,"initiator":"parser"},
            {"id":3,"url":"https://x.dev/f.woff2","type":"Font","transfer":12000,"bytes":12000,"priority":"VeryHigh","blocking":false,"initiator":"layout","by":"https://x.dev/s.css"}
          ],"scriptTasks":[],"lcp":{"image":2,"needs":[2]},"firstScreen":[{"area":3,"needs":[2]},{"area":1,"needs":[3]}]}"#;
        let t = std::time::Instant::now();
        let out = simulate(model).unwrap();
        eprintln!("{out} in {:.1} ms", t.elapsed().as_secs_f64() * 1e3);
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        let fcp = v["fcp"].as_f64().unwrap();
        let lcp = v["lcp"].as_f64().unwrap();
        assert!(fcp > 900.0 && fcp < 2500.0, "{out}");
        assert!(lcp > fcp, "{out}");
        let t = std::time::Instant::now();
        for _ in 0..20 { simulate(model).unwrap(); }
        eprintln!("per page {:.2} ms", t.elapsed().as_secs_f64() * 1e3 / 20.0);
    }
}

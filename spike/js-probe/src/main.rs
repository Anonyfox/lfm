//! Spike: run a page's real scripts in quickjs-ng against a DOM bound to its Blitz document, on a
//! virtual clock, and time every part. Usage: js-probe [--reduced] [--seconds N] [--scroll] <index.html>...
use std::{cell::{Cell, RefCell}, collections::HashMap, path::Path, rc::Rc, sync::Arc, time::Instant};
use blitz_dom::{CopyStyleGetters, DocumentConfig, LocalName, NodeId, QualName, ns};
use blitz_html::HtmlDocument;
use blitz_traits::net::{NetHandler, NetProvider, Request};
use blitz_traits::shell::{ColorScheme, Viewport};
use rquickjs::{Context, Ctx, Function, Module, Object, Runtime, Value};

struct MemNet(HashMap<String, bytes::Bytes>);
impl NetProvider for MemNet {
    fn fetch(&self, _d: usize, r: Request, h: Box<dyn NetHandler>) {
        let u = r.url.to_string();
        match self.0.get(&u) { Some(b) => h.bytes(u, b.clone()), None => h.error(u, "missing".into()) }
    }
}
fn load(dir: &Path) -> HashMap<String, bytes::Bytes> {
    let mut m = HashMap::new();
    for e in std::fs::read_dir(dir).unwrap().flatten() {
        let p = e.path(); let mut b = std::fs::read(&p).unwrap();
        let ext = p.extension().and_then(|x| x.to_str()).unwrap_or("");
        if matches!(ext, "webp" | "png" | "jpg") { if let Ok(i) = image::load_from_memory(&b) { let i = i.into_rgba8();
            let mut r = b"LFMRGBA8".to_vec(); r.extend(i.width().to_le_bytes()); r.extend(i.height().to_le_bytes()); r.extend_from_slice(i.as_raw()); b = r; } }
        if ext == "woff2" { if let Ok(d) = wuff::decompress_woff2(&b) { b = d; } }
        m.insert(url::Url::from_file_path(std::fs::canonicalize(&p).unwrap()).unwrap().to_string(), bytes::Bytes::from(b));
    }
    m
}
/// Runs queued promise jobs (microtasks) to completion.
fn drain(ctx: &Ctx) { unsafe { let c = ctx.as_raw().as_ptr(); let rt = rquickjs::qjs::JS_GetRuntime(c);
    let mut out = std::ptr::null_mut(); while rquickjs::qjs::JS_ExecutePendingJob(rt, &mut out) > 0 {} } }
fn ms(t: Instant) -> f64 { t.elapsed().as_secs_f64() * 1e3 }

#[derive(Default)]
struct Stats { mutations: Cell<u64>, forced: Cell<u64>, resolve_ms: Cell<f64>, calls: Cell<u64> }

fn qn(s: &str) -> QualName { QualName::new(None, ns!(html), LocalName::from(s)) }
fn id(n: f64) -> NodeId { NodeId::from_u64(n as u64) }

fn bind<'js>(ctx: &Ctx<'js>, doc: Rc<RefCell<HtmlDocument>>, st: Rc<Stats>, dirty: Rc<Cell<bool>>, vp: (u32, u32, bool)) -> rquickjs::Result<()> {
    let n = Object::new(ctx.clone())?;
    macro_rules! f { ($name:expr, $c:expr) => { n.set($name, Function::new(ctx.clone(), $c)?)?; } }
    let d = doc.clone(); f!("root", move || d.borrow().root_node().id.as_u64() as f64);
    let d = doc.clone(); f!("tag", move |i: f64| { let b = d.borrow(); match b.get_node(id(i)) {
        Some(n) if n.is_element() => n.element_data().unwrap().name.local.to_string(), Some(n) if n.is_text_node() => "#text".into(), _ => "#document".into() } });
    let (d, s) = (doc.clone(), st.clone()); f!("qs", move |r: f64, sel: String| { s.calls.set(s.calls.get() + 1); let b = d.borrow();
        let res = if r < 0.0 { b.query_selector(&sel) } else { b.query_selector_in(id(r), &sel) };
        res.ok().flatten().map(|x| x.as_u64() as f64).unwrap_or(-1.0) });
    let (d, s) = (doc.clone(), st.clone()); f!("qsa", move |r: f64, sel: String| { s.calls.set(s.calls.get() + 1); let b = d.borrow();
        let res = if r < 0.0 { b.query_selector_all(&sel) } else { b.query_selector_all_in(id(r), &sel) };
        res.map(|v| v.iter().map(|x| x.as_u64() as f64).collect::<Vec<_>>()).unwrap_or_default() });
    let d = doc.clone(); f!("matches", move |i: f64, sel: String| d.borrow().matches_selector(id(i), &sel).unwrap_or(false));
    let d = doc.clone(); f!("getAttr", move |i: f64, a: String| d.borrow().get_node(id(i)).and_then(|n| n.attr(LocalName::from(a.as_str())).map(str::to_string)));
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("setAttr", move |i: f64, a: String, v: String| {
        let mut b = d.borrow_mut(); if b.get_node(id(i)).and_then(|n| n.attr(LocalName::from(a.as_str()))) == Some(v.as_str()) { return; }
        b.mutate().set_attribute(id(i), qn(&a), &v); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("rmAttr", move |i: f64, a: String| { d.borrow_mut().mutate().clear_attribute(id(i), qn(&a)); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let d = doc.clone(); f!("text", move |i: f64| d.borrow().get_node(id(i)).map(|n| n.text_content()).unwrap_or_default());
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("setText", move |i: f64, v: String| {
        let mut b = d.borrow_mut(); if b.get_node(id(i)).map(|n| n.text_content()) == Some(v.clone()) { return; }
        let mut m = b.mutate(); m.remove_and_drop_all_children(id(i)); let t = m.create_text_node(&v); m.append_children(id(i), &[t]); drop(m);
        s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let d = doc.clone(); f!("parent", move |i: f64| d.borrow().get_node(id(i)).and_then(|n| n.parent).map(|p| p.as_u64() as f64).unwrap_or(-1.0));
    let d = doc.clone(); f!("children", move |i: f64, el: bool| { let b = d.borrow(); b.get_node(id(i)).map(|n| n.children.iter()
        .filter(|c| !el || b.get_node(**c).map(|x| x.is_element()).unwrap_or(false)).map(|c| c.as_u64() as f64).collect::<Vec<_>>()).unwrap_or_default() });
    let d = doc.clone(); f!("create", move |t: String| d.borrow_mut().mutate().create_element(qn(&t), vec![]).as_u64() as f64);
    let d = doc.clone(); f!("createText", move |t: String| d.borrow_mut().mutate().create_text_node(&t).as_u64() as f64);
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("append", move |p: f64, c: f64| { d.borrow_mut().mutate().append_children(id(p), &[id(c)]); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("before", move |r: f64, c: f64| { d.borrow_mut().mutate().insert_nodes_before(id(r), &[id(c)]); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("remove", move |i: f64| { d.borrow_mut().mutate().remove_node(id(i)); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("setHtml", move |i: f64, h: String| { d.borrow_mut().mutate().set_inner_html(id(i), &h); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("setStyle", move |i: f64, p: String, v: String| {
        let mut b = d.borrow_mut(); let mut m = b.mutate(); if v.is_empty() { m.remove_style_property(id(i), &p) } else { m.set_style_property(id(i), &p, &v) }
        drop(m); s.mutations.set(s.mutations.get() + 1); dt.set(true); });
    // Geometry reads force style and layout when the DOM changed, exactly as in a browser.
    let (d, s, dt) = (doc.clone(), st.clone(), dirty.clone()); f!("rect", move |i: f64| {
        let mut b = d.borrow_mut(); if dt.get() { let t = Instant::now(); b.resolve(0.0); s.resolve_ms.set(s.resolve_ms.get() + ms(t)); s.forced.set(s.forced.get() + 1); dt.set(false); }
        b.get_node(id(i)).map(|n| { let l = n.final_layout(); let p = n.absolute_position(0.0, 0.0); vec![p.x as f64, p.y as f64, l.size.width as f64, l.size.height as f64] }).unwrap_or(vec![0.0; 4]) });
    let d = doc.clone(); f!("computed", move |i: f64, p: String| { let b = d.borrow(); b.get_node(id(i)).and_then(|n| n.primary_styles().map(|cs| match p.as_str() {
        "display" => format!("{:?}", cs.clone_display()).to_lowercase(), "opacity" => cs.clone_opacity().to_string(), _ => String::new() })).unwrap_or_default() });
    f!("viewport", move || vec![vp.0 as f64, vp.1 as f64, if vp.2 { 1.0 } else { 0.0 }]);
    ctx.globals().set("__n", n)?;
    Ok(())
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let reduced = args.iter().any(|a| a == "--reduced");
    let scroll = args.iter().any(|a| a == "--scroll");
    let secs: f64 = args.iter().position(|a| a == "--seconds").map(|i| args[i + 1].parse().unwrap()).unwrap_or(5.0);
    let mut fcx = parley::FontContext { source_cache: parley::fontique::SourceCache::new_shared(),
        collection: parley::fontique::Collection::new(parley::fontique::CollectionOptions { shared: true, system_fonts: false }) };
    fcx.collection.register_fonts(parley::fontique::Blob::new(Arc::new(std::fs::read("/System/Library/Fonts/Supplemental/Arial.ttf").unwrap())), None);
    let shim = include_str!("dom.js");
    for p in args.iter().filter(|a| a.ends_with(".html")) {
        let path = Path::new(p); let dir = path.parent().unwrap();
        let name = dir.parent().and_then(|x| x.file_name()).unwrap().to_string_lossy().to_string();
        let files = load(dir); let html = std::fs::read_to_string(path).unwrap();
        let base = url::Url::from_file_path(std::fs::canonicalize(path).unwrap()).unwrap();
        for &(w, h) in &[(390u32, 844u32), (1440, 900)] {
            let t0 = Instant::now();
            let mut hd = HtmlDocument::from_html(&html, DocumentConfig { base_url: Some(base.to_string()), net_provider: Some(Arc::new(MemNet(files.clone()))),
                font_ctx: Some(fcx.clone()), viewport: Some(Viewport::new(w, h, 1.0, ColorScheme::Light)), ..Default::default() });
            hd.handle_messages(); hd.resolve(0.0);
            let page_h = hd.root_element().final_layout().size.height as f64;
            // The page's scripts in document order: inline ones and local src files; JSON blocks skipped.
            let scripts: Vec<(String, String, bool)> = hd.query_selector_all("script").unwrap().iter().filter_map(|sid| {
                let n = hd.get_node(*sid)?; let ty = n.attr(LocalName::from("type")).unwrap_or("");
                if ty.contains("json") { return None; }
                let module = ty == "module";
                match n.attr(LocalName::from("src")) { Some(src) => { let u = base.join(src).ok()?; let b = files.get(u.as_str())?; Some((src.to_string(), String::from_utf8_lossy(b).into_owned(), module)) }
                    None => Some(("inline".into(), n.text_content(), module)) }
            }).collect();
            let blitz_ms = ms(t0);
            let doc = Rc::new(RefCell::new(hd)); let st = Rc::new(Stats::default()); let dirty = Rc::new(Cell::new(false));
            let rt = Runtime::new().unwrap(); rt.set_memory_limit(256 << 20); let cx = Context::full(&rt).unwrap();
            let t1 = Instant::now();
            let (exec_ms, frames, sim_ms, errors, unimpl, anims) = cx.with(|ctx| {
                bind(&ctx, doc.clone(), st.clone(), dirty.clone(), (w, h, reduced)).unwrap();
                ctx.eval::<(), _>(shim).map_err(|_| ctx.catch()).unwrap();
                let te = Instant::now();
                for (i, (src, code, module)) in scripts.iter().enumerate() {
                    let r = if *module { Module::evaluate(ctx.clone(), format!("m{i}"), code.as_str()).and_then(|p| p.finish::<()>()) } else { ctx.eval::<(), _>(code.as_str()) };
                    if r.is_err() { let e: Value = ctx.catch(); let m = e.as_exception().map(|x| format!("{}", x.message().unwrap_or_default())).unwrap_or_else(|| format!("{e:?}"));
                        let errs: rquickjs::Array = ctx.globals().get("__errors").unwrap(); errs.set(errs.len(), format!("{src}: {m}")).unwrap(); }
                    drain(&ctx);
                }
                let _ = ctx.eval::<(), _>("document.dispatchEvent(new Event('DOMContentLoaded')); window.dispatchEvent(new Event('load'));");
                drain(&ctx);
                let exec = ms(te);
                // The virtual clock: 60 frames a second for `secs` seconds, optionally scrolling the page.
                let frame: Function = ctx.globals().get("__frame").unwrap();
                let ts = Instant::now(); let n = (secs * 60.0) as usize; let mut frames = 0;
                for k in 0..n {
                    let sy = if scroll { (page_h - h as f64).max(0.0) * k as f64 / n as f64 } else { 0.0 };
                    let pending: f64 = frame.call((1000.0 / 60.0, sy)).unwrap_or(0.0);
                    drain(&ctx);
                    frames += 1; if pending == 0.0 && !scroll { break; }
                }
                let sim = ms(ts);
                let errs: Vec<String> = ctx.eval("__errors").unwrap_or_default();
                let un: Vec<String> = ctx.eval("[...__unimpl]").unwrap_or_default();
                let an: f64 = ctx.eval("__anims.length").unwrap_or(0.0);
                let cons: Vec<String> = ctx.eval("__console.filter(m => m.startsWith('error') || m.startsWith('warn'))").unwrap_or_default();
                for c in cons.iter().take(3) { eprintln!("      console {c}"); }
                (exec, frames, sim, errs, un, an)
            });
            let total = ms(t1);
            println!("{name:>12} {w:>5}px  blitz {blitz_ms:6.2}  scripts {}  exec {exec_ms:6.2}  frames {frames:>4} in {sim_ms:7.2} ms  mutations {:>5} forced-layouts {:>4} ({:6.2} ms)  js-calls {:>6}  animate {anims}  total-js {total:7.2} ms",
                scripts.len(), st.mutations.get(), st.forced.get(), st.resolve_ms.get(), st.calls.get());
            for e in errors.iter().take(4) { println!("      error: {}", e.lines().next().unwrap_or("")); }
            if !unimpl.is_empty() { println!("      unimplemented: {unimpl:?}"); }
        }
    }
}

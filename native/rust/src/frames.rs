//! Frames (design 6.5, tier 2): a page painted as a visitor scrolls it, for review by eye (lfm dev
//! serves them at /_dev/frames/). One layout per page and viewport; frames every half screen from
//! the top until the page's bottom shows, at most 40, each a JPEG. Fixed boxes stay in the viewport
//! and sticky boxes stick, as in browsers. A page with scripts is painted as its scripts leave each
//! position (script.rs's walk: a second of virtual time there). Nothing is written to disk.
//!
//! The full page (lfm tools shot, and above the frames in lfm dev): laid out at the screen's real
//! height, so `100vh` keeps its height, then painted over the page's whole height at once, as
//! Chrome's full-page capture does: fixed boxes once where they sit at the top, sticky boxes in
//! their place. A page with scripts is painted as the walk leaves it (what scrolling reveals
//! shows); one without, once its finite CSS animations have ended.
//!
//! Request (JSON header): files (as the style model gets them), docs: each page's HTML, its URL and
//! the viewport's width and height; what to paint (frames, the full page or both), the scale, dark
//! mode, reduced motion, whether scripts run, the full page's format (png, jpeg, webp) and the most
//! bytes a lossy full page may take (its quality steps down to fit). Answer
//! per doc: the page's height, each frame's scroll offset with its JPEG (a blob), and the full page
//! (a blob, its pixel size, and whether the format's height limit cut it).

use crate::style::{painting_font_context, prefs, elements, MemNet};
use crate::util::{par_map, Blob, Frame, Writer};
use anyrender::ImageRenderer;
use blitz_dom::DocumentConfig;
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Deserialize)]
struct FileIn { url: String, data_blob: Blob }

#[derive(Deserialize)]
struct DocIn { html_blob: Blob, base: String, width: u32, height: u32 }

fn yes() -> bool { true }
fn one_x() -> f64 { 1.0 }

/// What to paint, and how: the same for every page of a call.
#[derive(Deserialize, Clone)]
struct Options {
    #[serde(default = "yes")]
    frames: bool,
    #[serde(default)]
    full: bool,
    #[serde(default = "one_x")]
    scale: f64,
    #[serde(default)]
    dark: bool,
    #[serde(default)]
    reduced: bool,
    #[serde(default = "yes")]
    scripts: bool,
    #[serde(default)]
    format: String,
    /// The most bytes a lossy full page may take (0: no limit): its quality falls from 90 by 8 down
    /// to 50 until it fits, as shops cap listing images; at 50 it is answered as it is.
    #[serde(default)]
    limit: usize,
}

#[derive(Deserialize)]
#[derive(Default)]
struct FontInputs {
    key: String,
    blobs: Option<Vec<Option<Blob>>>,
}

#[derive(Deserialize)]
struct Request {
    #[serde(default)]
    fonts: FontInputs,
    files: Vec<FileIn>,
    #[serde(default)]
    paths: Vec<String>,
    docs: Vec<DocIn>,
    #[serde(flatten)]
    options: Options,
}

#[derive(Serialize)]
struct Shot { scroll: f64, jpeg_blob: Blob }

#[derive(Serialize)]
struct Full { blob: Blob, width: u32, height: u32, cut: bool }

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    height: f64,
    shots: Vec<Shot>,
    #[serde(skip_serializing_if = "Option::is_none")]
    full: Option<Full>,
    #[serde(skip)]
    jpegs: Vec<Vec<u8>>,
    #[serde(skip)]
    full_bytes: Vec<u8>,
}

#[derive(Serialize)]
struct Response { docs: Vec<DocOut> }

const MAX_FRAMES: usize = 40;

/// Where each frame starts: every half screen from 0, the last one showing the page's bottom.
pub(crate) fn scrolls(height: f64, viewport: f64) -> Vec<f64> {
    let last = (height - viewport).max(0.0);
    let step = viewport / 2.0;
    let mut out = Vec::new();
    let mut s = 0.0;
    while s < last && out.len() + 1 < MAX_FRAMES {
        out.push(s);
        s += step;
    }
    out.push(last);
    out
}

/// The tallest image each format holds, in pixels.
/// The tallest image a format holds, in pixels: WebP's 16,383; else what the painter addresses,
/// whose tiles are counted in 16 bits (65,535 rounded up to a tile would overflow them).
fn tallest(format: &str) -> u32 { if format == "webp" { 16_383 } else { 65_520 } }

/// The page from `scroll` down, `w` by `h` CSS pixels at `scale`, its premultiplied pixels over
/// white (as a browser without a page background shows it), as RGB.
pub(crate) fn pixels(doc: &mut HtmlDocument, w: u32, h: u32, scale: f64, scroll: f64) -> (u32, u32, Vec<u8>) {
    let (pw, ph) = ((w as f64 * scale).round() as u32, (h as f64 * scale).round() as u32);
    doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: scroll });
    // Out of its slot while it paints: a paint that panics drops it, half-drawn, and a paint
    // inside a paint on this thread (none is known) makes a renderer of its own.
    let mut renderer = RENDERER.take().unwrap_or_else(|| anyrender_vello_cpu::VelloCpuImageRenderer::new(pw, ph));
    renderer.resize(pw, ph);
    let mut rgba = vec![0u8; (pw as usize) * (ph as usize) * 4];
    if crate::effects::wanted(doc) {
        // Filters are painted from a recording, each filtered layer on its own.
        let mut rec = anyrender::recording::Scene::new();
        blitz_paint::paint_scene(&mut rec, doc, scale, pw, ph, 0, 0);
        let flat = crate::effects::flatten(&rec.commands, kurbo::Rect::new(0.0, 0.0, pw as f64, ph as f64), 1.0);
        renderer.render(|sc| crate::effects::replay(&flat, sc, kurbo::Affine::IDENTITY), &mut rgba);
    } else {
        renderer.render(|sc| blitz_paint::paint_scene(sc, doc, scale, pw, ph, 0, 0), &mut rgba);
    }
    // A page's images are its own: their conversions go with it.
    renderer.clear_image_cache();
    RENDERER.set(Some(renderer));
    // Over white, as a browser's canvas.
    let mut rgb = vec![0u8; (pw as usize) * (ph as usize) * 3];
    for (to, p) in rgb.chunks_exact_mut(3).zip(rgba.chunks_exact(4)) {
        let a = 255 - p[3] as u16;
        for k in 0..3 { to[k] = (p[k] as u16 + a).min(255) as u8; }
    }
    (pw, ph, rgb)
}

thread_local! {
    /// Each engine thread's renderer, kept from page to page for its glyph caches: outlines and
    /// their hinting, keyed by the font's process-wide id and the size, so a page paints exactly
    /// as with a fresh renderer, without hinting again each glyph the pages before it drew.
    static RENDERER: std::cell::Cell<Option<anyrender_vello_cpu::VelloCpuImageRenderer>> = const { std::cell::Cell::new(None) };
}

/// RGB pixels as an image file: JPEG at `quality`, PNG, or WebP at `quality`.
pub(crate) fn encode(format: &str, quality: u8, w: u32, h: u32, rgb: &[u8]) -> Result<Vec<u8>, String> {
    use image::ImageEncoder;
    let mut out = Vec::new();
    match format {
        // The pixels themselves, row by row, three bytes each: for lfm's own measures of a page
        // (design.machine), never written to a file.
        "rgb" => out.extend_from_slice(rgb),
        "png" => image::codecs::png::PngEncoder::new_with_quality(&mut out, image::codecs::png::CompressionType::Fast, image::codecs::png::FilterType::Adaptive)
            .write_image(rgb, w, h, image::ExtendedColorType::Rgb8)
            .map_err(|e| format!("the image does not encode: {e}"))?,
        "webp" => {
            let mut cfg = webp::WebPConfig::new().map_err(|_| "libwebp config")?;
            cfg.quality = quality as f32;
            cfg.method = 2;
            out = webp::Encoder::from_rgb(rgb, w, h).encode_advanced(&cfg).map_err(|e| format!("WebP: {e:?}"))?.to_vec();
        }
        // libjpeg-turbo's SIMD encoder through mozjpeg at its fastest settings (no trellis
        // quantisation, baseline): screenshots and listing images are many megapixels.
        _ => {
            let mut c = mozjpeg::Compress::new(mozjpeg::ColorSpace::JCS_RGB);
            c.set_fastest_defaults();
            c.set_size(w as usize, h as usize);
            c.set_quality(quality as f32);
            c.set_optimize_coding(true);
            let mut s = c.start_compress(Vec::new()).map_err(|e| format!("the image does not encode: {e}"))?;
            s.write_scanlines(rgb).map_err(|e| format!("the image does not encode: {e}"))?;
            out = s.finish().map_err(|e| format!("the image does not encode: {e}"))?;
        }
    }
    Ok(out)
}

/// One frame: the page scrolled to `scroll`, as JPEG.
fn paint(doc: &mut HtmlDocument, w: u32, h: u32, scale: f64, scroll: f64) -> Result<Vec<u8>, String> {
    let (pw, ph, rgb) = pixels(doc, w, h, scale, scroll);
    encode("jpeg", 80, pw, ph, &rgb).map_err(|e| format!("a frame does not encode: {e}"))
}

/// The whole page in one image, from the top: cut where the format ends.
fn paint_full(doc: &mut HtmlDocument, w: u32, h: u32, o: &Options) -> Result<(Vec<u8>, Full), String> {
    let height = crate::script::page_height(doc, [w, h]);
    let limit = tallest(&o.format) as f64 / o.scale;
    let shown = height.min(limit).floor() as u32;
    let (pw, ph, rgb) = pixels(doc, w, shown, o.scale, 0.0);
    let format = if o.format.is_empty() { "png" } else { o.format.as_str() };
    let mut quality = 90;
    let mut bytes = encode(format, quality, pw, ph, &rgb)?;
    while o.limit > 0 && format != "png" && format != "rgb" && bytes.len() > o.limit && quality > 50 {
        quality -= 8;
        bytes = encode(format, quality, pw, ph, &rgb)?;
    }
    Ok((bytes, Full { blob: Blob::default(), width: pw, height: ph, cut: height > limit }))
}

/// Long after load, so finite CSS animations have ended (as the probe judges a page).
const LATE: f64 = 30.0;

fn needed(html: &str, net: &MemNet) -> crate::style::Faces {
    crate::style::faces_for(std::iter::once(html).chain(net.files.iter()
        .filter(|(u, _)| u.split(['?', '#']).next().is_some_and(|p| p.ends_with(".css")))
        .filter_map(|(_, f)| std::str::from_utf8(f).ok())))
}

#[cfg(test)]
fn one(d: &(String, String, u32, u32), net: &Arc<MemNet>, o: &Options) -> DocOut {
    draw(d, net, o, crate::style::font_context())
}

fn draw(d: &(String, String, u32, u32), net: &Arc<MemNet>, o: &Options, cx: parley::FontContext) -> DocOut {
    let (html, base, w, h) = d;
    let scheme = if o.dark { ColorScheme::Dark } else { ColorScheme::Light };
    let mut doc = HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.clone()),
        net_provider: Some(net.clone() as Arc<dyn NetProvider>),
        font_ctx: Some(cx),
        // At the painting scale, as a HiDPI screen: text is laid out in device pixels, so it is
        // drawn at the size of the boxes around it.
        viewport: Some(Viewport::new((*w as f64 * o.scale).round() as u32, (*h as f64 * o.scale).round() as u32, o.scale as f32, scheme)),
        html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
        ..Default::default()
    });
    doc.handle_messages();
    doc.set_prefers_reduced_motion(o.reduced);
    doc.resolve(0.0);
    let ids = elements(&doc);
    let mut shots = Vec::new();
    let mut failed = None;
    // A page with scripts: each frame once the scripts responded at its position (the engine's
    // walk), as a visitor scrolling with JavaScript sees it; the full page as the walk leaves it.
    let scripted = o.scripts && crate::script::scripted(&doc, &ids);
    if scripted {
        let mut at = |doc: &mut HtmlDocument, s: f64| {
            if o.frames {
                match paint(doc, *w, *h, o.scale, s) {
                    Ok(jpeg) => shots.push((s, jpeg)),
                    Err(e) => failed = Some(e),
                }
            }
        };
        let setup = crate::script::Setup { base, net: net.clone(), viewport: [*w, *h], reduce: o.reduced, css_offset: 0.0, until: crate::script::SETTLE_MS, walk: Some(&mut at), poke: false };
        doc = crate::script::run(doc, &ids, setup).0;
    }
    // Without scripts (or none that ran), the page as served.
    if o.frames && shots.is_empty() && failed.is_none() {
        for s in scrolls(crate::script::page_height(&doc, [*w, *h]), *h as f64) {
            match paint(&mut doc, *w, *h, o.scale, s) {
                Ok(jpeg) => shots.push((s, jpeg)),
                Err(e) => { failed = Some(e); break; }
            }
        }
    }
    if let Some(e) = failed { return DocOut { error: Some(e), ..Default::default() }; }
    let full = if o.full {
        if !scripted { doc.resolve(LATE); }
        match paint_full(&mut doc, *w, *h, o) {
            Ok(f) => Some(f),
            Err(e) => return DocOut { error: Some(e), ..Default::default() },
        }
    } else { None };
    let height = crate::script::page_height(&doc, [*w, *h]);
    let (shots, jpegs) = shots.into_iter().map(|(s, j)| (Shot { scroll: s, jpeg_blob: Blob::default() }, j)).unzip();
    let (full_bytes, full) = match full { Some((b, f)) => (b, Some(f)), None => (Vec::new(), None) };
    DocOut { height, shots, jpegs, full, full_bytes, ..Default::default() }
}

pub fn render(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    prefs();
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<crate::util::FastMap<_, _>, String>>()?;
    let sheets = || files.iter().filter(|(u, _)| u.split(['?', '#']).next().is_some_and(|p| p.ends_with(".css"))).map(|(_, f)| f);
    let scheme = sheets().any(|f| crate::style::names_scheme(f));
    let reduce = sheets().any(|f| crate::style::names_motion(f));
    let net = Arc::new(MemNet { files, paths: req.paths.iter().cloned().collect(), sizes: Default::default(), scheme, reduce, gzipped: Default::default() });
    let docs = req.docs.iter().map(|d| Ok((frame.text(d.html_blob)?.to_string(), d.base.clone(), d.width, d.height)))
        .collect::<Result<Vec<_>, String>>()?;
    use crate::style::{Faces, face_names, font_context};
    let faces: Vec<_> = docs.iter().map(|d| needed(&d.0, &net)).collect();
    // Only the OCaml caller can resolve the names and validate their stamps.
    // Keep at most one context per set. A changed stamp asks for fresh bytes.
    type Slot = std::sync::Mutex<Option<(String, parley::FontContext)>>;
    static SYSTEM: Slot = Slot::new(None);
    static EMOJI: Slot = Slot::new(None);
    let load = |emoji: bool, slot: &Slot| -> Result<Option<parley::FontContext>, String> {
        let mut saved = crate::util::lock(slot);
        if let Some((key, cx)) = &*saved && key == &req.fonts.key { return Ok(Some(cx.clone())); }
        let Some(blobs) = &req.fonts.blobs else { return Ok(None); };
        let bytes = blobs.iter().take(if emoji { usize::MAX } else { crate::style::SYSTEM_FACES.len() }).flatten().map(|&b| frame.blob(b).map(<[u8]>::to_vec)).collect::<Result<Vec<_>, _>>()?;
        let cx = painting_font_context(bytes.into_iter());
        *saved = Some((req.fonts.key.clone(), cx.clone()));
        Ok(Some(cx))
    };
    let emoji = faces.contains(&Faces::Emoji);
    let mut system_cx = None;
    let mut emoji_cx = None;
    if emoji || faces.contains(&Faces::System) {
        let need = || crate::util::answer(&serde_json::json!({"font_names":face_names(emoji), "bytes":!req.fonts.key.is_empty()}));
        if req.fonts.key.is_empty() { return need(); }
        if emoji {
            emoji_cx = load(true, &EMOJI)?;
            if emoji_cx.is_none() { return need(); }
        }
        if faces.contains(&Faces::System) {
            system_cx = load(false, &SYSTEM)?;
            if system_cx.is_none() { return need(); }
        }
    }
    let tasks: Vec<_> = docs.iter().zip(faces).collect();
    let mut out = par_map(&tasks, |(d, f)| draw(d, &net, &req.options, match f {
        Faces::Own => font_context(),
        Faces::System => system_cx.as_ref().unwrap().clone(),
        Faces::Emoji => emoji_cx.as_ref().unwrap().clone(),
    }),
        |_, m| DocOut { error: Some(format!("painting failed on this page: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out {
        for (shot, jpeg) in d.shots.iter_mut().zip(&d.jpegs) { shot.jpeg_blob = w.place(jpeg.len()); }
        if let Some(f) = d.full.as_mut() { f.blob = w.place(d.full_bytes.len()); }
    }
    let response = Response { docs: out };
    w.finish(&response, response.docs.iter().flat_map(|d| d.jpegs.iter().map(|j| j.as_slice()).chain(std::iter::once(d.full_bytes.as_slice()).filter(|b| !b.is_empty()))))
}

/// `html` painted `w` by `h` at one pixel per CSS pixel, as a screenshot paints it: what `probe`
/// answers of the laid-out document, the width painted, and its RGB. For tests.
#[cfg(test)]
pub(crate) fn shot<T>(html: &str, w: u32, h: u32, probe: impl FnOnce(&blitz_dom::BaseDocument) -> T) -> (T, u32, Vec<u8>) {
    use blitz_traits::net::NetProvider;
    use blitz_traits::shell::{ColorScheme, Viewport};
    crate::style::prefs();
    crate::planes::install();
    let net = std::sync::Arc::new(crate::style::MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
    let mut doc = blitz_html::HtmlDocument::from_html(html, blitz_dom::DocumentConfig {
        base_url: Some("https://x.dev/".into()), net_provider: Some(net as std::sync::Arc<dyn NetProvider>),
        font_ctx: Some(crate::style::font_context()), viewport: Some(Viewport::new(w, h, 1.0, ColorScheme::Light)), ..Default::default()
    });
    doc.handle_messages();
    doc.resolve(0.0);
    let probed = probe(&doc);
    let (pw, _, rgb) = pixels(&mut doc, w, h, 1.0, 0.0);
    (probed, pw, rgb)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sticky_headers_paint_where_they_stick() {
        prefs();
        let html = r#"<!doctype html><html><body style="margin:0"><header style="position:sticky;top:0;height:60px;background:#c00"></header><div style="height:1600px;background:#eee"></div><section style="height:200px"><div style="position:sticky;top:0;height:40px;background:#00c"></div></section><div style="height:2000px"></div>"#;
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/".into()), net_provider: Some(net as Arc<dyn NetProvider>),
            font_ctx: Some(crate::style::font_context()), viewport: Some(Viewport::new(100, 400, 1.0, ColorScheme::Light)), ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        let pixel = |doc: &mut HtmlDocument, scroll: f64, y: usize| {
            doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: scroll });
            let mut r = anyrender_vello_cpu::VelloCpuImageRenderer::new(100, 400);
            let mut rgba = vec![0u8; 100 * 400 * 4];
            r.render(|sc| blitz_paint::paint_scene(sc, doc, 1.0, 100, 400, 0, 0), &mut rgba);
            let i = 4 * (y * 100 + 50);
            [rgba[i], rgba[i + 1], rgba[i + 2]]
        };
        // The page's header sticks at the top while the body scrolls under it.
        assert_eq!(pixel(&mut doc, 800.0, 10), [204, 0, 0]);
        assert_eq!(pixel(&mut doc, 800.0, 100), [238, 238, 238]);
        // A sticky box inside a short section sticks only while its section is on screen.
        assert_eq!(pixel(&mut doc, 1700.0, 20), [0, 0, 204]);
        assert_eq!(pixel(&mut doc, 1900.0, 20), [204, 0, 0]);
    }

    #[test]
    fn screenshots_lay_text_out_as_the_checks_and_draw_symbols_from_the_system() {
        prefs();
        // Inline-block boxes size to their text: their widths are what each context measured.
        let width = |cx: parley::FontContext, text: &str| {
            let html = format!(r#"<!doctype html><body style="margin:0;font:20px sans-serif"><span id=t style="display:inline-block">{text}</span>"#);
            let mut doc = HtmlDocument::from_html(&html, DocumentConfig {
                base_url: Some("https://x.dev/".into()), font_ctx: Some(cx),
                viewport: Some(Viewport::new(400, 100, 1.0, ColorScheme::Light)), ..Default::default()
            });
            doc.resolve(0.0);
            let id = doc.query_selector("#t").unwrap().unwrap();
            crate::style::client_rect(&doc, id).unwrap()[2]
        };
        let latin = "Every word lfm's own font covers, 1234 €.";
        let files: Vec<_> = crate::style::SYSTEM_FACES.iter().filter_map(|name| {
            let path = if name.starts_with('/') || name.contains('\\') { name.to_string() } else { format!("/usr/share/fonts/truetype/dejavu/{name}") };
            std::fs::read(path).ok()
        }).collect();
        let found = !files.is_empty();
        let system = painting_font_context(files.into_iter());
        assert_eq!(width(crate::style::font_context(), latin), width(system.clone(), latin));
        // With a system symbol face on this machine, ↗ is drawn from it, not as lfm's empty box.
        if found {
            assert_ne!(width(crate::style::font_context(), "↗"), width(system, "↗"));
        }
        // A page lfm's font covers needs no system font; one with ↗ or 日本 does, emoji their face.
        use crate::style::{faces_for, Faces};
        assert!(faces_for(std::iter::once("<p>Grüße, naïve café — “quotes” 1–2 € Ελληνικά Кириллица")) == Faces::Own);
        assert!(faces_for(["<p>Go", "a::after{content:\"↗\"}"].into_iter()) == Faces::System);
        assert!(faces_for(std::iter::once("<p>日本")) == Faces::System);
        assert!(faces_for(std::iter::once("<p>Launch 🚀")) == Faces::Emoji);
    }

    #[test]
    fn inline_boxes_paint_their_background_padding_and_border() {
        prefs();
        // A link 40 px from the left: a 2 px border, 10 px of padding, a red-to-blue gradient.
        let html = r#"<!doctype html><html><body style="margin:0;background:#fff;font:16px sans-serif"><p style="margin:20px 0 0 40px"><a style="padding:6px 10px;border:2px solid #0c0;background:linear-gradient(90deg,#f00,#00f) padding-box;color:transparent">ab</a>"#;
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/".into()), net_provider: Some(net as Arc<dyn NetProvider>),
            font_ctx: Some(crate::style::font_context()), viewport: Some(Viewport::new(200, 100, 1.0, ColorScheme::Light)), ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        let mut r = anyrender_vello_cpu::VelloCpuImageRenderer::new(200, 100);
        let mut rgba = vec![0u8; 200 * 100 * 4];
        r.render(|sc| blitz_paint::paint_scene(sc, &mut doc, 1.0, 200, 100, 0, 0), &mut rgba);
        let px = |x: usize, y: usize| { let i = 4 * (y * 200 + x); [rgba[i], rgba[i + 1], rgba[i + 2]] };
        let y = 30;
        // The border on the link's own left edge, then the gradient from its padding box's edge.
        assert_eq!(px(40, y), [0, 204, 0]);
        let start = px(43, y);
        assert!(start[0] > 230 && start[2] < 25, "{start:?}");
        // Nothing of it before the link.
        assert_eq!(px(38, y), [255, 255, 255]);
    }

    #[test]
    fn scripted_pages_paint_as_their_scripts_leave_them() {
        prefs();
        let net = Arc::new(MemNet { files: Default::default(), paths: ["https://x.dev/index.html".to_string()].into_iter().collect(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let page = r#"<!doctype html><body style="margin:0"><div id=b style="height:300px"></div><div style="height:2000px"></div><script>
            document.getElementById('b').style.background = '#c00';
            addEventListener('scroll', () => { document.getElementById('b').style.background = scrollY > 0 ? '#00c' : '#c00' });
        </script>"#;
        let out = one(&(page.to_string(), "https://x.dev/".to_string(), 100, 400), &net, &options());
        assert_eq!(out.error, None);
        assert_eq!(out.shots.iter().map(|s| s.scroll).collect::<Vec<_>>(), vec![0.0, 200.0, 400.0, 600.0, 800.0, 1000.0, 1200.0, 1400.0, 1600.0, 1800.0, 1900.0]);
        let pixel = |k: usize, y: u32| {
            let img = image::load_from_memory(&out.jpegs[k]).unwrap().to_rgb8();
            let p = img.get_pixel(50, y);
            [p[0], p[1], p[2]]
        };
        let near = |a: [u8; 3], b: [u8; 3]| a.iter().zip(b).all(|(x, y)| (*x as i32 - y as i32).abs() < 24);
        // Painted red by the first load; blue once scrolled, as the scroll listener sets it.
        assert!(near(pixel(0, 50), [204, 0, 0]), "{:?}", pixel(0, 50));
        assert!(near(pixel(1, 50), [0, 0, 204]), "{:?}", pixel(1, 50));
    }

    /// A page laid out at 400×300, painted at 1×: its pixels as RGB, and the box of each element
    /// a selector names.
    fn laid(html: &str) -> (HtmlDocument, Vec<u8>) {
        prefs();
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/".into()), font_ctx: Some(crate::style::font_context()),
            viewport: Some(Viewport::new(400, 300, 1.0, ColorScheme::Light)), ..Default::default()
        });
        doc.resolve(0.0);
        let (_, _, rgb) = pixels(&mut doc, 400, 300, 1.0, 0.0);
        (doc, rgb)
    }

    #[test]
    fn a_renderer_kept_from_page_to_page_paints_as_a_fresh_one() {
        // Two pages of text in different sizes, painted in turn on this thread's kept renderer:
        // each is what a renderer of its own paints, to the byte.
        let page = |px: u32, text: &str| format!(r#"<!doctype html><body style="margin:8px;font:{px}px/1.3 serif"><h1>{text}</h1><p style="font-style:italic">{text} again, smaller</p>"#);
        let (a, b) = (page(15, "Quick brown fox"), page(23, "Jumps over the lazy dog"));
        let fresh = |html: &str| {
            let (mut doc, _) = laid(html);
            RENDERER.take();
            pixels(&mut doc, 400, 300, 1.0, 0.0).2
        };
        let (fa, fb) = (fresh(&a), fresh(&b));
        assert_ne!(fa, fb);
        RENDERER.take();
        for (html, want) in [(&a, &fa), (&b, &fb), (&a, &fa)] {
            assert!(laid(html).1 == *want, "a kept renderer paints otherwise");
        }
    }

    fn rect(doc: &HtmlDocument, sel: &str) -> [f64; 4] {
        let id = doc.query_selector(sel).unwrap().unwrap();
        crate::style::client_rect(doc, id).unwrap()
    }

    fn at(rgb: &[u8], x: usize, y: usize) -> [u8; 3] {
        let k = (y * 400 + x) * 3;
        [rgb[k], rgb[k + 1], rgb[k + 2]]
    }

    #[test]
    fn collapsed_tables_share_each_border_and_paint_each_edge_in_its_own_colour() {
        // Four rows of 15 px with 1 px borders: each shared border counts once, as browsers lay
        // it out (65 px, not 73); a 2 px border the same way (70 px).
        let rows = "<tr><td>a</td></tr>".repeat(4);
        let table = |border: &str| format!(r#"<!doctype html><body style="margin:0;font:12px/15px sans-serif"><table id=t style="border-collapse:collapse;width:200px">{rows}</table>"#)
            .replace("<td>", &format!(r#"<td style="padding:0;border:{border}">"#));
        assert_eq!(rect(&laid(&table("1px solid #000")).0, "#t")[3], 65.0);
        assert_eq!(rect(&laid(&table("2px solid #000")).0, "#t")[3], 70.0);
        // Each edge in its own colour: a red header rule over grey cell lines.
        let page = r#"<!doctype html><body style="margin:0;font:12px/20px sans-serif"><table style="border-collapse:collapse;width:200px;margin:10px"><tr><th style="padding:0;border:4px solid #888;border-bottom:4px solid #f00">h</th></tr><tr><td style="padding:0;border:4px solid #888">a</td></tr><tr><td style="padding:0;border:4px solid #888">b</td></tr></table>"#;
        let (doc, rgb) = laid(page);
        let td = rect(&doc, "td");
        // The header's red rule is the edge between the header and the first row.
        assert_eq!(at(&rgb, 100, td[1] as usize - 1), [255, 0, 0]);
        // The edge below the first row is grey.
        assert_eq!(at(&rgb, 100, (td[1] + td[3]) as usize), [136, 136, 136]);
    }

    #[test]
    fn a_cell_with_a_height_still_spans_its_row() {
        let page = r#"<!doctype html><body style="margin:0;font:12px sans-serif"><table style="border-collapse:collapse"><tr><th id=a style="height:20px;background:#000">a</th><td id=b style="height:80px">b</td></tr></table>"#;
        let (doc, rgb) = laid(page);
        let (a, b) = (rect(&doc, "#a"), rect(&doc, "#b"));
        assert_eq!(a[3], b[3]);
        // Its background fills the whole row.
        assert_eq!(at(&rgb, (a[0] + 2.0) as usize, (a[1] + a[3] - 3.0) as usize), [0, 0, 0]);
    }

    #[test]
    fn vertical_text_paints_turned_inside_its_box() {
        // A vertical label paints inside its tall, narrow box: ink below its first 20 px, none to
        // its right where horizontal text would have run on.
        let page = r#"<!doctype html><body style="margin:0;font:16px sans-serif"><span id=v style="display:inline-block;writing-mode:vertical-rl;color:#000">MMMMMM</span>"#;
        let (doc, rgb) = laid(page);
        let v = rect(&doc, "#v");
        assert!(v[3] > v[2] * 3.0, "laid out tall: {v:?}");
        let ink = |x0: usize, x1: usize, y0: usize, y1: usize| (y0..y1).any(|y| (x0..x1).any(|x| at(&rgb, x, y)[0] < 128));
        assert!(ink(v[0] as usize, (v[0] + v[2]) as usize, 30, (v[1] + v[3]) as usize));
        assert!(!ink((v[0] + v[2]) as usize + 2, 300, 0, 20));
    }

    fn options() -> Options {
        Options { frames: true, full: false, scale: 1.0, dark: false, reduced: false, scripts: true, format: String::new(), limit: 0 }
    }

    /// Box shadows of every kind (wide and soft, small and sharp, inset, rounded, turned, scaled)
    /// paint the same pixels with vello_cpu's powers remembered from lane to lane as with each one
    /// computed (lfm's patch of the vendored vello_cpu).
    #[test]
    fn remembered_shadow_powers_change_no_pixel() {
        prefs();
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let card = |style: &str| format!(r#"<div style="width:220px;height:140px;margin:40px;display:inline-block;background:#fff;{style}"></div>"#);
        let page = [
            "box-shadow:0 30px 80px rgba(20,30,60,.35);border-radius:18px",
            "box-shadow:0 1px 2px #0006",
            "box-shadow:inset 0 0 24px #a00;border-radius:50%",
            "box-shadow:12px 12px 0 4px #08f, -6px -6px 30px #0a0",
            "box-shadow:0 20px 60px #000a;border-radius:24px;transform:rotate(17deg)",
            "box-shadow:0 10px 40px #3008;transform:scale(1.37) skewX(9deg)",
        ]
        .map(card)
        .concat();
        let page = format!("<!doctype html><body style=\"margin:0;background:#eef\">{page}");
        let paint = |plain: bool| {
            vello_cpu::fine::lfm_plain_powers(plain);
            let o = Options { frames: false, full: true, scale: 2.0, format: "rgb".into(), ..options() };
            let out = one(&(page.clone(), "https://x.dev/".to_string(), 900, 700), &net, &o);
            vello_cpu::fine::lfm_plain_powers(false);
            assert_eq!(out.error, None);
            out.full_bytes
        };
        let plain = paint(true);
        assert!(plain.iter().any(|&b| b < 0xc0), "the shadows paint");
        assert!(plain == paint(false), "remembered powers paint the computed pixels");
    }

    /// A JPEG over its byte limit is encoded again at a lower quality until it fits, as shops cap
    /// listing images; without a limit it stays at 90.
    #[test]
    fn a_full_page_jpeg_steps_its_quality_down_to_fit_its_limit() {
        prefs();
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let page = r#"<!doctype html><body style="margin:0;font:14px sans-serif;background:repeating-linear-gradient(45deg,#c00 0 3px,#0c0 3px 7px,#00c 7px 11px)">Detail costs bytes. Detail costs bytes. Detail costs bytes."#;
        let size = |limit: usize| {
            let o = Options { frames: false, full: true, scale: 1.0, format: "jpeg".into(), limit, ..options() };
            let out = one(&(page.to_string(), "https://x.dev/".to_string(), 400, 300), &net, &o);
            assert_eq!(out.error, None);
            out.full_bytes.len()
        };
        let free = size(0);
        let capped = size(free * 3 / 4);
        assert!(capped <= free * 3 / 4, "{capped} bytes against {free} at quality 90");
    }

    #[test]
    fn at_twice_the_size_text_and_its_inline_box_are_twice_as_large_where_the_boxes_are() {
        prefs();
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        // A 100 px block, then a link with a green background 40 px from the left.
        let page = r#"<!doctype html><body style="margin:0;font:20px sans-serif"><div style="height:100px;background:#00c"></div><p style="margin:0 0 0 40px"><a style="background:#0c0;color:#0c0;padding:0 10px">MMMMMMMM</a>"#;
        let width_at = |scale: f64| {
            let o = Options { frames: false, full: true, scale, format: "png".into(), ..options() };
            let out = one(&(page.to_string(), "https://x.dev/".to_string(), 400, 300), &net, &o);
            let img = image::load_from_memory(&out.full_bytes).unwrap().to_rgb8();
            // The green run: where it starts and how wide it is, on a row through the text.
            let y = (110.0 * scale) as u32;
            let green: Vec<u32> = (0..img.width()).filter(|&x| img.get_pixel(x, y)[1] > 150 && img.get_pixel(x, y)[0] < 60).collect();
            (green[0], green.len() as u32)
        };
        let (x1, w1) = width_at(1.0);
        let (x2, w2) = width_at(2.0);
        assert_eq!(x1, 40);
        assert_eq!(x2, 80);
        assert!(w2.abs_diff(2 * w1) <= 2, "{w1} at 1x, {w2} at 2x");
    }

    #[test]
    fn the_full_page_in_one_image_fixed_once_sticky_in_place_vh_kept() {
        prefs();
        let net = Arc::new(MemNet { files: Default::default(), paths: Default::default(), sizes: Default::default(), scheme: false, reduce: false, gzipped: Default::default() });
        let page = r#"<!doctype html><body style="margin:0"><header style="position:sticky;top:0;height:40px;background:#c00"></header><div style="height:100vh;background:#0c0"></div><div style="height:1000px;background:#00c"></div><div style="position:fixed;bottom:0;left:0;width:100px;height:20px;background:#ff0"></div>"#;
        let o = Options { frames: false, full: true, scale: 2.0, format: "png".into(), ..options() };
        let out = one(&(page.to_string(), "https://x.dev/".to_string(), 100, 400), &net, &o);
        assert_eq!(out.error, None);
        let f = out.full.as_ref().unwrap();
        // 40 + 400 (100vh at the screen's height, not the page's) + 1000, at twice the size.
        assert_eq!((f.width, f.height, f.cut), (200, 2880, false));
        let img = image::load_from_memory(&out.full_bytes).unwrap().to_rgb8();
        let px = |y: u32| { let p = img.get_pixel(100, y); [p[0], p[1], p[2]] };
        assert_eq!(px(20), [204, 0, 0]);
        assert_eq!(px(400), [0, 204, 0]);
        assert_eq!(px(2000), [0, 0, 204]);
        // The fixed bar sits once, at the bottom of the first screen; never again further down.
        assert_eq!(px(780), [255, 255, 0]);
        assert_eq!(px(2860), [0, 0, 204]);
        // WebP ends at 16,383 pixels: a taller page is cut, and says so.
        let tall = r#"<!doctype html><body style="margin:0"><div style="height:20000px;background:#eee"></div>"#;
        let o = Options { frames: false, full: true, scale: 1.0, format: "webp".into(), ..options() };
        let out = one(&(tall.to_string(), "https://x.dev/".to_string(), 100, 400), &net, &o);
        let f = out.full.unwrap();
        assert_eq!((f.height, f.cut), (16383, true));
        // PNG ends where the painter's 16-bit tiles do: a page taller than that is cut, not a crash.
        let taller = r#"<!doctype html><body style="margin:0"><div style="height:70000px;background:#eee"></div>"#;
        let o = Options { frames: false, full: true, scale: 1.0, format: "png".into(), ..options() };
        let out = one(&(taller.to_string(), "https://x.dev/".to_string(), 40, 400), &net, &o);
        assert_eq!(out.error, None);
        let f = out.full.unwrap();
        assert_eq!((f.height, f.cut), (65520, true));
    }

    #[test]
    fn frames_every_half_screen_to_the_bottom() {
        assert_eq!(scrolls(844.0, 844.0), vec![0.0]);
        assert_eq!(scrolls(2000.0, 800.0), vec![0.0, 400.0, 800.0, 1200.0]);
        assert_eq!(scrolls(1e7, 800.0).len(), 40);
    }
}


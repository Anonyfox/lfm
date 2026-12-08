//! Frames (design 6.5, tier 2): a page painted as a visitor scrolls it, for review by eye (lfm dev
//! serves them at /_dev/frames/). One layout per page and viewport; frames every half screen from
//! the top until the page's bottom shows, at most 40, each a JPEG. Fixed boxes stay in the viewport
//! and sticky boxes stick, as in browsers. Nothing is written to disk.
//!
//! Request (JSON header): files (as the style model gets them), docs: each page's HTML, its URL and
//! the viewport's width and height. Answer per doc: the page's height, and each frame's scroll
//! offset with its JPEG (a blob).

use crate::style::{font_context, prefs, settle_containers, elements, MemNet};
use crate::util::{par_map, Blob, Frame, Writer};
use anyrender::ImageRenderer;
use blitz_dom::DocumentConfig;
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Arc;

#[derive(Deserialize)]
struct FileIn { url: String, data_blob: Blob }

#[derive(Deserialize)]
struct DocIn { html_blob: Blob, base: String, width: u32, height: u32 }

#[derive(Deserialize)]
struct Request { files: Vec<FileIn>, #[serde(default)] paths: Vec<String>, docs: Vec<DocIn> }

#[derive(Serialize)]
struct Shot { scroll: f64, jpeg_blob: Blob }

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    height: f64,
    shots: Vec<Shot>,
    #[serde(skip)]
    jpegs: Vec<Vec<u8>>,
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

fn one(d: &(String, String, u32, u32), net: &Arc<MemNet>) -> DocOut {
    let (html, base, w, h) = d;
    let mut doc = HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.clone()),
        net_provider: Some(net.clone() as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(*w, *h, 1.0, ColorScheme::Light)),
        ..Default::default()
    });
    doc.handle_messages();
    doc.resolve(0.0);
    let ids = elements(&doc);
    settle_containers(&mut doc, &ids);
    let height = doc.try_root_element().map_or(*h as f64, |r| {
        let overflow = r.scrollable_overflow();
        (r.final_layout().size.height as f64).max(overflow.y1).max(*h as f64)
    });
    let mut shots = Vec::new();
    let mut jpegs = Vec::new();
    for s in scrolls(height, *h as f64) {
        doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: s });
        let mut renderer = anyrender_vello_cpu::VelloCpuImageRenderer::new(*w, *h);
        let mut rgba = vec![0u8; (*w as usize) * (*h as usize) * 4];
        renderer.render(|sc| blitz_paint::paint_scene(sc, &mut doc, 1.0, *w, *h, 0, 0), &mut rgba);
        // Premultiplied pixels on a white canvas, as a browser without a page background shows.
        let rgb: Vec<u8> = rgba.chunks_exact(4)
            .flat_map(|p| { let a = 255 - p[3] as u16; [p[0], p[1], p[2]].map(|c| (c as u16 + a).min(255) as u8) })
            .collect();
        let mut jpeg = Vec::new();
        let encoded = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 80)
            .encode(&rgb, *w, *h, image::ExtendedColorType::Rgb8);
        if let Err(e) = encoded {
            return DocOut { error: Some(format!("a frame does not encode: {e}")), ..Default::default() };
        }
        shots.push(Shot { scroll: s, jpeg_blob: Blob::default() });
        jpegs.push(jpeg);
    }
    DocOut { height, shots, jpegs, ..Default::default() }
}

pub fn render(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    prefs();
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<HashMap<_, _>, String>>()?;
    let sheets = || files.iter().filter(|(u, _)| u.split(['?', '#']).next().is_some_and(|p| p.ends_with(".css"))).map(|(_, f)| f);
    let scheme = sheets().any(|f| crate::style::names_scheme(f));
    let reduce = sheets().any(|f| crate::style::names_motion(f));
    let net = Arc::new(MemNet { files, paths: req.paths.iter().cloned().collect(), scheme, reduce });
    let docs = req.docs.iter().map(|d| Ok((frame.text(d.html_blob)?.to_string(), d.base.clone(), d.width, d.height)))
        .collect::<Result<Vec<_>, String>>()?;
    let mut out = par_map(&docs, |d| one(d, &net),
        |_, m| DocOut { error: Some(format!("painting failed on this page: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out {
        for (shot, jpeg) in d.shots.iter_mut().zip(&d.jpegs) { shot.jpeg_blob = w.place(jpeg.len()); }
    }
    let response = Response { docs: out };
    w.finish(&response, response.docs.iter().flat_map(|d| d.jpegs.iter().map(|j| j.as_slice())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sticky_headers_paint_where_they_stick() {
        prefs();
        let html = r#"<!doctype html><html><body style="margin:0"><header style="position:sticky;top:0;height:60px;background:#c00"></header><div style="height:1600px;background:#eee"></div><section style="height:200px"><div style="position:sticky;top:0;height:40px;background:#00c"></div></section><div style="height:2000px"></div>"#;
        let net = Arc::new(MemNet { files: HashMap::new(), paths: Default::default(), scheme: false, reduce: false });
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            base_url: Some("https://x.dev/".into()), net_provider: Some(net as Arc<dyn NetProvider>),
            font_ctx: Some(font_context()), viewport: Some(Viewport::new(100, 400, 1.0, ColorScheme::Light)), ..Default::default()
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
    fn frames_every_half_screen_to_the_bottom() {
        assert_eq!(scrolls(844.0, 844.0), vec![0.0]);
        assert_eq!(scrolls(2000.0, 800.0), vec![0.0, 400.0, 800.0, 1200.0]);
        assert_eq!(scrolls(1e7, 800.0).len(), 40);
    }
}

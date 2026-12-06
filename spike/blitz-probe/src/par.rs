//! Three viewports as three documents on three threads: the latency of one page edit.
use std::{path::Path, sync::Arc, time::Instant};
use blitz_dom::DocumentConfig;
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};

pub fn run(html: &str, base: &str, net: Arc<dyn NetProvider>, fcx: &parley::FontContext, threading: bool) -> (f64, Vec<(u32, u32)>) {
    let t = Instant::now();
    let heights = std::thread::scope(|sc| {
        let hs: Vec<_> = [(390u32, 844u32), (768, 1024), (1440, 900)].iter().map(|&(w, h)| {
            let net = net.clone(); let fcx = fcx.clone();
            sc.spawn(move || {
                let mut doc = HtmlDocument::from_html(html, DocumentConfig {
                    base_url: Some(base.to_string()), net_provider: Some(net), font_ctx: Some(fcx),
                    viewport: Some(Viewport::new(w, h, 1.0, ColorScheme::Light)),
                    style_threading: if threading { blitz_dom::StyleThreading::Parallel } else { Default::default() },
                    ..Default::default()
                });
                doc.handle_messages(); doc.resolve(0.0);
                let mut rec = anyrender::Scene::new();
                let fh = doc.root_element().final_layout().size.height as u32;
                blitz_paint::paint_scene(&mut rec, &mut doc, 1.0, w, fh.min(16000), 0, 0);
                (w, fh)
            })
        }).collect();
        hs.into_iter().map(|h| h.join().unwrap()).collect::<Vec<_>>()
    });
    let _ = Path::new("");
    (t.elapsed().as_secs_f64() * 1000.0, heights)
}

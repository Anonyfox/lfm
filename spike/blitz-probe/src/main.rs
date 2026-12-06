//! Spike: lay out and paint real lfm pages with Blitz, headless, and time every step.
//! Usage: blitz-probe <out-dir> [--paint] [--system-fonts] [--repeat N] <index.html>...
use std::{path::{Path, PathBuf}, sync::Arc, time::Instant};
use anyrender::ImageRenderer;
use anyrender_vello_cpu::VelloCpuImageRenderer;
use blitz_dom::DocumentConfig;
use blitz_html::HtmlDocument;
use blitz_traits::net::{NetHandler, NetProvider, Request};
use blitz_traits::shell::{ColorScheme, Viewport};
mod par;
use parley::fontique::{Collection, CollectionOptions, SourceCache};

/// The compiler's in-memory output: every file of the page, ready before layout starts.
struct MemNet { files: std::collections::HashMap<String, bytes::Bytes>, log: bool }
impl MemNet {
    fn load(dir: &Path, raw: bool, log: bool) -> Self {
        let mut files = std::collections::HashMap::new();
        for e in std::fs::read_dir(dir).unwrap().flatten() {
            let p = e.path(); let mut b = std::fs::read(&p).unwrap();
            let ext = p.extension().and_then(|x| x.to_str()).unwrap_or("");
            if raw && matches!(ext, "webp" | "png" | "jpg" | "jpeg") {
                // The compiler decoded these for its own image pipeline already.
                if let Ok(img) = image::load_from_memory(&b) { let i = img.into_rgba8();
                    let mut r = b"LFMRGBA8".to_vec(); r.extend(i.width().to_le_bytes()); r.extend(i.height().to_le_bytes());
                    r.extend_from_slice(i.as_raw()); b = r; }
            }
            if raw && ext == "woff2" { if let Ok(d) = wuff::decompress_woff2(&b) { b = d; } }
            files.insert(url::Url::from_file_path(std::fs::canonicalize(&p).unwrap()).unwrap().to_string(), bytes::Bytes::from(b));
        }
        MemNet { files, log }
    }
}
impl NetProvider for MemNet {
    fn fetch(&self, _doc: usize, req: Request, h: Box<dyn NetHandler>) {
        let url = req.url.to_string();
        match self.files.get(&url) {
            Some(b) => { let n = b.len(); let t = Instant::now(); h.bytes(url.clone(), b.clone());
                if self.log { eprintln!("    res {:7.2} ms {:>8} B {}", ms(t), n, url.rsplit('/').next().unwrap_or("")); } }
            None => h.error(url, "not found".into()),
        }
    }
}
fn ms(t: Instant) -> f64 { t.elapsed().as_secs_f64() * 1000.0 }

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let out = PathBuf::from(&args[0]);
    let paint = args.iter().any(|a| a == "--paint");
    let sysfonts = args.iter().any(|a| a == "--system-fonts");
    let log = args.iter().any(|a| a == "--log");
    let scale: f64 = args.iter().position(|a| a == "--scale").map(|i| args[i + 1].parse().unwrap()).unwrap_or(1.0);
    let nonet = args.iter().any(|a| a == "--no-net");
    let repeat: usize = args.iter().position(|a| a == "--repeat").map(|i| args[i + 1].parse().unwrap()).unwrap_or(1);
    let pages: Vec<&String> = args.iter().filter(|a| a.ends_with(".html")).collect();
    std::fs::create_dir_all(&out).unwrap();

    let t = Instant::now();
    let mut fcx = parley::FontContext { source_cache: SourceCache::new_shared(),
        collection: Collection::new(CollectionOptions { shared: true, system_fonts: sysfonts }) };
    // A fallback face for generic families when system fonts are off (deterministic mode).
    let fallback = std::fs::read("/System/Library/Fonts/Supplemental/Arial.ttf").unwrap();
    fcx.collection.register_fonts(parley::fontique::Blob::new(Arc::new(fallback)), None);
    println!("font context once: {:.2} ms (system fonts: {sysfonts})", ms(t));

    for round in 0..repeat {
        for p in &pages {
            let html_path = PathBuf::from(p);
            let html = std::fs::read_to_string(&html_path).unwrap();
            let base = url::Url::from_file_path(std::fs::canonicalize(&html_path).unwrap()).unwrap();
            let name = html_path.parent().and_then(|p| p.parent()).and_then(Path::file_name)
                .map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
            let net = Arc::new(MemNet::load(html_path.parent().unwrap(), args.iter().any(|a| a == "--raw"), log && round == 0));
            if args.iter().any(|a| a == "--par") {
                let (wall, hs) = par::run(&html, base.as_str(), net.clone(), &fcx, args.iter().any(|a| a == "--threads"));
                println!("{round} {name:>12} three viewports in parallel: {wall:6.2} ms wall {hs:?}");
                continue;
            }
            let t0 = Instant::now();
            let mut doc = HtmlDocument::from_html(&html, DocumentConfig {
                base_url: Some(base.to_string()),
                net_provider: if nonet { None } else { Some(net.clone() as Arc<dyn NetProvider>) },
                font_ctx: Some(fcx.clone()),
                viewport: Some(Viewport::new(390, 844, 1.0, ColorScheme::Light)),
                ..Default::default()
            });
            let parse = ms(t0);
            let t1 = Instant::now();
            doc.handle_messages();
            let msgs = ms(t1);
            let mut line = format!("{round} {name:>12} parse {parse:6.2} res {msgs:6.2}");
            let mut total = parse + msgs;
            for &(w, h) in &[(390u32, 844u32), (768, 1024), (1440, 900)] {
                doc.set_viewport(Viewport::new(w, h, 1.0, ColorScheme::Light));
                let t2 = Instant::now();
                doc.resolve(0.0);
                let lay = ms(t2);
                let full_h = doc.root_element().final_layout().size.height.ceil().max(h as f32) as u32;
                let mut pm = 0.0;
                if paint {
                    let pw = ((w as f64) * scale) as u32; let fh = (((full_h.min(16000)) as f64) * scale) as u32;
                    let t3 = Instant::now();
                    let mut r = VelloCpuImageRenderer::new(pw, fh);
                    let mut buf = vec![0u8; (pw * fh * 4) as usize];
                    r.render(|s| blitz_paint::paint_scene(s, &mut doc, scale, pw, fh, 0, 0), &mut buf);
                    pm = ms(t3);
                    if round == 0 {
                        let f = std::fs::File::create(out.join(format!("{name}-{w}.png"))).unwrap();
                        let mut e = png::Encoder::new(std::io::BufWriter::new(f), pw, fh);
                        e.set_color(png::ColorType::Rgba); e.set_depth(png::BitDepth::Eight);
                        e.write_header().unwrap().write_image_data(&buf).unwrap();
                    }
                }
                // The scene without raster: what an analytic pixel-statistics painter would walk.
                let t4 = Instant::now();
                let mut rec = anyrender::Scene::new();
                blitz_paint::paint_scene(&mut rec, &mut doc, 1.0, w, full_h.min(16000), 0, 0);
                let rec_ms = ms(t4); let cmds = rec.commands.len();
                line += &format!(" rec {rec_ms:5.2} ({cmds} cmds)");
                total += lay + pm;
                line += &format!(" | {w}: layout {lay:6.2} paint {pm:6.2} h {full_h}");
            }
            println!("{line} | total {total:6.2} ms");
        }
    }
}

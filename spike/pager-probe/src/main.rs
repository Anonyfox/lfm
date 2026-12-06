//! Spike: our own paginator. Blitz lays the book out as one column; break opportunities come from the
//! recorded line boxes; chapters start on a new right-hand page; each page's commands are replayed into
//! Krilla with a page-number margin box. Usage: pager-probe out.pdf chapter.md...
use std::{collections::HashMap, sync::Arc, time::Instant};
use anyrender::recording::RenderCommand;
use blitz_dom::{DocumentConfig, LocalName};
use blitz_html::HtmlDocument;
use blitz_traits::shell::{ColorScheme, Viewport};
use krilla::{Document, geom::{PathBuilder, Point, Size, Transform}, num::NormalizedF32, page::PageSettings,
    paint::{Fill, FillRule}, text::{Font, GlyphId, KrillaGlyph}, color::rgb};
use kurbo::{PathEl, Shape};

const PX: f32 = 0.75; // CSS px to PDF pt
fn ms(t: Instant) -> f64 { t.elapsed().as_secs_f64() * 1e3 }

struct BlobData(peniko::Blob<u8>);
impl AsRef<[u8]> for BlobData { fn as_ref(&self) -> &[u8] { self.0.data() } }

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    let (page_w, page_h) = (5.5f32 * 96.0, 8.5f32 * 96.0); // px
    let (ml, mr, mt, mb) = (72.0f32, 58.0, 72.0, 77.0);     // inner, outer, top, bottom margins in px
    let (cw, ch) = (page_w - ml - mr, page_h - mt - mb);
    // 1. The book as HTML.
    let mut body = String::new(); let mut words = 0;
    for (i, p) in a[1..].iter().enumerate() {
        let md = std::fs::read_to_string(p).unwrap(); words += md.split_whitespace().count();
        let mut o = pulldown_cmark::Options::empty(); o.insert(pulldown_cmark::Options::ENABLE_TABLES);
        let mut h = String::new(); pulldown_cmark::html::push_html(&mut h, pulldown_cmark::Parser::new_ext(&md, o));
        body += &format!("<section class=chapter id=ch{i}>{h}</section>\n");
    }
    let css = "html{font:14px/1.45 Georgia,serif}body{margin:0}h1{font-size:26px;margin:0 0 1em}h2{font-size:19px}h3{font-size:15px}\
        p{margin:0 0 .6em;text-align:justify}pre,code{font:11.5px Menlo,monospace}pre{white-space:pre-wrap;background:#f4f1ea;padding:8px}\
        table{border-collapse:collapse;font-size:11px;width:100%}td,th{border:.5px solid #999;padding:2px 4px;vertical-align:top}";
    let html = format!("<!doctype html><html lang=en><head><style>{css}</style></head><body>{body}</body></html>");
    // 2. Layout in one column at the text block's width.
    let mut fcx = parley::FontContext { source_cache: parley::fontique::SourceCache::new_shared(),
        collection: parley::fontique::Collection::new(parley::fontique::CollectionOptions { shared: true, system_fonts: false }) };
    for f in ["/System/Library/Fonts/Supplemental/Georgia.ttf", "/System/Library/Fonts/Supplemental/Georgia Bold.ttf",
              "/System/Library/Fonts/Supplemental/Georgia Italic.ttf", "/System/Library/Fonts/Menlo.ttc"] {
        fcx.collection.register_fonts(parley::fontique::Blob::new(Arc::new(std::fs::read(f).unwrap())), None);
    }
    let t0 = Instant::now();
    let mut doc = HtmlDocument::from_html(&html, DocumentConfig { font_ctx: Some(fcx),
        viewport: Some(Viewport::new(cw as u32, ch as u32, 1.0, ColorScheme::Light)), ..Default::default() });
    doc.handle_messages(); doc.resolve(0.0);
    let total_h = doc.root_element().final_layout().size.height;
    let t_layout = ms(t0);
    let t1 = Instant::now();
    let mut scene = anyrender::Scene::new();
    blitz_paint::paint_scene(&mut scene, &mut doc, 1.0, cw as u32, total_h as u32 + 10, 0, 0);
    let t_record = ms(t1);
    // 3. Break opportunities: nothing may cut a line box (glyph run band) or a filled box shorter than a page.
    let t2 = Instant::now();
    let mut bands: Vec<(f32, f32)> = Vec::new();
    let mut bbox: Vec<(f32, f32)> = Vec::with_capacity(scene.commands.len());
    for c in &scene.commands {
        let r = match c {
            RenderCommand::GlyphRun(g) => { let (mut lo, mut hi) = (f32::MAX, f32::MIN);
                for gl in &g.glyphs { let p = g.transform * kurbo::Point::new(gl.x as f64, gl.y as f64); lo = lo.min(p.y as f32 - g.font_size); hi = hi.max(p.y as f32 + g.font_size * 0.3); }
                if lo <= hi { bands.push((lo, hi)); } (lo, hi) }
            RenderCommand::Fill(f) => { let b = (f.transform * f.shape.clone()).bounding_box(); (b.y0 as f32, b.y1 as f32) }
            RenderCommand::Stroke(s) => { let b = (s.transform * s.shape.clone()).bounding_box(); (b.y0 as f32, b.y1 as f32) }
            _ => (f32::MIN, f32::MAX),
        };
        bbox.push(r);
    }
    bands.sort_by(|x, y| x.0.partial_cmp(&y.0).unwrap());
    let mut merged: Vec<(f32, f32)> = Vec::new();
    for b in bands { match merged.last_mut() { Some(m) if b.0 < m.1 => m.1 = m.1.max(b.1), _ => merged.push(b) } }
    // Chapter starts are forced breaks.
    let chapters: Vec<f32> = doc.query_selector_all(".chapter").unwrap().iter()
        .map(|id| doc.get_node(*id).unwrap().absolute_position(0.0, 0.0).y).collect();
    let mut breaks = vec![0.0f32];
    let mut top = 0.0f32;
    while top < total_h - 1.0 {
        let limit = top + ch;
        let next_ch = chapters.iter().copied().find(|&c| c > top + 1.0 && c < limit);
        let mut cut = if let Some(c) = next_ch { c } else if limit >= total_h { total_h } else {
            // The last gap between bands at or before the limit.
            let mut best = top + ch;
            for &(lo, hi) in merged.iter() { if lo < limit && hi > limit { best = lo; break; } if lo >= limit { break; } }
            best
        };
        if cut <= top + 1.0 { cut = limit; }
        breaks.push(cut); top = cut;
    }
    let t_break = ms(t2);
    // 4. One PDF page per slice; chapters start on right-hand (odd) pages.
    let t3 = Instant::now();
    let mut pdf = Document::new();
    let mut fonts: HashMap<(u64, u32), Font> = HashMap::new();
    let mut page_no = 0usize; let mut glyphs_out = 0usize;
    for w in breaks.windows(2) {
        let (y0, y1) = (w[0], w[1]);
        if chapters.iter().any(|&c| (c - y0).abs() < 1.0) && page_no % 2 == 1 {
            page_no += 1; let p = pdf.start_page_with(PageSettings::new(Size::from_wh(page_w * PX, page_h * PX).unwrap())); p.finish();
        }
        page_no += 1;
        let mut page = pdf.start_page_with(PageSettings::new(Size::from_wh(page_w * PX, page_h * PX).unwrap()));
        let mut s = page.surface();
        let inner = if page_no % 2 == 1 { ml } else { mr };
        s.push_transform(&Transform::from_row(PX, 0.0, 0.0, PX, inner * PX, (mt - y0) * PX));
        let mut clip = PathBuilder::new(); clip.push_rect(krilla::geom::Rect::from_xywh(0.0, y0, cw, y1 - y0).unwrap());
        s.push_clip_path(&clip.finish().unwrap(), &FillRule::NonZero);
        for (c, &(lo, hi)) in scene.commands.iter().zip(&bbox) {
            if hi < y0 || lo > y1 { continue; }
            match c {
                RenderCommand::Fill(f) => if let anyrender::Paint::Solid(col) = &f.brush {
                    let c8 = col.to_rgba8(); s.set_fill(Some(Fill { paint: rgb::Color::new(c8.r, c8.g, c8.b).into(), opacity: NormalizedF32::new(c8.a as f32 / 255.0).unwrap(), rule: FillRule::NonZero }));
                    let mut pb = PathBuilder::new();
                    for el in (f.transform * f.shape.clone()).elements() { match *el {
                        PathEl::MoveTo(p) => pb.move_to(p.x as f32, p.y as f32), PathEl::LineTo(p) => pb.line_to(p.x as f32, p.y as f32),
                        PathEl::QuadTo(p1, p) => pb.quad_to(p1.x as f32, p1.y as f32, p.x as f32, p.y as f32),
                        PathEl::CurveTo(p1, p2, p) => pb.cubic_to(p1.x as f32, p1.y as f32, p2.x as f32, p2.y as f32, p.x as f32, p.y as f32),
                        PathEl::ClosePath => pb.close() } }
                    if let Some(p) = pb.finish() { s.draw_path(&p); } },
                RenderCommand::GlyphRun(g) => {
                    let key = (g.font_data.data.id(), g.font_data.index);
                    let font = fonts.entry(key).or_insert_with(|| Font::new(krilla::Data::from(Arc::new(BlobData(g.font_data.data.clone())) as Arc<dyn AsRef<[u8]> + Send + Sync>), g.font_data.index).unwrap()).clone();
                    if let anyrender::Paint::Solid(col) = &g.brush { let c8 = col.to_rgba8();
                        s.set_fill(Some(Fill { paint: rgb::Color::new(c8.r, c8.g, c8.b).into(), opacity: NormalizedF32::ONE, rule: FillRule::NonZero })); }
                    let pts: Vec<kurbo::Point> = g.glyphs.iter().map(|gl| g.transform * kurbo::Point::new(gl.x as f64, gl.y as f64)).collect();
                    if pts.is_empty() { continue; }
                    let kg: Vec<KrillaGlyph> = g.glyphs.iter().enumerate().map(|(i, gl)| {
                        let adv = if i + 1 < pts.len() { (pts[i + 1].x - pts[i].x) as f32 / g.font_size } else { 0.0 };
                        KrillaGlyph::new(GlyphId::new(gl.id), adv, 0.0, -((pts[i].y - pts[0].y) as f32) / g.font_size, 0.0, 0..0, None) }).collect();
                    glyphs_out += kg.len();
                    s.draw_glyphs(Point::from_xy(pts[0].x as f32, pts[0].y as f32), &kg, font, "", g.font_size, false);
                }
                _ => {}
            }
        }
        s.pop(); s.pop();
        // The bottom margin box: the page number.
        let num = page_no.to_string();
        s.set_fill(Some(Fill { paint: rgb::Color::new(60, 60, 60).into(), opacity: NormalizedF32::ONE, rule: FillRule::NonZero }));
        if let Some(f) = fonts.values().next().cloned() { s.draw_text(Point::from_xy(page_w * PX / 2.0, (page_h - 40.0) * PX), f, 9.0, &num, false, krilla::text::TextDirection::Auto); }
        s.finish(); page.finish();
    }
    let bytes = pdf.finish().unwrap();
    let t_pdf = ms(t3);
    std::fs::write(&a[0], &bytes).unwrap();
    println!("{} chapters, {words} words, {} commands, column {total_h:.0}px -> {page_no} pages, {glyphs_out} glyphs, pdf {} KB",
        a.len() - 1, scene.commands.len(), bytes.len() / 1024);
    println!("layout {t_layout:.1} ms | record {t_record:.1} ms | breaks {t_break:.2} ms | krilla {t_pdf:.1} ms | total {:.1} ms ({:.2} ms/page)",
        t_layout + t_record + t_break + t_pdf, (t_layout + t_record + t_break + t_pdf) / page_no as f64);
}

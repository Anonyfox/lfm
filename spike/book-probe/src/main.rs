//! Spike: a ~200-page book (lfm's own docs as chapters) through fulgur (Blitz + its paginator + Krilla).
use std::time::Instant;
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let out = &args[0];
    let mut body = String::new();
    let mut words = 0;
    for (i, p) in args[1..].iter().enumerate() {
        let md = std::fs::read_to_string(p).unwrap();
        words += md.split_whitespace().count();
        let mut opts = pulldown_cmark::Options::empty();
        opts.insert(pulldown_cmark::Options::ENABLE_TABLES); opts.insert(pulldown_cmark::Options::ENABLE_FOOTNOTES);
        let mut html = String::new();
        pulldown_cmark::html::push_html(&mut html, pulldown_cmark::Parser::new_ext(&md, opts));
        body += &format!("<section class=chapter id=ch{i}>{html}</section>\n");
    }
    let css = r#"
@page { size: 5.5in 8.5in; margin: 0.75in 0.6in 0.8in 0.75in;
  @bottom-center { content: counter(page); font: 9pt Georgia; } @top-center { content: "lfm, the book"; font: italic 8pt Georgia; } }
html { font: 10.5pt/1.45 Georgia, serif; hyphens: auto; }
h1 { font-size: 20pt; margin: 0 0 1em; break-before: page; } h2 { font-size: 14pt; break-after: avoid; } h3 { font-size: 11.5pt; break-after: avoid; }
p { margin: 0 0 0.6em; text-align: justify; orphans: 2; widows: 2; }
pre, code { font: 8.5pt Menlo, monospace; } pre { white-space: pre-wrap; background: #f4f1ea; padding: 6pt; break-inside: avoid; }
table { border-collapse: collapse; font-size: 8.5pt; width: 100%; } td, th { border: 0.5pt solid #999; padding: 2pt 4pt; vertical-align: top; }
.chapter { break-before: page; }
"#;
    let html = format!("<!doctype html><html lang=en><head><meta charset=utf-8><title>lfm</title><style>{css}</style></head><body>{body}</body></html>");
    let t = Instant::now();
    let engine = fulgur::Engine::builder().title("lfm").bookmarks(true).tagged(true).build();
    let tb = Instant::now(); let _ = engine.render_html("<p>warm</p>"); eprintln!("warm-up (fonts, init): {:.0} ms", tb.elapsed().as_secs_f64() * 1e3);
    let t = Instant::now();
    let tl = Instant::now(); let _lay = engine.layout(&html); eprintln!("layout only: {:.0} ms", tl.elapsed().as_secs_f64() * 1e3);
    let t = Instant::now();
    let pdf = engine.render_html(&html).unwrap();
    if std::env::var("LOOP").is_ok() { for _ in 0..20 { let _ = engine.render_html(&html); } }
    let el = t.elapsed().as_secs_f64() * 1e3;
    std::fs::write(out, &pdf).unwrap();
    let pages = pdf.windows(10).filter(|w| w == b"/Type /Page" || w == b"/Type/Page").count();
    println!("{} chapters, {words} words, html {} KB -> pdf {} KB, ~{pages} page objects, {el:.0} ms ({:.2} ms/page)",
        args.len() - 1, html.len() / 1024, pdf.len() / 1024, el / pages.max(1) as f64);
}

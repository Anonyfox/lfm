//! Spike: parse real pages with html5ever into its reference DOM, time it, count nodes and errors.
use html5ever::{parse_document, tendril::TendrilSink, ParseOpts};
use markup5ever_rcdom::{Handle, RcDom};
use std::time::Instant;
fn count(h: &Handle) -> usize { 1 + h.children.borrow().iter().map(count).sum::<usize>() }
fn main() {
    let a: Vec<String> = std::env::args().collect();
    let reps: usize = a[1].parse().unwrap();
    for p in &a[2..] {
        let html = std::fs::read_to_string(p).unwrap();
        let mut best = f64::MAX; let mut nodes = 0; let mut errs = 0;
        for r in 0..reps {
            let t = Instant::now();
            let dom = parse_document(RcDom::default(), ParseOpts::default()).one(html.as_str());
            let e = t.elapsed().as_secs_f64() * 1000.0; if e < best { best = e; }
            if r == 0 { nodes = count(&dom.document); errs = dom.errors.borrow().len(); }
        }
        println!("html5ever  {:<60} {:>8} B  best {:6.3} ms  nodes {:6}  errors {}", p, html.len(), best, nodes, errs);
    }
}

//! Spike: Formualizer recalculates lfm's real .xlsx files; any cached value lfm wrote that differs is a finding.
use formualizer::workbook::{XlsxRecalculateOptions, recalculate_xlsx_file};
use std::time::Instant;
fn main() {
    let (mut total, mut n, mut worst) = (0.0f64, 0, 0.0f64);
    for p in std::env::args().skip(1) {
        let t = Instant::now();
        // Written beside the input as <name>.recalc.xlsx, so the input keeps the values lfm cached.
        let out = format!("{p}.recalc.xlsx");
        match recalculate_xlsx_file(std::path::Path::new(&p), Some(std::path::Path::new(&out)), XlsxRecalculateOptions::default()) {
            Ok(r) => { let e = t.elapsed().as_secs_f64() * 1e3; total += e; n += 1; worst = worst.max(e);
                println!("{e:7.2} ms  formulas {:>4}  evaluated {:>4}  errors {:>3}  cached values that differ {:>3}  {}", r.formula_cells, r.summary.evaluated, r.summary.errors, r.cache_cells_changed,
                    p.rsplit('/').next().unwrap()); }
            Err(e) => println!("ERROR {p}: {e}"),
        }
    }
    println!("{n} files, mean {:.2} ms, worst {worst:.2} ms", total / n.max(1) as f64);
}

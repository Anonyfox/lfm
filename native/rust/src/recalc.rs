//! The spreadsheet's second opinion (spreadsheet.md 6.4): Formualizer reads the .xlsx bytes lfm wrote,
//! recalculates every formula in memory with its own parser and evaluator, and answers each formula
//! cell's value, for the caller to compare with the values lfm cached. Nothing is written.
//!
//! Formualizer is built without its system clock: TODAY and NOW read the instant the request names
//! (the Unix epoch when it names none), so a workbook's answer never depends on when it is checked.
//! Formulas are read as Excel reads a file without dynamic-array metadata (legacy implicit
//! intersection). A package Formualizer refuses (a `<dimension>` smaller than the sheet's cells, a
//! formula it cannot parse) is answered with its message.
use crate::util::{par_map, Frame};
use formualizer::workbook::{LegacyFormulaEvidence, XlsxRecalculateOptions};
use formualizer::eval::engine::DeterministicMode;
use formualizer::eval::timezone::TimeZoneSpec;
use formualizer::{LiteralValue, Workbook};
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
struct Request {
    /// Each workbook's bytes, as blobs.
    workbooks: Vec<[u64; 2]>,
    /// The instant TODAY and NOW observe, in Unix seconds (UTC).
    #[serde(default)]
    now: i64,
}

/// A formula cell's value: `["n", 1.5]`, `["s", "text"]`, `["b", true]`, `["e", "#DIV/0!"]` or
/// `["blank"]`.
#[derive(Serialize, Debug, PartialEq)]
#[serde(untagged)]
enum Value {
    Number(&'static str, f64),
    Text(&'static str, String),
    Logical(&'static str, bool),
    Error(&'static str, String),
    Blank((&'static str,)),
}

#[derive(Serialize, Debug, PartialEq)]
struct Cell {
    /// Index into the workbook's `sheets`.
    sheet: usize,
    /// The cell's A1 reference, such as `B7`.
    cell: String,
    value: Value,
}

#[derive(Serialize, Debug)]
#[serde(untagged)]
enum Outcome {
    Refused { error: String },
    Done { sheets: Vec<String>, cells: Vec<Cell> },
}

#[derive(Serialize)]
struct Response {
    workbooks: Vec<Outcome>,
}

/// A column number (1-based) as letters: 1 is A, 27 is AA.
fn letters(mut col: u32) -> String {
    let mut s = Vec::new();
    while col > 0 {
        let r = (col - 1) % 26;
        s.push(b'A' + r as u8);
        col = (col - 1) / 26;
    }
    s.reverse();
    String::from_utf8(s).unwrap_or_default()
}

fn value(v: LiteralValue) -> Value {
    match v {
        LiteralValue::Int(i) => Value::Number("n", i as f64),
        // Formualizer turns a non-finite result into #NUM! itself; this keeps the answer valid JSON.
        LiteralValue::Number(n) if n.is_finite() => Value::Number("n", n),
        LiteralValue::Number(_) => Value::Error("e", "#NUM!".into()),
        LiteralValue::Text(t) => Value::Text("s", t),
        LiteralValue::Boolean(b) => Value::Logical("b", b),
        LiteralValue::Error(e) => Value::Error("e", e.kind.to_string()),
        LiteralValue::Empty => Value::Blank(("blank",)),
        // A spilled array's anchor holds its first element, as the file caches it.
        LiteralValue::Array(rows) => match rows.into_iter().next().and_then(|r| r.into_iter().next()) {
            Some(first) => value(first),
            None => Value::Blank(("blank",)),
        },
        // A source-preserving workbook reads temporal values as serial numbers already; this is
        // the same conversion for any that remain.
        LiteralValue::Pending => Value::Error("e", "#CALC!".into()),
        other => match other.as_serial_number() {
            Some(n) => Value::Number("n", n),
            None => Value::Error("e", "#VALUE!".into()),
        },
    }
}

fn options(now: i64) -> Result<XlsxRecalculateOptions, String> {
    let mut o = XlsxRecalculateOptions::default();
    // par_map already distributes the files over the engine pool. Formualizer
    // would otherwise start a second pool of one thread per core for *each*
    // file, even for a handful of formulas and even with LFM_DOMAINS=1.
    o.eval_config.enable_parallel = false;
    let at = chrono::DateTime::from_timestamp(now, 0).ok_or_else(|| format!("now {now} is out of range"))?;
    o.eval_config.deterministic_mode = DeterministicMode::Enabled { timestamp_utc: at, timezone: TimeZoneSpec::Utc };
    // Excel reads every formula of a file without dynamic-array metadata as a legacy formula; lfm
    // writes no calcChain, so Formualizer's default (only formulas listed there) would not.
    o.legacy_formulas = LegacyFormulaEvidence::Always;
    Ok(o)
}

fn recalculate(bytes: &[u8], now: i64) -> Outcome {
    let run = || -> Result<Outcome, String> {
        let mut wb = Workbook::open_preserving(bytes.to_vec(), options(now)?).map_err(|e| e.to_string())?;
        wb.evaluate_all().map_err(|e| e.to_string())?;
        let sheets = wb.sheet_names();
        let mut cells = Vec::new();
        for (i, name) in sheets.iter().enumerate() {
            let Some((rows, cols)) = wb.sheet_dimensions(name) else { continue };
            for row in 1..=rows {
                for col in 1..=cols {
                    if wb.get_formula(name, row, col).is_some() {
                        let v = wb.get_value(name, row, col).unwrap_or(LiteralValue::Empty);
                        cells.push(Cell { sheet: i, cell: format!("{}{row}", letters(col)), value: value(v) });
                    }
                }
            }
        }
        Ok(Outcome::Done { sheets, cells })
    };
    run().unwrap_or_else(|error| Outcome::Refused { error })
}

pub fn run(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let books = req.workbooks.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
    let workbooks = par_map(&books, |b| recalculate(b, req.now), |_, e| Outcome::Refused { error: format!("panic: {e}") });
    crate::util::answer(&Response { workbooks })
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::io::Write;

    /// A stored (uncompressed) zip of `parts`, enough for a test package.
    pub(crate) fn zip(parts: &[(&str, &str)]) -> Vec<u8> {
        let crc = |d: &[u8]| {
            let mut c = !0u32;
            for &b in d {
                c ^= b as u32;
                for _ in 0..8 {
                    c = if c & 1 == 1 { (c >> 1) ^ 0xEDB8_8320 } else { c >> 1 };
                }
            }
            !c
        };
        let (mut out, mut dir) = (Vec::new(), Vec::new());
        for (name, data) in parts {
            let (n, d) = (name.as_bytes(), data.as_bytes());
            let off = out.len() as u32;
            let head = |sig: u32, central: bool| {
                let mut h = Vec::new();
                h.write_all(&sig.to_le_bytes()).unwrap();
                if central { h.write_all(&20u16.to_le_bytes()).unwrap(); }
                for v in [20u16, 0, 0, 0, 0x21] { h.write_all(&v.to_le_bytes()).unwrap(); }
                for v in [crc(d), d.len() as u32, d.len() as u32] { h.write_all(&v.to_le_bytes()).unwrap(); }
                h.write_all(&(n.len() as u16).to_le_bytes()).unwrap();
                h.write_all(&0u16.to_le_bytes()).unwrap();
                if central {
                    for v in [0u16, 0, 0] { h.write_all(&v.to_le_bytes()).unwrap(); }
                    h.write_all(&0u32.to_le_bytes()).unwrap();
                    h.write_all(&off.to_le_bytes()).unwrap();
                }
                h.extend_from_slice(n);
                h
            };
            out.extend(head(0x0403_4b50, false));
            out.extend_from_slice(d);
            dir.extend(head(0x0201_4b50, true));
        }
        let (start, size, count) = (out.len() as u32, dir.len() as u32, parts.len() as u16);
        out.extend(dir);
        out.extend_from_slice(&0x0605_4b50u32.to_le_bytes());
        for v in [0u16, 0, count, count] { out.extend_from_slice(&v.to_le_bytes()); }
        out.extend_from_slice(&size.to_le_bytes());
        out.extend_from_slice(&start.to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes());
        out
    }

    pub(crate) const CONTENT_TYPES: &str = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#;
    pub(crate) const RELS: &str = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#;
    pub(crate) const WORKBOOK: &str = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Budget" sheetId="1" r:id="rId1"/></sheets></workbook>"#;
    pub(crate) const WORKBOOK_RELS: &str = r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#;

    pub(crate) fn sheet(dimension: &str) -> String {
        format!(
            r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="{dimension}"/><sheetData><row r="1"><c r="A1"><v>2</v></c><c r="B1"><v>3</v></c><c r="C1"><f>A1*B1</f><v>6</v></c></row><row r="2"><c r="A2"><f>A1/0</f><v>0</v></c><c r="B2" t="str"><f>"x"&amp;C1</f><v>x</v></c><c r="C2" t="b"><f>C1&gt;5</f><v>0</v></c></row><row r="3"><c r="A3"><f>TODAY()</f><v>0</v></c></row></sheetData></worksheet>"#
        )
    }

    pub(crate) fn package(dimension: &str) -> Vec<u8> {
        zip(&[
            ("[Content_Types].xml", CONTENT_TYPES),
            ("_rels/.rels", RELS),
            ("xl/workbook.xml", WORKBOOK),
            ("xl/_rels/workbook.xml.rels", WORKBOOK_RELS),
            ("xl/worksheets/sheet1.xml", &sheet(dimension)),
        ])
    }

    #[test]
    fn every_formula_cell_recalculated_with_the_callers_clock() {
        // 2026-12-13T12:00:00Z: serial 46369.
        let Outcome::Done { sheets, cells } = recalculate(&package("A1:C3"), 1_797_163_200) else { panic!("refused") };
        assert_eq!(sheets, vec!["Budget".to_string()]);
        let got: Vec<(&str, &Value)> = cells.iter().map(|c| (c.cell.as_str(), &c.value)).collect();
        assert_eq!(
            got,
            vec![
                ("C1", &Value::Number("n", 6.0)),
                ("A2", &Value::Error("e", "#DIV/0!".into())),
                ("B2", &Value::Text("s", "x6".into())),
                ("C2", &Value::Logical("b", true)),
                ("A3", &Value::Number("n", 46369.0)),
            ]
        );
    }

    #[test]
    fn a_dimension_smaller_than_the_cells_is_refused_with_formualizers_message() {
        match recalculate(&package("A1"), 0) {
            Outcome::Refused { error } => assert!(error.contains("dimension"), "{error}"),
            o => panic!("not refused: {o:?}"),
        }
    }

    #[test]
    fn column_letters() {
        assert_eq!((letters(1), letters(26), letters(27), letters(702), letters(703)), ("A".into(), "Z".into(), "AA".into(), "ZZ".into(), "AAA".into()));
    }
}

#[cfg(test)]
mod speed {
    /// LFM_XLSX_CORPUS=<folder of .xlsx> cargo test --release recalc::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn per_workbook() {
        let dir = std::env::var("LFM_XLSX_CORPUS").expect("LFM_XLSX_CORPUS names a folder of .xlsx files");
        let mut files: Vec<_> = std::fs::read_dir(dir).unwrap().filter_map(|e| Some(e.ok()?.path())).filter(|p| p.extension().is_some_and(|e| e == "xlsx")).collect();
        files.sort();
        let (mut total, mut worst) = (0.0f64, 0.0f64);
        for p in &files {
            let bytes = std::fs::read(p).unwrap();
            let t = std::time::Instant::now();
            let o = super::recalculate(&bytes, 0);
            let ms = t.elapsed().as_secs_f64() * 1e3;
            total += ms;
            worst = worst.max(ms);
            let what = match &o {
                super::Outcome::Done { cells, .. } => format!("{} formula cells", cells.len()),
                super::Outcome::Refused { error } => format!("refused: {error}"),
            };
            eprintln!("{ms:7.2} ms  {what}  {}", p.file_name().unwrap().to_string_lossy());
        }
        eprintln!("{} workbooks, mean {:.2} ms, worst {worst:.2} ms", files.len(), total / files.len().max(1) as f64);
    }
}

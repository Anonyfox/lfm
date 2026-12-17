//! Schema validation of Office parts (design 6.6, layer 3): every XML part of an .xlsx, .docx or .pptx
//! against ECMA-376 transitional and the Microsoft extension schemas lfm's writers use, with libxml2
//! (vendor/libxml2, compiled with src/xsd.c, its glue).
//!
//! Each format's schema set is compiled once per process, the first time a part of that format is
//! checked, and then shared by every thread: libxml2 only reads a compiled schema while validating.
//! Markup compatibility is applied before validating (src/xsd.c): ignorable namespaces are removed and
//! mc:AlternateContent becomes its fallback. A part's root that its format's set does not declare
//! (a VML drawing, custom XML) is answered as unchecked, never as invalid.
use crate::util::{par_map, Frame};
use serde::{Deserialize, Serialize};
use std::ffi::{c_char, c_int, c_void};
use std::sync::OnceLock;

mod built {
    include!(concat!(env!("OUT_DIR"), "/schemas.rs"));
}

#[repr(C)]
struct File {
    name: *const c_char,
    data: *const u8,
    len: usize,
}

type Report = extern "C" fn(ctx: *mut c_void, offset: i64, line: c_int, column: c_int, code: c_int, warning: c_int, message: *const u8, len: usize);

unsafe extern "C" {
    fn lfm_xsd_compile(driver: *const u8, driver_len: usize, files: *const File, n: usize, report: Report, ctx: *mut c_void) -> *mut c_void;
    fn lfm_xsd_validate(schema: *mut c_void, bytes: *const u8, len: usize, report: Report, ctx: *mut c_void, root_ns: *mut c_char, cap: usize) -> c_int;
}

/// libxml2's cvc-elt.1: no global declaration for the validation root.
const NO_DECLARATION: c_int = 1845;

/// What every format's set holds: the package parts, document properties and DrawingML (themes,
/// pictures), with Microsoft's DrawingML extensions.
const COMMON: [&str; 9] = [
    "opc-contentTypes.xsd",
    "opc-relationships.xsd",
    "opc-coreProperties.xsd",
    "shared-documentPropertiesExtended.xsd",
    "shared-documentPropertiesCustom.xsd",
    "dml-main.xsd",
    "dml-picture.xsd",
    "ms-a14.xsd",
    "ms-adec.xsd",
];

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Hash, Debug)]
#[serde(rename_all = "lowercase")]
pub enum Format {
    Xlsx,
    Docx,
    Pptx,
}

impl Format {
    /// The schemas this format's set imports besides COMMON; what they import comes with them.
    fn roots(self) -> &'static [&'static str] {
        match self {
            Format::Xlsx => &[
                "sml.xsd", "dml-spreadsheetDrawing.xsd", "dml-chart.xsd", "dml-chartDrawing.xsd", "vml-main.xsd",
                "vml-officeDrawing.xsd", "vml-spreadsheetDrawing.xsd", "ms-x14.xsd", "ms-x15.xsd", "ms-x16.xsd",
                "ms-xm.xsd", "ms-xr.xsd", "ms-xr2.xsd", "ms-xr6.xsd", "ms-xr10.xsd",
            ],
            Format::Docx => &[
                "wml.xsd", "dml-wordprocessingDrawing.xsd", "dml-chart.xsd", "shared-math.xsd", "vml-main.xsd",
                "vml-officeDrawing.xsd", "vml-wordprocessingDrawing.xsd", "ms-w14.xsd",
            ],
            Format::Pptx => &["pml.xsd", "dml-chart.xsd", "vml-main.xsd", "vml-officeDrawing.xsd", "vml-presentationDrawing.xsd", "ms-p14.xsd"],
        }
    }
}

/// A compiled set; libxml2 frees nothing of it while lfm runs.
struct Schema(*mut c_void);
// SAFETY: a compiled xmlSchema is only read by validation contexts, each owned by one thread.
unsafe impl Send for Schema {}
unsafe impl Sync for Schema {}

/// The driver schema of a format: xml.xsd first (WordprocessingML imports its namespace without a
/// location), then COMMON and the format's roots.
fn driver(format: Format) -> String {
    let mut d = String::from("<xsd:schema xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\">");
    for name in std::iter::once("xml.xsd").chain(COMMON).chain(format.roots().iter().copied()) {
        let (_, tns, _) = built::FILES.iter().find(|(n, _, _)| *n == name).expect("a set names a schema assets/ooxml holds");
        d.push_str(&format!("<xsd:import namespace=\"{tns}\" schemaLocation=\"{name}\"/>"));
    }
    d.push_str("</xsd:schema>");
    d
}

/// The files the loader serves, by every name they are imported by; the names live as long as lfm.
fn table() -> &'static [File] {
    struct Table(Vec<File>);
    // SAFETY: every pointer is into static data.
    unsafe impl Send for Table {}
    unsafe impl Sync for Table {}
    static T: OnceLock<Table> = OnceLock::new();
    let leak = |s: &str| std::ffi::CString::new(s).expect("schema names have no NUL").into_raw() as *const c_char;
    &T.get_or_init(|| {
        let mut t: Vec<File> = built::FILES.iter().map(|(n, _, d)| File { name: leak(n), data: d.as_ptr(), len: d.len() }).collect();
        for (alias, target) in built::ALIASES {
            let (_, _, d) = built::FILES.iter().find(|(n, _, _)| n == target).expect("an alias names a file");
            t.push(File { name: leak(alias), data: d.as_ptr(), len: d.len() });
        }
        Table(t)
    })
    .0
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct Problem {
    /// 1-based; 0 when libxml2 knows no position.
    line: u32,
    /// 1-based, in characters; 0 when unknown.
    column: u32,
    message: String,
}

#[derive(Default)]
struct Collected {
    raw: Vec<(i64, c_int, c_int, c_int, String)>,
    /// libxml2's warnings: skipped imports while compiling, nothing that decides validity.
    warnings: Vec<String>,
}

extern "C" fn collect(ctx: *mut c_void, offset: i64, line: c_int, column: c_int, code: c_int, warning: c_int, message: *const u8, len: usize) {
    // SAFETY: `ctx` is the `Collected` the caller passed for this call; the message lives for it.
    let c = unsafe { &mut *(ctx as *mut Collected) };
    let msg = if message.is_null() { String::new() } else { String::from_utf8_lossy(unsafe { std::slice::from_raw_parts(message, len) }).into_owned() };
    if warning != 0 {
        c.warnings.push(msg);
    } else {
        c.raw.push((offset, line, column, code, msg));
    }
}

fn compile(format: Format) -> Result<&'static Schema, String> {
    static SETS: [OnceLock<Result<Schema, String>>; 3] = [OnceLock::new(), OnceLock::new(), OnceLock::new()];
    let i = format as usize;
    SETS[i]
        .get_or_init(|| {
            let d = driver(format);
            let t = table();
            let mut c = Collected::default();
            // SAFETY: the driver and table outlive the call; `c` is only touched by `collect`.
            let s = unsafe { lfm_xsd_compile(d.as_ptr(), d.len(), t.as_ptr(), t.len(), collect, &mut c as *mut _ as *mut c_void) };
            if s.is_null() {
                // A schema that failed to load is a warning, and it explains the errors after it.
                let why: Vec<String> = c.warnings.into_iter().filter(|w| !w.contains("Skipping import")).chain(c.raw.into_iter().map(|r| r.4)).take(8).collect();
                Err(format!("the {format:?} schemas do not compile: {}", why.join("; ")))
            } else {
                Ok(Schema(s))
            }
        })
        .as_ref()
        .map_err(Clone::clone)
}

/// Line and column (1-based, in characters) of the start tag that ends before `offset`.
fn position(bytes: &[u8], offset: usize) -> (u32, u32) {
    let end = offset.min(bytes.len());
    let start = bytes[..end].iter().rposition(|&b| b == b'<').unwrap_or(0);
    let line = 1 + bytes[..start].iter().filter(|&&b| b == b'\n').count();
    let from = bytes[..start].iter().rposition(|&b| b == b'\n').map_or(0, |i| i + 1);
    // Characters, not bytes: UTF-8 continuation bytes do not start one.
    let column = 1 + bytes[from..start].iter().filter(|&&b| b & 0xC0 != 0x80).count();
    (line as u32, column as u32)
}

#[derive(Serialize, Debug, PartialEq)]
#[serde(untagged)]
enum Outcome {
    /// Validated: every problem, none when the part is valid.
    Checked { problems: Vec<Problem> },
    /// The format's schemas declare nothing for this root namespace.
    Unchecked { unchecked: String },
}

fn check(schema: &Schema, bytes: &[u8]) -> Result<Outcome, String> {
    let mut c = Collected::default();
    let mut ns = [0 as c_char; 512];
    // SAFETY: `bytes` and `ns` outlive the call; `c` is only touched by `collect`.
    let r = unsafe { lfm_xsd_validate(schema.0, bytes.as_ptr(), bytes.len(), collect, &mut c as *mut _ as *mut c_void, ns.as_mut_ptr(), ns.len()) };
    if r == -2 {
        return Err("libxml2 could not validate the part".into());
    }
    if r == 1 && c.raw.iter().any(|r| r.3 == NO_DECLARATION) {
        // SAFETY: lfm_xsd_validate wrote a NUL-terminated string within `ns`.
        let root = unsafe { std::ffi::CStr::from_ptr(ns.as_ptr()) }.to_string_lossy().into_owned();
        return Ok(Outcome::Unchecked { unchecked: root });
    }
    let problems = c
        .raw
        .into_iter()
        .map(|(offset, line, column, _, message)| {
            let (line, column) = if offset >= 0 { position(bytes, offset as usize) } else { (line.max(0) as u32, column.max(0) as u32) };
            Problem { line, column, message }
        })
        .collect();
    Ok(Outcome::Checked { problems })
}

#[derive(Deserialize)]
struct Request {
    format: Format,
    /// Each part's bytes, as blobs.
    parts: Vec<[u64; 2]>,
}

#[derive(Serialize)]
#[serde(untagged)]
enum Answer {
    Done(Outcome),
    Failed { error: String },
}

#[derive(Serialize)]
struct Response {
    parts: Vec<Answer>,
}

#[derive(Deserialize)]
struct Prepare {
    format: Format,
}

/// Starts compiling a format's schema set on the engines' pool and answers at once, so a
/// [`validate`] later waits only for what is left of it (nothing once it is done): a deliverable
/// asks before it writes the files it validates. A set that does not compile says so to the
/// validate that needs it.
pub fn prepare(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Prepare = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    crate::util::pool().spawn(move || {
        let _ = compile(req.format);
    });
    crate::util::answer(&serde_json::json!({}))
}

pub fn validate(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let parts = req.parts.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
    if parts.is_empty() {
        return crate::util::answer(&Response { parts: Vec::new() });
    }
    let schema = compile(req.format)?;
    let one = |p: &&[u8]| check(schema, p).map_or_else(|error| Answer::Failed { error }, Answer::Done);
    // A workbook's parts are validated in well under a millisecond each; threads pay off only for
    // many or large ones.
    let bytes: usize = parts.iter().map(|p| p.len()).sum();
    let answers = if bytes >= 1 << 20 { par_map(&parts, one, |_, e| Answer::Failed { error: format!("panic: {e}") }) } else { parts.iter().map(one).collect() };
    crate::util::answer(&Response { parts: answers })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SML: &str = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";

    #[test]
    fn a_prepared_set_is_the_one_validate_uses() {
        let header = br#"{"format":"pptx"}"#;
        let mut frame = Vec::new();
        frame.extend_from_slice(&(header.len() as u64).to_le_bytes());
        frame.extend_from_slice(header);
        prepare(&Frame::parse(&frame).expect("a frame")).expect("an answer");
        // Whether or not the pool has finished it, validating waits for the one compile.
        let a = compile(Format::Pptx).expect("compiles") as *const Schema;
        let b = compile(Format::Pptx).expect("compiles") as *const Schema;
        assert_eq!(a, b);
    }

    fn run(format: Format, part: &str) -> Outcome {
        check(compile(format).expect("compiles"), part.as_bytes()).expect("validates")
    }

    fn problems(o: Outcome) -> Vec<Problem> {
        match o {
            Outcome::Checked { problems } => problems,
            o => panic!("not checked: {o:?}"),
        }
    }

    #[test]
    fn a_minimal_sheet_is_valid() {
        let sheet = format!("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<worksheet xmlns=\"{SML}\"><dimension ref=\"A1:B2\"/><cols><col min=\"1\" max=\"1\" width=\"9\"/></cols><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>A1*2</f><v>2</v></c></row></sheetData></worksheet>");
        assert_eq!(problems(run(Format::Xlsx, &sheet)), vec![]);
    }

    #[test]
    fn cols_after_sheet_data_are_out_of_order_and_named() {
        let sheet = format!("<worksheet xmlns=\"{SML}\">\n  <sheetData/>\n  <cols><col min=\"1\" max=\"1\" width=\"9\"/></cols>\n</worksheet>");
        let p = problems(run(Format::Xlsx, &sheet));
        assert_eq!(p.len(), 1, "{p:?}");
        assert!(p[0].message.contains("cols': This element is not expected"), "{}", p[0].message);
        assert_eq!((p[0].line, p[0].column), (3, 3));
    }

    #[test]
    fn fonts_children_out_of_order_fail_as_excel_repairs_them() {
        // Go lfm's real repair trigger: <b/> after <sz/> inside a font.
        let styles = format!("<styleSheet xmlns=\"{SML}\"><fonts count=\"1\"><font><sz val=\"11\"/><b/><name val=\"Calibri\"/></font></fonts></styleSheet>");
        let p = problems(run(Format::Xlsx, &styles));
        assert_eq!(p.len(), 1, "{p:?}");
        assert!(p[0].message.contains(&format!("'{{{SML}}}b': This element is not expected")), "{}", p[0].message);
        assert_eq!((p[0].line, p[0].column), (1, 1 + styles.find("<b/>").unwrap() as u32));
        // In Excel's order it is valid.
        assert_eq!(problems(run(Format::Xlsx, &styles.replace("<sz val=\"11\"/><b/>", "<b/><sz val=\"11\"/>"))), vec![]);
    }

    #[test]
    fn markup_compatibility_is_applied_first() {
        let mc = "http://schemas.openxmlformats.org/markup-compatibility/2006";
        let x14ac = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac";
        let sheet = format!("<worksheet xmlns=\"{SML}\" xmlns:mc=\"{mc}\" xmlns:x14ac=\"{x14ac}\" mc:Ignorable=\"x14ac\"><sheetFormatPr defaultRowHeight=\"15\" x14ac:dyDescent=\"0.25\"/><sheetData><row r=\"1\" x14ac:dyDescent=\"0.25\"/></sheetData><mc:AlternateContent><mc:Choice Requires=\"x14ac\"><x14ac:unknown/></mc:Choice><mc:Fallback><pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></mc:Fallback></mc:AlternateContent></worksheet>");
        assert_eq!(problems(run(Format::Xlsx, &sheet)), vec![]);
        // Not ignorable: the same attribute is a problem.
        let strict = sheet.replace(" mc:Ignorable=\"x14ac\"", "");
        assert!(!problems(run(Format::Xlsx, &strict)).is_empty());
    }

    #[test]
    fn package_parts_word_and_slides_have_their_sets() {
        let ct = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"xml\" ContentType=\"application/xml\"/></Types>";
        for f in [Format::Xlsx, Format::Docx, Format::Pptx] {
            assert_eq!(problems(run(f, ct)), vec![]);
        }
        let doc = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Hi</w:t></w:r></w:p><w:sectPr/></w:body></w:document>";
        assert_eq!(problems(run(Format::Docx, doc)), vec![]);
        let bad = doc.replace("<w:sectPr/></w:body>", "</w:body><w:sectPr/>");
        assert!(!problems(run(Format::Docx, &bad)).is_empty());
    }

    #[test]
    fn foreign_roots_are_unchecked_and_broken_xml_is_reported() {
        assert_eq!(run(Format::Xlsx, "<xml xmlns=\"urn:x\"/>"), Outcome::Unchecked { unchecked: "urn:x".into() });
        let p = problems(run(Format::Xlsx, "<worksheet>\n<a></b>"));
        assert!(p.first().is_some_and(|p| p.line == 2), "{p:?}");
    }

    #[test]
    fn one_compiled_set_serves_many_threads() {
        let sheet = format!("<worksheet xmlns=\"{SML}\"><sheetData/><cols><col min=\"1\" max=\"1\"/></cols></worksheet>");
        let parts: Vec<&[u8]> = (0..64).map(|_| sheet.as_bytes()).collect();
        let schema = compile(Format::Xlsx).expect("compiles");
        let all = par_map(&parts, |p| check(schema, p).expect("validates"), |_, e| panic!("{e}"));
        assert!(all.iter().all(|o| matches!(o, Outcome::Checked { problems } if problems.len() == 1)));
    }

    #[test]
    fn positions_count_characters() {
        assert_eq!(position("ab\n  äö<x>".as_bytes(), 14), (2, 5));
        assert_eq!(position(b"<a><b>", 6), (1, 4));
    }
}

#[cfg(test)]
mod speed {
    use super::*;

    /// LFM_XLSX_PARTS=<folder of folders, one per workbook, of its XML parts>
    /// cargo test --release xsd::speed -- --ignored --nocapture
    #[test]
    #[ignore]
    fn per_workbook() {
        let t = std::time::Instant::now();
        let schema = compile(Format::Xlsx).expect("compiles");
        eprintln!("xlsx schemas compiled in {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        for f in [Format::Docx, Format::Pptx] {
            let t = std::time::Instant::now();
            compile(f).expect("compiles");
            eprintln!("{f:?} schemas compiled in {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
        }
        let dir = std::env::var("LFM_XLSX_PARTS").expect("LFM_XLSX_PARTS names a folder");
        let mut books: Vec<_> = std::fs::read_dir(dir).unwrap().filter_map(|e| Some(e.ok()?.path())).filter(|p| p.is_dir()).collect();
        books.sort();
        let (mut total, mut worst, mut bytes) = (0.0f64, 0.0f64, 0usize);
        for b in &books {
            let parts: Vec<Vec<u8>> = std::fs::read_dir(b).unwrap().map(|e| std::fs::read(e.unwrap().path()).unwrap()).collect();
            bytes += parts.iter().map(Vec::len).sum::<usize>();
            let t = std::time::Instant::now();
            let found: usize = parts.iter().map(|p| match check(schema, p).expect("validates") {
                Outcome::Checked { problems } => problems.len(),
                Outcome::Unchecked { .. } => 0,
            }).sum();
            let ms = t.elapsed().as_secs_f64() * 1e3;
            total += ms;
            worst = worst.max(ms);
            eprintln!("{ms:7.2} ms  {} parts, {found} problems  {}", parts.len(), b.file_name().unwrap().to_string_lossy());
        }
        eprintln!("{} workbooks ({} KB of XML), mean {:.2} ms, worst {worst:.2} ms", books.len(), bytes / 1024, total / books.len().max(1) as f64);
    }
}

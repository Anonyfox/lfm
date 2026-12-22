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
    fn lfm_xsd_init();
    fn lfm_xsd_valid(schema: *mut c_void, bytes: *const u8, len: usize) -> c_int;
    fn lfm_xsd_compile(driver: *const u8, driver_len: usize, files: *const File, n: usize, lazy: c_int, report: Report, ctx: *mut c_void) -> *mut c_void;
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
/// Every compile asks for them first, so libxml2 is set up here.
fn table() -> &'static [File] {
    struct Table(Vec<File>);
    // SAFETY: every pointer is into static data.
    unsafe impl Send for Table {}
    unsafe impl Sync for Table {}
    static T: OnceLock<Table> = OnceLock::new();
    let leak = |s: &str| std::ffi::CString::new(s).expect("schema names have no NUL").into_raw() as *const c_char;
    &T.get_or_init(|| {
        // SAFETY: once, and before any other call of libxml2, which needs a compiled set.
        unsafe { lfm_xsd_init() };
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
            // Each content model is built when a part first needs it (vendor/libxml2/SOURCES.md).
            let s = unsafe { lfm_xsd_compile(d.as_ptr(), d.len(), t.as_ptr(), t.len(), 1, collect, &mut c as *mut _ as *mut c_void) };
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

/// Whether the part is valid as it stands; false says nothing: [`explain`] does.
fn valid(schema: &Schema, bytes: &[u8]) -> bool {
    // SAFETY: a compiled set, and `bytes` outlives the call.
    unsafe { lfm_xsd_valid(schema.0, bytes.as_ptr(), bytes.len()) == 1 }
}

fn check(schema: &Schema, bytes: &[u8]) -> Result<Outcome, String> {
    if valid(schema, bytes) { Ok(Outcome::Checked { problems: Vec::new() }) } else { explain(schema, bytes) }
}

/// The part read as a tree: every problem with its place.
fn explain(schema: &Schema, bytes: &[u8]) -> Result<Outcome, String> {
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

    unsafe extern "C" {
        fn lfm_xsd_free_schema(schema: *mut c_void);
    }

    /// A set compiled apart from the one lfm keeps: every content model now (`lazy` false, as
    /// libxml2 compiles), or each when a part first needs it.
    struct Owned(Schema);
    impl Drop for Owned {
        fn drop(&mut self) {
            // SAFETY: compiled by `compiled`, freed once, after every validation that used it.
            unsafe { lfm_xsd_free_schema((self.0).0) }
        }
    }
    // SAFETY: as Schema: libxml2 validates with one compiled set from many threads.
    unsafe impl Sync for Owned {}

    fn compiled(format: Format, lazy: bool) -> Owned {
        let (d, t) = (driver(format), table());
        let mut c = Collected::default();
        // SAFETY: as in `compile`.
        let s = unsafe { lfm_xsd_compile(d.as_ptr(), d.len(), t.as_ptr(), t.len(), lazy as c_int, collect, &mut c as *mut _ as *mut c_void) };
        assert!(!s.is_null(), "the {format:?} set does not compile (lazy {lazy}): {:?}", c.raw);
        assert!(c.raw.is_empty(), "the {format:?} set compiles with errors (lazy {lazy}): {:?}", c.raw);
        Owned(Schema(s))
    }

    /// Parts of every format, valid and not: wrong order, missing and unknown children, bad values,
    /// substitution groups (Dublin Core in the core properties), markup compatibility.
    fn corpus() -> Vec<(Format, String)> {
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
        let dml = "http://schemas.openxmlformats.org/drawingml/2006/main";
        let chart = "http://schemas.openxmlformats.org/drawingml/2006/chart";
        let w = "http://schemas.openxmlformats.org/wordprocessingml/2006/main";
        let p = "http://schemas.openxmlformats.org/presentationml/2006/main";
        let mc = "http://schemas.openxmlformats.org/markup-compatibility/2006";
        let x14ac = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac";
        let core = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:title>T</dc:title><dc:creator>A</dc:creator><dcterms:created xsi:type=\"dcterms:W3CDTF\">2026-01-01T00:00:00Z</dcterms:created></cp:coreProperties>".to_string();
        let sheet = format!("<worksheet xmlns=\"{SML}\" xmlns:r=\"{rel}\"><dimension ref=\"A1:B2\"/><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><cols><col min=\"1\" max=\"1\" width=\"9\"/></cols><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"str\"><f>A1&amp;\"x\"</f><v></v></c></row></sheetData><conditionalFormatting sqref=\"A1\"><cfRule type=\"expression\" dxfId=\"0\" priority=\"1\"><formula>A1&gt;1</formula></cfRule></conditionalFormatting><dataValidations count=\"1\"><dataValidation type=\"list\" sqref=\"A2\"><formula1>\"a,b\"</formula1></dataValidation></dataValidations><pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></worksheet>");
        let styles = format!("<styleSheet xmlns=\"{SML}\"><numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"0.00\"/></numFmts><fonts count=\"1\"><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"1\"><fill><patternFill patternType=\"none\"/></fill></fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellXfs count=\"1\"><xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellXfs></styleSheet>");
        let workbook = format!("<workbook xmlns=\"{SML}\" xmlns:r=\"{rel}\"><sheets><sheet name=\"Log\" sheetId=\"1\" r:id=\"rId1\"/></sheets><definedNames><definedName name=\"fee\">Log!$A$1</definedName></definedNames></workbook>");
        let chart_space = format!("<c:chartSpace xmlns:c=\"{chart}\" xmlns:a=\"{dml}\"><c:chart><c:autoTitleDeleted val=\"1\"/><c:plotArea><c:layout/><c:barChart><c:barDir val=\"col\"/><c:grouping val=\"clustered\"/><c:axId val=\"1\"/><c:axId val=\"2\"/></c:barChart></c:plotArea></c:chart></c:chartSpace>");
        let mc_sheet = format!("<worksheet xmlns=\"{SML}\" xmlns:mc=\"{mc}\" xmlns:x14ac=\"{x14ac}\" mc:Ignorable=\"x14ac\"><sheetFormatPr defaultRowHeight=\"15\" x14ac:dyDescent=\"0.25\"/><sheetData/></worksheet>");
        let doc = format!("<w:document xmlns:w=\"{w}\"><w:body><w:p><w:pPr><w:pStyle w:val=\"Title\"/></w:pPr><w:r><w:rPr><w:b/></w:rPr><w:t xml:space=\"preserve\">Hi </w:t></w:r></w:p><w:tbl><w:tblPr/><w:tblGrid><w:gridCol w:w=\"100\"/></w:tblGrid><w:tr><w:tc><w:p/></w:tc></w:tr></w:tbl><w:sectPr/></w:body></w:document>");
        let wstyles = format!("<w:styles xmlns:w=\"{w}\"><w:style w:type=\"paragraph\" w:styleId=\"Title\"><w:name w:val=\"Title\"/><w:basedOn w:val=\"Normal\"/><w:rPr><w:sz w:val=\"48\"/></w:rPr></w:style></w:styles>");
        let pres = format!("<p:presentation xmlns:p=\"{p}\" xmlns:r=\"{rel}\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId2\"/></p:sldIdLst><p:sldSz cx=\"9144000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>");
        let slide = format!("<p:sld xmlns:p=\"{p}\" xmlns:a=\"{dml}\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"T\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:p><a:r><a:t>Hi</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>");
        let mut out = Vec::new();
        for (f, part) in [
            (Format::Xlsx, sheet.clone()), (Format::Xlsx, styles.clone()), (Format::Xlsx, workbook.clone()), (Format::Xlsx, chart_space.clone()),
            (Format::Xlsx, mc_sheet.clone()), (Format::Xlsx, core.clone()), (Format::Docx, doc.clone()), (Format::Docx, wstyles.clone()),
            (Format::Docx, core.clone()), (Format::Pptx, pres.clone()), (Format::Pptx, slide.clone()), (Format::Pptx, core.clone()),
        ] {
            out.push((f, part));
        }
        let broken = [
            (Format::Xlsx, sheet.replace("<cols>", "<sheetData/><cols>").replace("</cols><sheetData>", "</cols><x>")),
            (Format::Xlsx, sheet.replace("<pageMargins", "<cols/><pageMargins")),
            (Format::Xlsx, sheet.replace("t=\"s\"", "t=\"q\"").replace("width=\"9\"", "width=\"wide\"")),
            (Format::Xlsx, styles.replace("<b/><sz val=\"11\"/>", "<sz val=\"11\"/><b/>")),
            (Format::Xlsx, styles.replace("<left/>", "")),
            (Format::Xlsx, workbook.replace("<sheets>", "<definedNames/><sheets>")),
            (Format::Xlsx, chart_space.replace("<c:layout/>", "").replace("<c:barDir val=\"col\"/>", "")),
            (Format::Xlsx, mc_sheet.replace(" mc:Ignorable=\"x14ac\"", "")),
            (Format::Xlsx, core.replace("<dc:title>T</dc:title>", "<dc:title>T</dc:title><dc:title>U</dc:title><dc:nope/>")),
            (Format::Docx, doc.replace("<w:sectPr/></w:body>", "</w:body><w:sectPr/>")),
            (Format::Docx, doc.replace("<w:tblGrid>", "<w:tr/><w:tblGrid>")),
            (Format::Docx, wstyles.replace("<w:name w:val=\"Title\"/><w:basedOn", "<w:basedOn").replace("</w:style>", "<w:name w:val=\"Title\"/></w:style>")),
            (Format::Pptx, pres.replace("<p:sldSz cx=\"9144000\" cy=\"6858000\"/>", "")),
            (Format::Pptx, slide.replace("<p:grpSpPr/>", "").replace("<a:bodyPr/>", "")),
            (Format::Pptx, slide.replace("<p:cNvSpPr/><p:nvPr/>", "<p:nvPr/><p:cNvSpPr/>")),
        ];
        out.extend(broken);
        out
    }

    /// Lazy content models change nothing but when they are built: every set builds every model
    /// (an eager compile fails on one that does not, or is not deterministic), and a lazy set
    /// judges every part as the eager one does, from many threads at once.
    #[test]
    fn lazy_content_models_judge_as_the_whole_compile_does() {
        let corpus = corpus();
        for format in [Format::Xlsx, Format::Docx, Format::Pptx] {
            let eager = compiled(format, false);
            let lazy = compiled(format, true);
            let parts: Vec<&String> = corpus.iter().filter(|(f, _)| *f == format).map(|(_, p)| p).collect();
            let expected: Vec<String> = parts.iter().map(|p| format!("{:?}", explain(&eager.0, p.as_bytes()))).collect();
            assert!(expected.iter().any(|e| e.contains("problems: []")) && expected.iter().any(|e| !e.contains("problems: []")), "{format:?}: {expected:?}");
            std::thread::scope(|scope| {
                for t in 0..8 {
                    let (lazy, parts, expected) = (&lazy, &parts, &expected);
                    scope.spawn(move || {
                        // Each thread its own order, so first uses race.
                        for k in 0..parts.len() {
                            let i = (k * (t + 1) + t) % parts.len();
                            assert_eq!(format!("{:?}", check(&lazy.0, parts[i].as_bytes())), expected[i], "{format:?} part {i}");
                            assert_eq!(format!("{:?}", explain(&lazy.0, parts[i].as_bytes())), expected[i], "{format:?} part {i}, its tree");
                        }
                    });
                }
            });
        }
    }

    /// A part judged while it is parsed is judged as its tree is; one with markup compatibility
    /// is left to the tree.
    #[test]
    fn a_part_is_valid_without_its_tree_exactly_when_it_is_with_it() {
        let entities = format!("<sst xmlns=\"{SML}\"><si><t xml:space=\"preserve\"> a &amp; b &lt;c&gt; &#228;<![CDATA[<d>]]></t></si></sst>");
        let formula = format!("<workbook xmlns=\"{SML}\"><sheets><sheet name=\"A &amp; B\" sheetId=\"1\" r:id=\"rId1\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"/></sheets></workbook>");
        let long = format!("<workbook xmlns=\"{SML}\"><sheets><sheet name=\"{}\" sheetId=\"x\"/></sheets></workbook>", "&amp;".repeat(31));
        let extra = [entities, formula, long, format!("<worksheet xmlns=\"{SML}\">text<sheetData/></worksheet>"), "<xml xmlns=\"urn:x\"/>".into(), "<worksheet>\n<a></b>".into(), String::new()];
        let parts = corpus().into_iter().chain(extra.into_iter().map(|p| (Format::Xlsx, p)));
        let (mut yes, mut no) = (0, 0);
        for (format, part) in parts {
            let schema = compile(format).expect("compiles");
            let by_tree = explain(schema, part.as_bytes()).is_ok_and(|o| o == Outcome::Checked { problems: Vec::new() });
            let expected = by_tree && !part.contains("markup-compatibility");
            assert_eq!(valid(schema, part.as_bytes()), expected, "{format:?}: {part}");
            if expected { yes += 1 } else { no += 1 }
        }
        assert!(yes > 10 && no > 10, "{yes} valid, {no} not");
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



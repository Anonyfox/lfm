//! IngramSpark's paperback interior (design 6.6): black and white, PDF/X-1a:2001, the only kind
//! of interior besides PDF/X-3:2002 IngramSpark takes. The paginator replays each paperback page a
//! second time in gray (`pdf.rs`, `Ink::Gray`): every colour DeviceGray from its luminance, so black
//! is 100 % K, and no transparency, which X-1a forbids: opacity and blend modes are flattened over
//! white. Krilla writes those pages untagged and without XMP; [`make`] rewrites the file with lopdf
//! as X-1a asks: PDF 1.3 with a classic cross-reference table, the Info keys of the standard, the
//! registered SWOP output condition (CGATS TR 001) without a profile, since IngramSpark forbids ICC
//! profiles, and a trim box on every page equal to its media box (an interior has no bleed).
//!
//! No open validator for PDF/X exists, so [`check`] is lfm's own: it reads the written file back
//! with lopdf and holds it to every rule above, content streams included, and renders every page
//! with hayro, which must read it and show no colour.
use crate::pdf::PT_PER_PX;
use crate::util::par_map;
use lopdf::{Dictionary, Document, Object, ObjectId, StringFormat};
use std::sync::Arc;

/// What Krilla writes the gray pages with: untagged (tagged PDF is PDF 1.4), no XMP metadata
/// (PDF 1.4), device colour spaces (no ICC profile), compressed content.
pub(crate) fn settings() -> krilla::SerializeSettings {
    krilla::SerializeSettings { enable_tagging: false, xmp_metadata: false, no_device_cs: false, cmyk_profile: None, ..Default::default() }
}

/// The document's Info entries: title, author ("" for none), and the book's source date (ISO 8601,
/// UTC), which dates the file, so the same book writes the same bytes.
pub(crate) struct Info<'a> { pub(crate) title: &'a str, pub(crate) author: &'a str, pub(crate) date: &'a str }

const VERSION: &str = "PDF/X-1:2001";
const CONFORMANCE: &str = "PDF/X-1a:2001";
/// The registered output condition IngramSpark names for its presses: SWOP on coated stock,
/// identified in the ICC's registry and never embedded as a profile.
const CONDITION: &str = "CGATS TR 001";
const REGISTRY: &str = "http://www.color.org";

/// An ISO 8601 date in UTC ("2026-12-12T10:30:00Z") as a PDF date.
fn pdf_date(iso: &str) -> Option<String> {
    let digits: String = iso.chars().filter(char::is_ascii_digit).take(14).collect();
    (digits.len() == 14).then(|| format!("D:{digits}+00'00'"))
}

/// A text string: ASCII as it is, anything else UTF-16BE with its byte order mark.
fn text(s: &str) -> Object {
    if s.is_ascii() {
        Object::String(s.as_bytes().to_vec(), StringFormat::Literal)
    } else {
        let mut b = vec![0xfe, 0xff];
        for u in s.encode_utf16() { b.extend_from_slice(&u.to_be_bytes()); }
        Object::String(b, StringFormat::Hexadecimal)
    }
}

fn ascii(s: &str) -> Object { Object::String(s.as_bytes().to_vec(), StringFormat::Literal) }

/// A page's media box, inherited from the page tree when the page has none.
fn media_box(doc: &Document, page: ObjectId) -> Option<Vec<Object>> {
    let mut id = page;
    for _ in 0..64 {
        let d = doc.get_dictionary(id).ok()?;
        if let Ok(b) = d.get(b"MediaBox").and_then(|b| doc.dereference(b)).and_then(|(_, b)| b.as_array()) { return Some(b.clone()); }
        id = d.get(b"Parent").and_then(Object::as_reference).ok()?;
    }
    None
}

/// Krilla's gray pages rewritten as PDF/X-1a:2001 (see the module's comment).
pub(crate) fn make(pdf: &[u8], info: &Info) -> Result<Vec<u8>, String> {
    let mut doc = Document::load_mem(pdf).map_err(|e| format!("lopdf could not read Krilla's pages: {e}"))?;
    let date = pdf_date(info.date).ok_or_else(|| format!("the book's date {:?} is no date", info.date))?;
    let root = doc.trailer.get(b"Root").and_then(Object::as_reference).map_err(|_| "the pages have no catalog".to_string())?;
    let pages = doc.get_dictionary(root).and_then(|c| c.get(b"Pages")).and_then(Object::as_reference).map_err(|_| "the catalog has no pages".to_string())?;
    // The catalog holds the pages and the output intent, and nothing PDF 1.3 or X-1a forbids
    // (metadata, structure, outline, forms, names, actions).
    let intent = doc.add_object(Dictionary::from_iter([
        ("Type", Object::Name(b"OutputIntent".to_vec())),
        ("S", Object::Name(b"GTS_PDFX".to_vec())),
        ("OutputConditionIdentifier", ascii(CONDITION)),
        ("RegistryName", ascii(REGISTRY)),
        ("OutputCondition", ascii("SWOP (Publication) Grade 1 Paper")),
        ("Info", ascii("U.S. Web Coated (SWOP) v2")),
    ]));
    doc.objects.insert(root, Object::Dictionary(Dictionary::from_iter([
        ("Type", Object::Name(b"Catalog".to_vec())),
        ("Pages", Object::Reference(pages)),
        ("OutputIntents", Object::Array(vec![Object::Reference(intent)])),
    ])));
    // Every page: its own media box, a trim box equal to it, and only what a page of PDF 1.3
    // needs; no annotations, no bleed beyond the trim.
    for (_, id) in doc.get_pages() {
        let media = media_box(&doc, id).ok_or("a page has no media box")?;
        let page = doc.get_object_mut(id).and_then(Object::as_dict_mut).map_err(|_| "a page is no dictionary".to_string())?;
        let keep: Vec<Vec<u8>> = page.iter().map(|(k, _)| k.clone()).filter(|k| matches!(k.as_slice(), b"Type" | b"Parent" | b"Resources" | b"Contents" | b"Rotate")).collect();
        let mut clean = Dictionary::new();
        for k in keep { if let Ok(v) = page.get(&k) { clean.set(k.clone(), v.clone()); } }
        clean.set("MediaBox", Object::Array(media.clone()));
        clean.set("TrimBox", Object::Array(media));
        *page = clean;
    }
    let mut d = Dictionary::new();
    d.set("Title", text(info.title));
    if !info.author.is_empty() { d.set("Author", text(info.author)); }
    d.set("Creator", ascii("lfm"));
    d.set("Producer", ascii("lfm (Krilla and lopdf)"));
    d.set("CreationDate", ascii(&date));
    d.set("ModDate", ascii(&date));
    d.set("GTS_PDFXVersion", ascii(VERSION));
    d.set("GTS_PDFXConformance", ascii(CONFORMANCE));
    d.set("Trapped", Object::Name(b"False".to_vec()));
    let info_id = doc.add_object(d);
    doc.trailer.set("Info", Object::Reference(info_id));
    doc.trailer.remove(b"Encrypt");
    // X-1a asks for the file identifier; Krilla writes one from the content. Should it not, the
    // content's digest stands in, so the same book still writes the same bytes.
    if doc.trailer.get(b"ID").and_then(Object::as_array).map_or(true, |a| a.len() != 2) {
        let digest = pdf.iter().fold(0xcbf2_9ce4_8422_2325u64, |h, &b| (h ^ b as u64).wrapping_mul(0x0100_0000_01b3));
        let id = Object::String(digest.to_be_bytes().repeat(2), StringFormat::Hexadecimal);
        doc.trailer.set("ID", Object::Array(vec![id.clone(), id]));
    }
    doc.prune_objects();
    doc.renumber_objects();
    doc.version = "1.3".into();
    doc.reference_table.cross_reference_type = lopdf::xref::XrefType::CrossReferenceTable;
    let mut out = Vec::with_capacity(pdf.len() + 1024);
    doc.save_to(&mut out).map_err(|e| format!("lopdf could not write it: {e}"))?;
    Ok(out)
}

/// What the gray pages flattened, as warnings in plain words; nothing when they flattened nothing.
pub(crate) fn notes(f: &crate::pdf::Flattened) -> Vec<String> {
    let mut parts = Vec::new();
    let mut part = |n: usize, one: &str, many: &str| if n > 0 { parts.push(format!("{n} {}", if n == 1 { one } else { many })) };
    part(f.translucent, "semi-transparent colour", "semi-transparent colours");
    part(f.blended, "blend mode (painted as normal)", "blend modes (painted as normal)");
    part(f.images, "image with transparent pixels", "images with transparent pixels");
    part(f.shadows, "shadow", "shadows");
    let mut out = Vec::new();
    if !parts.is_empty() {
        out.push(format!("the IngramSpark interior allows no transparency, so lfm flattened it onto white paper in gray: {}. Where these lie over other content, the gray pages show white instead of what is beneath", parts.join(", ")));
    }
    if f.gray_text > 0 {
        out.push(format!("{} {} of text at 24 pt or smaller print in a gray, not 100 % black: IngramSpark asks for black text, and a printer screens gray text into dots", f.gray_text, if f.gray_text == 1 { "run" } else { "runs" }));
    }
    out
}

/// Every way the file breaks PDF/X-1a:2001 or IngramSpark's rules, in words: none for a file
/// IngramSpark takes as lfm reads the rules. `pages`: how many pages it must have.
pub(crate) fn check(pdf: &[u8], pages: usize) -> Vec<String> {
    let mut v: Vec<String> = Vec::new();
    let mut say = |s: String| if !v.contains(&s) { v.push(s) };
    if !pdf.starts_with(b"%PDF-1.3") { say("the header does not say PDF 1.3".into()); }
    // A classic cross-reference table: startxref points at the keyword `xref`, not at a stream.
    let classic = pdf.windows(9).rposition(|w| w == b"startxref").and_then(|at| {
        let tail = std::str::from_utf8(&pdf[at + 9..]).ok()?;
        let off: usize = tail.split_whitespace().next()?.parse().ok()?;
        Some(pdf.get(off..)?.starts_with(b"xref"))
    });
    if classic != Some(true) { say("the cross-reference is no classic table".into()); }
    let doc = match Document::load_mem(pdf) {
        Ok(d) => d,
        Err(e) => { say(format!("lopdf cannot read it: {e}")); return v; }
    };
    let get = |o: &Object| doc.dereference(o).map(|(_, o)| o.clone()).ok();
    let string = |d: &Dictionary, k: &[u8]| d.get(k).ok().and_then(get).and_then(|o| o.as_str().ok().map(|s| s.to_vec()));
    let name = |d: &Dictionary, k: &[u8]| d.get(k).ok().and_then(get).and_then(|o| o.as_name().ok().map(|s| s.to_vec()));

    // The trailer and the Info dictionary.
    if doc.trailer.has(b"Encrypt") { say("it is encrypted".into()); }
    if doc.trailer.get(b"ID").and_then(Object::as_array).map_or(true, |a| a.len() != 2) { say("the trailer has no file identifier (ID)".into()); }
    match doc.trailer.get(b"Info").ok().and_then(get).and_then(|o| o.as_dict().ok().cloned()) {
        None => say("there is no Info dictionary".into()),
        Some(info) => {
            if string(&info, b"Title").is_none_or(|t| t.is_empty()) { say("the Info dictionary has no Title".into()); }
            for k in ["CreationDate", "ModDate"] {
                if !string(&info, k.as_bytes()).is_some_and(|d| d.starts_with(b"D:") && d.len() >= 16) { say(format!("the Info dictionary has no {k}")); }
            }
            if string(&info, b"GTS_PDFXVersion").as_deref() != Some(VERSION.as_bytes()) { say(format!("GTS_PDFXVersion is not {VERSION}")); }
            if string(&info, b"GTS_PDFXConformance").as_deref() != Some(CONFORMANCE.as_bytes()) { say(format!("GTS_PDFXConformance is not {CONFORMANCE}")); }
            if !matches!(name(&info, b"Trapped").as_deref(), Some(b"True" | b"False")) { say("Trapped is not True or False".into()); }
        }
    }

    // The catalog: the output intent, and nothing X-1a forbids.
    match doc.catalog() {
        Err(_) => say("there is no catalog".into()),
        Ok(cat) => {
            for k in ["Outlines", "AcroForm", "Names", "OpenAction", "AA", "Metadata", "StructTreeRoot", "MarkInfo", "Version"] {
                if cat.has(k.as_bytes()) { say(format!("the catalog has {k}")); }
            }
            let intents: Vec<Dictionary> = cat.get(b"OutputIntents").ok().and_then(get).and_then(|o| o.as_array().ok().cloned()).unwrap_or_default()
                .iter().filter_map(|i| get(i).and_then(|o| o.as_dict().ok().cloned())).collect();
            let pdfx: Vec<&Dictionary> = intents.iter().filter(|i| name(i, b"S").as_deref() == Some(b"GTS_PDFX".as_slice())).collect();
            match pdfx.as_slice() {
                [one] => {
                    if string(one, b"OutputConditionIdentifier").as_deref() != Some(CONDITION.as_bytes()) { say(format!("the output intent is not {CONDITION}")); }
                    if string(one, b"RegistryName").is_none() { say("the output intent names no registry".into()); }
                    if one.has(b"DestOutputProfile") { say("the output intent embeds an ICC profile, which IngramSpark forbids".into()); }
                }
                [] => say("there is no PDF/X output intent".into()),
                _ => say("there is more than one PDF/X output intent".into()),
            }
        }
    }

    // Pages: their boxes, and no annotations.
    let ids = doc.get_pages();
    if ids.len() != pages { say(format!("it has {} pages, not {pages}", ids.len())); }
    let num = |o: &Object| o.as_float().ok().or_else(|| o.as_i64().ok().map(|i| i as f32));
    let rect = |d: &Dictionary, k: &[u8]| d.get(k).ok().and_then(get).and_then(|o| o.as_array().ok().map(|a| a.iter().filter_map(num).collect::<Vec<f32>>())).filter(|r| r.len() == 4);
    let mut contents: Vec<ObjectId> = Vec::new();
    for (n, &id) in &ids {
        let Ok(page) = doc.get_dictionary(id) else { say(format!("page {n} is no dictionary")); continue };
        let media = media_box(&doc, id).map(|b| b.iter().filter_map(num).collect::<Vec<f32>>()).filter(|r| r.len() == 4);
        match (media, rect(page, b"TrimBox")) {
            (None, _) => say(format!("page {n} has no media box")),
            (_, None) => say(format!("page {n} has no trim box")),
            (Some(m), Some(t)) if m != t => say(format!("page {n}'s trim box is not its media box")),
            _ => {}
        }
        if page.has(b"BleedBox") || page.has(b"ArtBox") { say(format!("page {n} has a bleed or art box")); }
        if page.has(b"Annots") { say(format!("page {n} has annotations")); }
        match page.get(b"Contents") {
            Ok(Object::Reference(r)) => contents.push(*r),
            Ok(Object::Array(a)) => contents.extend(a.iter().filter_map(|o| o.as_reference().ok())),
            _ => {}
        }
    }

    // Every object: colour spaces, transparency, fonts, images and what X-1a forbids anywhere.
    const COLOUR: [&[u8]; 8] = [b"DeviceRGB", b"DeviceCMYK", b"ICCBased", b"CalRGB", b"CalGray", b"Lab", b"DeviceN", b"Separation"];
    fn names(o: &Object, out: &mut Vec<Vec<u8>>) {
        match o {
            Object::Name(n) => out.push(n.clone()),
            Object::Array(a) => a.iter().for_each(|x| names(x, out)),
            Object::Dictionary(d) => d.iter().for_each(|(_, x)| names(x, out)),
            Object::Stream(s) => s.dict.iter().for_each(|(_, x)| names(x, out)),
            _ => {}
        }
    }
    // Dictionaries nested in each object, the object's own first.
    fn dicts<'o>(o: &'o Object, out: &mut Vec<&'o Dictionary>) {
        match o {
            Object::Dictionary(d) => { out.push(d); d.iter().for_each(|(_, x)| dicts(x, out)); }
            Object::Stream(s) => { out.push(&s.dict); s.dict.iter().for_each(|(_, x)| dicts(x, out)); }
            Object::Array(a) => a.iter().for_each(|x| dicts(x, out)),
            _ => {}
        }
    }
    for (&id, obj) in &doc.objects {
        let mut ns = Vec::new();
        names(obj, &mut ns);
        for c in COLOUR { if ns.iter().any(|n| n == c) { say(format!("it uses the colour space {}", String::from_utf8_lossy(c))); } }
        let mut ds = Vec::new();
        dicts(obj, &mut ds);
        for d in ds {
            let is = |k: &[u8], v: &[u8]| name(d, k).as_deref() == Some(v);
            if d.get(b"SMask").is_ok_and(|s| s.as_name().ok() != Some(b"None".as_slice())) { say("it uses a soft mask (transparency)".into()); }
            for k in [b"CA".as_slice(), b"ca"] {
                if d.get(k).ok().and_then(num).is_some_and(|a| a < 1.0) { say("it uses an opacity below 1 (transparency)".into()); }
            }
            if d.get(b"BM").is_ok_and(|b| !matches!(b.as_name().ok(), Some(b"Normal" | b"Compatible"))) { say("it uses a blend mode (transparency)".into()); }
            if is(b"S", b"Transparency") { say("it has a transparency group".into()); }
            if is(b"Type", b"Annot") { say("it has an annotation".into()); }
            if is(b"S", b"JavaScript") || d.has(b"JS") { say("it has JavaScript".into()); }
            if is(b"Type", b"EmbeddedFile") || d.has(b"EF") { say("it has an embedded file".into()); }
            if is(b"Type", b"Metadata") { say("it has a metadata stream (PDF 1.4)".into()); }
            if is(b"Type", b"ObjStm") || is(b"Type", b"XRef") { say("it has an object or cross-reference stream (PDF 1.5)".into()); }
            if d.has(b"OPI") || d.has(b"Alternates") { say("an image has OPI or alternates".into()); }
            if is(b"Subtype", b"PS") || d.has(b"TR") || d.has(b"TR2") { say("it has PostScript or a transfer function".into()); }
            if is(b"Subtype", b"Image") {
                let mask = d.get(b"ImageMask").and_then(Object::as_bool).unwrap_or(false);
                if !mask && name(d, b"ColorSpace").as_deref() != Some(b"DeviceGray".as_slice()) { say("an image is not DeviceGray".into()); }
                if d.get(b"BitsPerComponent").ok().and_then(num).is_some_and(|b| b > 8.0) { say("an image has more than 8 bits a component".into()); }
                if d.get(b"Interpolate").and_then(Object::as_bool).unwrap_or(false) { say("an image asks to be interpolated".into()); }
            }
            if is(b"Type", b"FontDescriptor") {
                let file3 = d.get(b"FontFile3").ok().and_then(get).and_then(|o| o.as_stream().ok().and_then(|s| s.dict.get(b"Subtype").ok().and_then(|n| n.as_name().ok().map(|n| n.to_vec()))));
                if !(d.has(b"FontFile") || d.has(b"FontFile2") || d.has(b"FontFile3")) { say("a font is not embedded".into()); }
                if d.has(b"FontFile3") && !matches!(file3.as_deref(), Some(b"Type1C" | b"CIDFontType0C")) { say("a font is embedded as OpenType or an unknown subtype, which PDF 1.3 lacks".into()); }
            }
            if is(b"Type", b"Font") {
                match name(d, b"Subtype").as_deref() {
                    Some(b"Type1" | b"MMType1" | b"TrueType" | b"CIDFontType0" | b"CIDFontType2") if !d.has(b"FontDescriptor") => say("a font is not embedded".into()),
                    Some(b"Type3") => if let Ok(procs) = d.get(b"CharProcs").ok().and_then(get).ok_or(()).and_then(|o| o.as_dict().cloned().map_err(|_| ())) {
                        contents.extend(procs.iter().filter_map(|(_, p)| p.as_reference().ok()));
                    },
                    _ => {}
                }
            }
            if is(b"Subtype", b"Form") || d.get(b"PatternType").ok().and_then(num) == Some(1.0) { contents.push(id); }
        }
    }

    // Content streams: no RGB or CMYK colour operators, no colour space but gray, no inline images.
    contents.sort_unstable();
    contents.dedup();
    for id in contents {
        let Ok(stream) = doc.get_object(id).and_then(Object::as_stream) else { continue };
        let data = if stream.dict.has(b"Filter") { stream.decompressed_content() } else { Ok(stream.content.clone()) };
        let Some(ops) = data.ok().and_then(|d| lopdf::content::Content::decode(&d).ok()) else { say("a content stream does not read".into()); continue };
        for op in ops.operations {
            match op.operator.as_str() {
                "rg" | "RG" => say("text or paint is set in RGB".into()),
                "k" | "K" => say("text or paint is set in CMYK".into()),
                "cs" | "CS" => if let Some(Object::Name(n)) = op.operands.first()
                    && COLOUR.contains(&n.as_slice()) { say(format!("it uses the colour space {}", String::from_utf8_lossy(n))); },
                "BI" | "ID" | "EI" => say("it has an inline image".into()),
                _ => {}
            }
        }
    }
    if let Err(e) = rendered(pdf) { say(e); }
    v
}

/// Every page rendered by hayro, as a viewer would: it must read, and show only grays.
fn rendered(pdf: &[u8]) -> Result<(), String> {
    use hayro::hayro_syntax::Pdf;
    let data = Arc::new(pdf.to_vec());
    let open = || Pdf::new(hayro::hayro_syntax::PdfData::from(data.clone())).map_err(|e| format!("hayro cannot read it: {e:?}"));
    let n = open()?.pages().len();
    let cores = crate::util::cores();
    let size = n.div_ceil(cores * 2).max(1);
    let runs: Vec<std::ops::Range<usize>> = (0..n).step_by(size).map(|s| s..(s + size).min(n)).collect();
    // A third of the CSS pixel size: enough to show colour, cheap for a long book.
    let scale = 1.0 / PT_PER_PX / 3.0;
    let parts = par_map(&runs, |run| -> Result<(), String> {
        let doc = open()?;
        let cache = hayro::RenderCache::new();
        let settings = hayro::hayro_interpret::InterpreterSettings::default();
        let px = hayro::PixmapSettings { x_scale: scale, y_scale: scale, bg_color: hayro::vello_cpu::color::palette::css::WHITE };
        for (k, page) in doc.pages().iter().enumerate().skip(run.start).take(run.len()) {
            let got = hayro::render(page, &cache, &settings, &hayro::RenderSettings::default(), &px);
            if got.data_as_u8_slice().chunks_exact(4).any(|p| p[0].abs_diff(p[1]) > 2 || p[1].abs_diff(p[2]) > 2) {
                return Err(format!("page {} renders in colour", k + 1));
            }
        }
        Ok(())
    }, |_, m| Err(format!("hayro failed rendering it: {m}")));
    parts.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::book::{paginate, Book, Margins, Profile};

    const HEAD: &str = "<!doctype html><html lang=en><head><style>body{margin:0;font:11pt/1.4 serif} h1{font-size:20pt;margin:0 0 1em} p{margin:0;text-indent:1.5em;text-align:justify}</style></head><body>";

    fn interior(body: &str) -> crate::book::BookOut {
        let base = std::env::temp_dir();
        let html = format!("{HEAD}{body}</body></html>");
        paginate(&Book {
            html: &html, base: base.to_str().unwrap(), lang: "en", title: "A book", author: "Fox Ähre", size: [396.0, 612.0],
            margins: Margins { top: 54.0, bottom: 54.0, inner: 54.0, outer: 40.0 }, profile: Profile::Paperback, numbers: true,
            x1a: Some("2026-12-12T10:30:00Z"),
        })
    }

    fn prose(n: usize) -> String { (0..n).map(|k| ["the", "river", "carried", "stories", "past", "every", "village"][k % 7]).collect::<Vec<_>>().join(" ") }

    /// A small book's interior passes every check, reads back with its keys and pages, and is the
    /// same bytes twice.
    #[test]
    fn a_small_books_interior_is_pdf_x_1a_and_the_same_twice() {
        let body = format!("<section class=nonumber><h1>A book</h1></section><section class=chapter><h1>One</h1><p>{}</p></section>", prose(900));
        let out = interior(&body);
        assert_eq!(out.error, None);
        assert_eq!(out.x1a_problems, Vec::<String>::new());
        assert_eq!(out.x1a_notes, Vec::<String>::new(), "black text on white flattens nothing");
        let pdf = out.x1a.clone().expect("the interior");
        assert!(pdf.starts_with(b"%PDF-1.3"));
        let doc = Document::load_mem(&pdf).unwrap();
        assert_eq!(doc.get_pages().len(), out.pages);
        let info = doc.trailer.get(b"Info").and_then(Object::as_reference).and_then(|r| doc.get_dictionary(r)).unwrap();
        assert_eq!(info.get(b"CreationDate").unwrap().as_str().unwrap(), b"D:20261212103000+00'00'");
        assert_eq!(info.get(b"GTS_PDFXConformance").unwrap().as_str().unwrap(), b"PDF/X-1a:2001");
        // The author is UTF-16BE: it has a letter beyond ASCII.
        assert!(info.get(b"Author").unwrap().as_str().unwrap().starts_with(&[0xfe, 0xff]));
        let text = String::from_utf8_lossy(&pdf);
        for absent in ["/StructTreeRoot", "/Metadata", "/DeviceRGB", "/ICCBased", "/SMask", "/Annots"] { assert!(!text.contains(absent), "the interior has {absent}"); }
        // Fonts are embedded as Krilla writes them: TrueType (FontFile2) for the serif faces.
        assert!(text.contains("/FontFile2") || text.contains("/FontFile3"), "no embedded font");
        assert_eq!(interior(&body).x1a, Some(pdf), "the same book, different bytes");
        if let Ok(dir) = std::env::var("LFM_PDF_OUT") { std::fs::write(format!("{dir}/x1a.pdf"), out.x1a.unwrap()).unwrap(); }
    }

    /// A semi-transparent coloured box, a blend mode and an RGB image with transparent pixels come
    /// out gray and opaque, and the author is told what was flattened; dark-gray text is named.
    #[test]
    fn transparency_and_colour_are_flattened_to_gray_and_said() {
        // 2×1 pixels: opaque red, half-transparent blue.
        let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAADklEQVR4nGP4z8AAQg0AD3oDfnfpf5cAAAAASUVORK5CYII=";
        let body = format!(r#"<section><h1 style="color:#333">Colour</h1><div style="background:rgba(200,30,30,.5);height:60px;mix-blend-mode:multiply"></div><img src="{png}" alt="Dots" style="width:100px;height:50px"><div style="opacity:.5"><p>{}</p></div></section>"#, prose(40));
        let out = interior(&body);
        assert_eq!(out.error, None);
        assert_eq!(out.x1a_problems, Vec::<String>::new());
        let pdf = out.x1a.expect("the interior");
        let notes = out.x1a_notes.join("\n");
        assert!(notes.contains("semi-transparent") && notes.contains("with transparent pixels"), "{notes}");
        assert!(notes.contains("blend mode"), "{notes}");
        assert!(notes.contains("not 100 % black"), "{notes}");
        let text = String::from_utf8_lossy(&pdf);
        assert!(!text.contains("/DeviceRGB") && !text.contains("/SMask") && !text.contains("/CA "), "the interior kept colour or transparency");
        // The box, a row of one gray across the column: the luminance of rgb(200,30,30) at half
        // opacity over white.
        let pages = crate::pdf::raster_rgb(&pdf, Some(&[0]), 1.0).unwrap();
        let (w, _, rgb) = &pages[0];
        let want = crate::pdf::gray_of(200, 30, 30, 0.5);
        let found = rgb.chunks_exact(*w as usize * 3).any(|row| {
            row.chunks_exact(3).filter(|p| p[0].abs_diff(want) <= 2 && p[0] == p[1] && p[1] == p[2]).count() > 300
        });
        assert!(found, "no row of gray {want} for the box");
    }

    /// The checks catch what they guard: an RGB operator slipped into a page, a missing output
    /// intent, a wrong version.
    #[test]
    fn the_checks_catch_an_injected_violation() {
        let out = interior(&format!("<section><p>{}</p></section>", prose(30)));
        let pdf = out.x1a.expect("the interior");
        assert_eq!(check(&pdf, out.pages), Vec::<String>::new());
        let mut doc = Document::load_mem(&pdf).unwrap();
        let page = *doc.get_pages().values().next().unwrap();
        let content = doc.get_page_content(page);
        let mut bad = b"1 0 0 rg 0 0 10 10 re f\n".to_vec();
        bad.extend(content);
        doc.change_page_content(page, bad).unwrap();
        let mut out_bytes = Vec::new();
        doc.save_to(&mut out_bytes).unwrap();
        let found = check(&out_bytes, out.pages);
        assert!(found.iter().any(|p| p.contains("RGB")), "{found:?}");
        // No output intent, and PDF 1.7.
        let mut doc = Document::load_mem(&pdf).unwrap();
        let root = doc.trailer.get(b"Root").and_then(Object::as_reference).unwrap();
        doc.get_object_mut(root).and_then(Object::as_dict_mut).unwrap().remove(b"OutputIntents");
        doc.version = "1.7".into();
        let mut out_bytes = Vec::new();
        doc.save_to(&mut out_bytes).unwrap();
        let found = check(&out_bytes, out.pages);
        assert!(found.iter().any(|p| p.contains("output intent")) && found.iter().any(|p| p.contains("PDF 1.3")), "{found:?}");
    }

    #[test]
    fn dates_are_pdf_dates() {
        assert_eq!(pdf_date("2026-01-02T03:04:05Z").as_deref(), Some("D:20260102030405+00'00'"));
        assert_eq!(pdf_date("2026-01-02"), None);
    }
}

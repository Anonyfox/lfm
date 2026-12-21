//! The paper's references (paper.md 5): BibTeX and BibLaTeX (read by biblatex) or CSL-JSON, as CSL
//! items, and citations and bibliographies formatted by hayagriva in the CSL styles lfm ships
//! (assets/csl, built in), in the paper's language.
//!
//! Every entry becomes a CSL-JSON item, so both kinds of source are formatted alike, by the path
//! hayagriva's CSL test suite runs. BibTeX is mapped as Pandoc and Zotero map it; an arXiv preprint
//! (`eprint` with `archivePrefix`/`eprinttype` arXiv, or Google Scholar's `journal = {arXiv preprint
//! arXiv:…}`) becomes what arXiv's own records say: an `article` numbered `arXiv:<id>`, published by
//! arXiv, with arXiv's DOI `10.48550/arXiv.<id>` unless it has one.
//!
//! Two of hayagriva's departures from CSL are corrected here, outside its code and the style files:
//! a `<names>` without a `<name>` child renders no names (CSL: the default name options), so such a
//! `<names>` gets an empty `<name/>` as the style is read; and `text-case="capitalize-first"`
//! capitalises a first word that is not lowercase ("arXiv", "eLife"; CSL: only lowercase words), so
//! those words of an item are restored in the output, as are words with inner capitals that title
//! case lowered ("Elife"). And a paper in edited proceedings is formatted as a chapter (a part of an
//! edited book, as CSL types it), since hayagriva drops its pages and publisher in APA otherwise.
//! Runs of spaces hayagriva leaves between parts are collapsed, a date loses the delimiter it writes
//! before a part the item lacks (NLM: "2019 ;8(3)"), and a comma left before a period by an empty
//! part goes (Chicago: "Preprint, arXiv,.").
//!
//! Output is HTML: `<i>`, `<b>`, `<sup>`, `<sub>`, small caps as a span, links as `<a>` (DOIs as
//! `https://doi.org/…`), all text escaped.
use crate::util::{Blob, Frame};
use hayagriva::citationberg::json::Item;
use hayagriva::citationberg::taxonomy::Locator;
use hayagriva::citationberg::{IndependentStyle, Locale, LocaleCode, LocaleFile, Style};
use hayagriva::{
    BibliographyDriver, BibliographyRequest, BufWriteFormat, CitationItem, CitationRequest, CitePurpose, ElemChild, ElemChildren,
    Formatting, LocatorPayload, SpecificLocator,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::sync::OnceLock;

/// A work as CSL-JSON, with the fields it had that CSL has no place for, and its line in the source.
type CslWork = (Map<String, Value>, Vec<(String, String)>, usize);

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Debug)]
#[serde(rename_all = "kebab-case")]
pub enum Kind {
    Bibtex,
    CslJson,
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct Problem {
    pub message: String,
    /// 1-based; 0 when unknown.
    pub line: u32,
    /// 1-based, in characters; 0 when unknown.
    pub column: u32,
}

#[derive(Serialize, Debug, Clone, PartialEq, Default)]
pub struct Name {
    pub family: String,
    pub given: String,
}

/// An entry as the paper's checks read it; `None` where the source has no such field.
#[derive(Serialize, Debug, Clone, PartialEq, Default)]
pub struct Entry {
    pub key: String,
    /// The CSL type: article-journal, book, chapter, paper-conference, article (preprints), …
    #[serde(rename = "type")]
    pub kind: String,
    pub title: Option<String>,
    pub authors: Vec<Name>,
    pub editors: Vec<Name>,
    pub year: Option<i64>,
    pub container: Option<String>,
    pub volume: Option<String>,
    pub issue: Option<String>,
    pub pages: Option<String>,
    pub doi: Option<String>,
    pub url: Option<String>,
    pub arxiv: Option<String>,
    pub publisher: Option<String>,
    /// The source's own fields, verbatim (BibTeX names lowercased).
    pub fields: Vec<(String, String)>,
    pub line: u32,
    pub column: u32,
}

/// A source read: its entries in order, and what could not be read, located.
#[derive(Debug, Default)]
pub struct Library {
    pub entries: Vec<Entry>,
    pub items: Vec<Item>,
    pub problems: Vec<Problem>,
}

// ── Reading ──

/// Line and column (1-based, columns in characters) of a byte offset.
fn locate(src: &str, at: usize) -> (u32, u32) {
    let at = at.min(src.len());
    let at = (0..=at).rev().find(|&i| src.is_char_boundary(i)).unwrap_or(0);
    let before = &src[..at];
    let line = before.matches('\n').count() as u32 + 1;
    let col = before.rsplit('\n').next().map_or(0, |l| l.chars().count()) as u32 + 1;
    (line, col)
}

pub fn read(kind: Kind, src: &str) -> Library {
    let mut lib = Library::default();
    let csl: Vec<CslWork> = match kind {
        Kind::Bibtex => bibtex(src, &mut lib.problems),
        Kind::CslJson => csl_json(src, &mut lib.problems),
    };
    for (mut m, fields, at) in csl {
        let key = m.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
        let (line, column) = locate(src, at);
        normalise_dates(&mut m);
        // A paper in edited proceedings is, to CSL, a part of an edited book: hayagriva loses its
        // editors' monographic branch in APA for `paper-conference` (no pages, no publisher).
        let mut csl = m.clone();
        if csl.get("type").and_then(Value::as_str) == Some("paper-conference") && csl.contains_key("editor") {
            csl.insert("type".into(), json!("chapter"));
        }
        match serde_json::from_value::<Item>(Value::Object(csl)) {
            Ok(item) => {
                lib.entries.push(entry(&key, &m, fields, line, column));
                lib.items.push(item);
            }
            Err(e) => lib.problems.push(Problem { message: format!("the entry {key} cannot be read: {e}"), line, column }),
        }
    }
    lib
}

fn s(v: &Value) -> Option<String> {
    match v {
        Value::String(s) if !s.trim().is_empty() => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn names(v: Option<&Value>) -> Vec<Name> {
    v.and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .map(|n| {
                    let f = |k: &str| n.get(k).and_then(s).unwrap_or_default();
                    match n.get("literal").and_then(s) {
                        Some(l) => Name { family: l, given: String::new() },
                        None => {
                            let particle = f("non-dropping-particle");
                            let family = if particle.is_empty() { f("family") } else { format!("{particle} {}", f("family")) };
                            Name { family, given: f("given") }
                        }
                    }
                })
                .collect()
        })
        .unwrap_or_default()
}

/// What the checks read of a CSL item.
fn entry(key: &str, m: &Map<String, Value>, fields: Vec<(String, String)>, line: u32, column: u32) -> Entry {
    let get = |k: &str| m.get(k).and_then(s);
    let year = m.get("issued").and_then(|d| d.get("date-parts")).and_then(|p| p.get(0)).and_then(|p| p.get(0)).and_then(|y| match y {
        Value::Number(n) => n.as_i64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    });
    let doi = get("DOI");
    let url = get("URL");
    let number = get("number");
    let arxiv = number
        .as_deref()
        .and_then(|n| n.strip_prefix("arXiv:"))
        .map(str::to_string)
        .or_else(|| doi.as_deref().and_then(|d| d.strip_prefix("10.48550/arXiv.")).map(str::to_string))
        .or_else(|| url.as_deref().and_then(arxiv_in_url));
    Entry {
        key: key.to_string(),
        kind: get("type").unwrap_or_default(),
        title: get("title"),
        authors: names(m.get("author")),
        editors: names(m.get("editor")),
        year,
        container: get("container-title"),
        volume: get("volume"),
        issue: get("issue"),
        pages: get("page"),
        doi,
        url,
        arxiv,
        publisher: get("publisher"),
        fields,
        line,
        column,
    }
}

fn arxiv_in_url(u: &str) -> Option<String> {
    let rest = u.split("arxiv.org/").nth(1)?;
    let id = rest.strip_prefix("abs/").or_else(|| rest.strip_prefix("pdf/"))?;
    let id = id.trim_end_matches(".pdf").trim_end_matches('/');
    (!id.is_empty()).then(|| id.to_string())
}

/// A modern arXiv id (`1810.04805`, `2301.12345v2`) at the start of `s`.
fn arxiv_id(s: &str) -> Option<String> {
    let id: String = s.chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '.' || *c == '/' || *c == '-').collect();
    let id = id.trim_end_matches('.');
    let (a, b) = id.split_once('.').unwrap_or((id, ""));
    let modern = a.len() == 4 && a.bytes().all(|c| c.is_ascii_digit()) && b.len() >= 4 && b.bytes().take(4).all(|c| c.is_ascii_digit());
    let old = id.contains('/') && id.rsplit('/').next().is_some_and(|n| n.len() >= 7 && n.bytes().all(|c| c.is_ascii_digit()));
    (modern || old).then(|| id.to_string())
}

/// Only the first date of a range, and a raw date as its parts: hayagriva takes no ranges.
fn normalise_dates(m: &mut Map<String, Value>) {
    for (_, v) in m.iter_mut() {
        let Some(d) = v.as_object_mut() else { continue };
        if let Some(Value::Array(parts)) = d.get_mut("date-parts") {
            parts.truncate(1);
        } else if let Some(raw) = d.get("raw").and_then(Value::as_str) {
            let parts: Vec<i64> = raw.split('/').next().unwrap_or("").split('-').map_while(|p| p.trim().parse().ok()).take(3).collect();
            if !parts.is_empty() {
                d.insert("date-parts".into(), json!([parts]));
            }
        }
        d.remove("raw");
    }
}

fn csl_json(src: &str, problems: &mut Vec<Problem>) -> Vec<CslWork> {
    let items: Vec<Value> = match serde_json::from_str(src) {
        Ok(Value::Array(a)) => a,
        Ok(_) => {
            problems.push(Problem { message: "a CSL-JSON file is a list of items: [ {\"id\": …, \"type\": …}, … ]".into(), line: 1, column: 1 });
            return vec![];
        }
        Err(e) => {
            problems.push(Problem { message: format!("not valid JSON: {e}"), line: e.line() as u32, column: e.column() as u32 });
            return vec![];
        }
    };
    let mut from = 0;
    let mut out = Vec::new();
    for (i, v) in items.into_iter().enumerate() {
        let Value::Object(mut m) = v else {
            problems.push(Problem { message: format!("item {} is not an object", i + 1), line: 0, column: 0 });
            continue;
        };
        let id = match m.get("id") {
            Some(Value::String(s)) if !s.is_empty() => s.clone(),
            Some(Value::Number(n)) => n.to_string(),
            _ => {
                problems.push(Problem { message: format!("item {} has no \"id\"", i + 1), line: 0, column: 0 });
                continue;
            }
        };
        m.insert("id".into(), Value::String(id.clone()));
        // Where the item is: its id, searched in order.
        let needle = serde_json::to_string(&id).unwrap_or_default();
        let at = src[from..].find(&needle).map_or(0, |i| from + i);
        from = at.max(from);
        if !m.contains_key("type") {
            let (line, column) = locate(src, at);
            problems.push(Problem { message: format!("the item {id} has no \"type\""), line, column });
            continue;
        }
        let fields = m.iter().filter_map(|(k, v)| s(v).map(|v| (k.clone(), v))).collect();
        out.push((m, fields, at));
    }
    out
}

fn bibtex(src: &str, problems: &mut Vec<Problem>) -> Vec<CslWork> {
    use biblatex::{Bibliography, ChunksExt, Person, RawBibliography};
    let raw = match RawBibliography::parse(src) {
        Ok(r) => r,
        Err(e) => {
            let (line, column) = locate(src, e.span.start);
            problems.push(Problem { message: format!("the BibTeX cannot be read: {}", e.kind), line, column });
            return vec![];
        }
    };
    let starts: HashMap<&str, (usize, String)> = raw.entries.iter().map(|e| (e.v.key.v, (e.span.start, e.v.kind.v.to_ascii_lowercase()))).collect();
    let bib = match Bibliography::parse(src) {
        Ok(b) => b,
        Err(e) => {
            let (line, column) = locate(src, e.span.start);
            problems.push(Problem { message: format!("the BibTeX cannot be read: {}", e.kind), line, column });
            return vec![];
        }
    };
    let mut out = Vec::new();
    for e in bib.iter() {
        let (at, kind) = starts.get(e.key.as_str()).cloned().unwrap_or((0, String::new()));
        let fields: Vec<(String, String)> = e.fields.iter().map(|(k, v)| (k.to_ascii_lowercase(), v.format_verbatim())).collect();
        let get = |k: &str| fields.iter().find(|(n, _)| n == k).map(|(_, v)| v.trim().to_string()).filter(|v| !v.is_empty());
        let people = |k: &str| -> Value {
            let Ok(list) = e.get_as::<Vec<Person>>(k) else { return Value::Null };
            Value::Array(
                list.into_iter()
                    .map(|p| {
                        if p.given_name.is_empty() && p.prefix.is_empty() {
                            json!({ "literal": p.name })
                        } else {
                            let mut n = Map::new();
                            n.insert("family".into(), json!(p.name));
                            if !p.given_name.is_empty() {
                                n.insert("given".into(), json!(p.given_name));
                            }
                            if !p.prefix.is_empty() {
                                n.insert("non-dropping-particle".into(), json!(p.prefix));
                            }
                            if !p.suffix.is_empty() {
                                n.insert("suffix".into(), json!(p.suffix));
                            }
                            Value::Object(n)
                        }
                    })
                    .collect(),
            )
        };
        let mut m = Map::new();
        let put = |m: &mut Map<String, Value>, k: &str, v: Option<String>| {
            if let Some(v) = v {
                m.insert(k.into(), Value::String(v));
            }
        };
        m.insert("id".into(), json!(e.key));
        let journal = get("journaltitle").or_else(|| get("journal"));
        let arxiv = {
            let tagged = get("eprinttype").or_else(|| get("archiveprefix")).is_some_and(|t| t.eq_ignore_ascii_case("arxiv"));
            let eprint = get("eprint").filter(|_| tagged).and_then(|id| arxiv_id(id.trim_start_matches("arXiv:")));
            // Google Scholar's export: journal = {arXiv preprint arXiv:1810.04805}.
            let scholar = journal.as_deref().and_then(|j| {
                let i = j.find("arXiv:")?;
                j[..i].to_ascii_lowercase().contains("arxiv").then(|| arxiv_id(&j[i + 6..]))?
            });
            eprint.or(scholar)
        };
        let csl_type = if arxiv.is_some() {
            "article"
        } else {
            match kind.as_str() {
                "article" if journal.is_some() => "article-journal",
                "article" => "article",
                "book" | "mvbook" | "proceedings" | "mvproceedings" | "collection" | "mvcollection" | "manual" | "booklet" => "book",
                "inbook" | "incollection" | "bookinbook" | "suppbook" | "suppcollection" => "chapter",
                "inproceedings" | "conference" => "paper-conference",
                "thesis" | "phdthesis" | "mastersthesis" => "thesis",
                "report" | "techreport" => "report",
                "online" | "electronic" | "www" => "webpage",
                "unpublished" => "manuscript",
                "dataset" => "dataset",
                "software" => "software",
                "patent" => "patent",
                "periodical" => "periodical",
                _ if get("url").is_some() && journal.is_none() => "webpage",
                _ => "document",
            }
        };
        m.insert("type".into(), json!(csl_type));
        for (k, v) in [("author", people("author")), ("editor", people("editor")), ("translator", people("translator"))] {
            if !v.is_null() {
                m.insert(k.into(), v);
            }
        }
        put(&mut m, "title", get("title"));
        put(&mut m, "title-short", get("shorttitle"));
        let container = match csl_type {
            "article" => None,
            "chapter" | "paper-conference" => get("booktitle").or_else(|| get("maintitle")),
            _ => journal.clone(),
        };
        put(&mut m, "container-title", container);
        put(&mut m, "collection-title", get("series"));
        put(&mut m, "volume", get("volume"));
        let number = get("number").or_else(|| get("issue"));
        if csl_type == "article-journal" || csl_type == "periodical" {
            put(&mut m, "issue", get("issue").or_else(|| get("number")));
        } else {
            put(&mut m, "number", number);
        }
        put(&mut m, "page", get("pages").map(|p| p.replace("--", "-").replace('–', "-")));
        put(&mut m, "edition", get("edition"));
        let publisher = match csl_type {
            "thesis" => get("school").or_else(|| get("institution")).or_else(|| get("publisher")),
            "report" => get("institution").or_else(|| get("publisher")),
            _ => get("publisher").or_else(|| get("organization")).or_else(|| get("institution")),
        };
        put(&mut m, "publisher", publisher);
        put(&mut m, "publisher-place", get("location").or_else(|| get("address")));
        match kind.as_str() {
            "phdthesis" => put(&mut m, "genre", Some("PhD thesis".into())),
            "mastersthesis" => put(&mut m, "genre", Some("Master's thesis".into())),
            _ => put(&mut m, "genre", get("type")),
        }
        let doi = get("doi").map(|d| {
            let d = d.trim();
            ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "http://dx.doi.org/", "doi:"]
                .iter()
                .find_map(|p| d.strip_prefix(p))
                .unwrap_or(d)
                .to_string()
        });
        put(&mut m, "DOI", doi);
        put(&mut m, "URL", get("url"));
        put(&mut m, "ISBN", get("isbn"));
        put(&mut m, "ISSN", get("issn"));
        put(&mut m, "note", get("note"));
        put(&mut m, "language", get("langid").or_else(|| get("language")));
        if let Some(id) = &arxiv {
            m.insert("number".into(), json!(format!("arXiv:{id}")));
            m.entry("publisher").or_insert_with(|| json!("arXiv"));
            m.entry("DOI").or_insert_with(|| json!(format!("10.48550/arXiv.{id}")));
            m.remove("container-title");
        }
        if let Some(parts) = date(get("date"), get("year"), get("month")) {
            m.insert("issued".into(), json!({ "date-parts": [parts] }));
        }
        if let Some(parts) = date(get("urldate"), None, None) {
            m.insert("accessed".into(), json!({ "date-parts": [parts] }));
        }
        out.push((m, fields, at));
    }
    out
}

/// Date parts from BibLaTeX's `date` (`2019-03-04`, `2019/2020`: the start) or `year` and `month`.
fn date(date: Option<String>, year: Option<String>, month: Option<String>) -> Option<Vec<i64>> {
    if let Some(d) = date {
        let parts: Vec<i64> = d.split('/').next()?.split('-').map_while(|p| p.trim().parse().ok()).take(3).collect();
        return (!parts.is_empty()).then_some(parts);
    }
    let y: i64 = year?.trim().chars().take_while(char::is_ascii_digit).collect::<String>().parse().ok()?;
    let mut parts = vec![y];
    if let Some(m) = month {
        let m = m.trim().to_ascii_lowercase();
        const MONTHS: [&str; 12] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
        let n = m.parse::<i64>().ok().filter(|n| (1..=12).contains(n)).or_else(|| MONTHS.iter().position(|p| m.starts_with(p)).map(|i| i as i64 + 1));
        parts.extend(n);
    }
    Some(parts)
}

// ── Styles and locales ──

const STYLES: [(&str, &str); 5] = [
    ("apa", include_str!("../assets/csl/styles/apa.csl")),
    ("ieee", include_str!("../assets/csl/styles/ieee.csl")),
    ("vancouver", include_str!("../assets/csl/styles/nlm-citation-sequence.csl")),
    ("chicago", include_str!("../assets/csl/styles/chicago-author-date.csl")),
    ("nature", include_str!("../assets/csl/styles/nature.csl")),
];

const LOCALES: [(&str, &str); 9] = [
    ("en-US", include_str!("../assets/csl/locales/locales-en-US.xml")),
    ("en-GB", include_str!("../assets/csl/locales/locales-en-GB.xml")),
    ("de-DE", include_str!("../assets/csl/locales/locales-de-DE.xml")),
    ("fr-FR", include_str!("../assets/csl/locales/locales-fr-FR.xml")),
    ("es-ES", include_str!("../assets/csl/locales/locales-es-ES.xml")),
    ("it-IT", include_str!("../assets/csl/locales/locales-it-IT.xml")),
    ("nl-NL", include_str!("../assets/csl/locales/locales-nl-NL.xml")),
    ("pt-PT", include_str!("../assets/csl/locales/locales-pt-PT.xml")),
    ("pt-BR", include_str!("../assets/csl/locales/locales-pt-BR.xml")),
];

/// The style, read the first time a process asks for it: a paper uses one, and Chicago's alone is
/// 168 KB of XML.
fn style(name: &str) -> Result<&'static IndependentStyle, String> {
    static READ: [OnceLock<Result<IndependentStyle, String>>; STYLES.len()] = [const { OnceLock::new() }; STYLES.len()];
    let i = STYLES.iter().position(|(n, _)| *n == name).ok_or_else(|| {
        format!("no citation style {name}; lfm ships {}", STYLES.iter().map(|(n, _)| *n).collect::<Vec<_>>().join(", "))
    })?;
    let (n, xml) = STYLES[i];
    READ[i]
        .get_or_init(|| match Style::from_xml(&with_names(xml)) {
            Ok(Style::Independent(s)) => Ok(s),
            Ok(Style::Dependent(_)) => Err(format!("the style {n} is a dependent style")),
            Err(e) => Err(format!("the style {n} cannot be read: {e}")),
        })
        .as_ref()
        .map_err(Clone::clone)
}

fn read_locale(xml: &str) -> Option<Locale> {
    LocaleFile::from_xml(xml).ok().map(Locale::from)
}

/// The shipped locales a citation in `code` (one of them, from [`locale_for`]) can read, read the
/// first time a process asks: hayagriva consults the locale itself, its language's primary dialect
/// and `en-US`, so its language's locales and `en-US` answer as all of them do.
fn locales(code: &str) -> &'static [Locale] {
    static READ: [OnceLock<Vec<Locale>>; LOCALES.len()] = [const { OnceLock::new() }; LOCALES.len()];
    let lang = |n: &str| n.split('-').next().unwrap_or("").to_string();
    let i = LOCALES.iter().position(|(n, _)| *n == code).unwrap_or(0);
    READ[i].get_or_init(|| {
        let own = lang(LOCALES[i].0);
        LOCALES.iter().filter(|(n, _)| lang(n) == own || *n == "en-US").filter_map(|(_, xml)| read_locale(xml)).collect()
    })
}

/// The shipped locale for a language tag (`de`, `de-AT`, `pt_BR`): the exact one, else the
/// language's first; `en-US` (CSL's own fallback) for a language lfm has no locale for.
pub fn locale_for(tag: &str) -> &'static str {
    let tag = tag.replace('_', "-");
    if let Some((n, _)) = LOCALES.iter().find(|(n, _)| n.eq_ignore_ascii_case(&tag)) {
        return n;
    }
    let lang = tag.split('-').next().unwrap_or("").to_ascii_lowercase();
    LOCALES.iter().find(|(n, _)| n.split('-').next() == Some(lang.as_str())).map_or("en-US", |(n, _)| n)
}

/// The style's XML with an empty `<name/>` in every `<names>` that has children but no `<name>`
/// (hayagriva renders no names there; CSL says the default name options apply).
fn with_names(xml: &str) -> String {
    let tag_at = |s: &str, at: usize, name: &str| {
        s[at..].starts_with(name) && matches!(s.as_bytes().get(at + name.len()), Some(b' ' | b'>' | b'/' | b'\n' | b'\r' | b'\t'))
    };
    let mut out = String::with_capacity(xml.len() + 256);
    let mut i = 0;
    while let Some(o) = xml[i..].find("<names") {
        let start = i + o;
        let Some(gt) = xml[start..].find('>').map(|g| start + g) else { break };
        out.push_str(&xml[i..=gt]);
        i = gt + 1;
        if !tag_at(xml, start, "<names") || xml.as_bytes()[gt - 1] == b'/' {
            continue;
        }
        // Scan to the matching </names>, noting a <name> child at depth 1.
        let (mut depth, mut j, mut named) = (1, i, false);
        while depth > 0 {
            let Some(k) = xml[j..].find('<').map(|k| j + k) else { break };
            if xml[k..].starts_with("</names>") {
                depth -= 1;
            } else if tag_at(xml, k, "<names") {
                if let Some(g) = xml[k..].find('>').map(|g| k + g)
                    && xml.as_bytes()[g - 1] != b'/'
                {
                    depth += 1;
                }
            } else if depth == 1 && tag_at(xml, k, "<name") {
                named = true;
            }
            j = k + 1;
        }
        if !named {
            out.push_str("<name/>");
        }
    }
    out.push_str(&xml[i..]);
    out
}

// ── Formatting ──

#[derive(Deserialize, Clone, Copy, Default, PartialEq, Eq, Debug)]
#[serde(rename_all = "kebab-case")]
pub enum Mode {
    /// `[@key]`: (Smith, 2021), [3].
    #[default]
    Normal,
    /// `@key` in running text: Smith (2021).
    Narrative,
    /// `[-@key]`: (2021).
    SuppressAuthor,
}

#[derive(Deserialize, Clone, Debug)]
pub struct Cite {
    pub key: String,
    #[serde(default)]
    pub locator: Option<String>,
    #[serde(default)]
    pub mode: Mode,
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct Citation {
    pub html: String,
    pub text: String,
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct Reference {
    pub key: String,
    /// The number or label set apart in numbered styles ("[1]", "1."); empty otherwise.
    pub label: String,
    pub html: String,
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct Formatted {
    /// The locale the terms are in.
    pub locale: String,
    pub citations: Vec<Citation>,
    pub bibliography: Vec<Reference>,
    /// Cited keys with no entry, in order of first citation; left out of the citations.
    pub missing: Vec<String>,
}

/// A Pandoc locator (`p. 12`, `pp. 3–5`, `chap. 2`, `sec. 4.1`, `12`) as a CSL locator and its value.
fn locator(s: &str) -> (Locator, &str) {
    let s = s.trim();
    let (label, value) = match s.find(|c: char| c.is_whitespace() || c.is_ascii_digit()) {
        Some(i) if i > 0 => (s[..i].trim_end_matches('.'), s[i..].trim()),
        _ => ("", s),
    };
    let kind = match label.to_lowercase().as_str() {
        "" | "p" | "pp" | "page" | "pages" | "s" | "seite" | "seiten" => Locator::Page,
        "chap" | "chaps" | "ch" | "chapter" | "chapters" | "kap" | "kapitel" => Locator::Chapter,
        "sec" | "secs" | "section" | "sections" | "§" | "§§" | "abschn" | "abschnitt" => Locator::Section,
        "fig" | "figs" | "figure" | "figures" | "abb" => Locator::Figure,
        "tab" | "tbl" | "table" | "tables" => Locator::Table,
        "para" | "paras" | "paragraph" | "¶" | "¶¶" => Locator::Paragraph,
        "vol" | "vols" | "volume" | "bd" => Locator::Volume,
        "l" | "ll" | "line" | "lines" | "z" => Locator::Line,
        "n" | "nn" | "note" | "notes" | "fn" => Locator::Note,
        "eq" | "eqs" | "equation" => Locator::Equation,
        "app" | "appendix" | "anh" => Locator::Appendix,
        "col" | "cols" | "column" => Locator::Column,
        "pt" | "part" | "teil" => Locator::Part,
        "v" | "vv" | "verse" => Locator::Verse,
        "bk" | "book" => Locator::Book,
        _ => return (Locator::Page, s),
    };
    (kind, value)
}

pub fn format_library(lib: &Library, style_name: &str, locale_tag: &str, groups: &[Vec<Cite>]) -> Result<Formatted, String> {
    format_with(lib, style_name, locale_tag, groups, locales(locale_for(locale_tag)))
}

fn format_with(lib: &Library, style_name: &str, locale_tag: &str, groups: &[Vec<Cite>], locale_files: &[Locale]) -> Result<Formatted, String> {
    let style = style(style_name)?;
    let code = locale_for(locale_tag);
    let by_key: HashMap<&str, usize> = lib.entries.iter().enumerate().map(|(i, e)| (e.key.as_str(), i)).rev().collect();
    let mut missing: Vec<String> = Vec::new();
    let mut driver = BibliographyDriver::new();
    let mut cited = Vec::new();
    for group in groups {
        let mut items = Vec::new();
        for c in group {
            let Some(&i) = by_key.get(c.key.as_str()) else {
                if !missing.contains(&c.key) {
                    missing.push(c.key.clone());
                }
                continue;
            };
            cited.push(i);
            let loc = c.locator.as_deref().filter(|l| !l.trim().is_empty()).map(|l| {
                let (kind, value) = locator(l);
                SpecificLocator(kind, LocatorPayload::Str(value))
            });
            let purpose = match c.mode {
                Mode::Normal => None,
                Mode::Narrative => Some(CitePurpose::Prose),
                Mode::SuppressAuthor => Some(CitePurpose::Year),
            };
            items.push(CitationItem::new(&lib.items[i], loc, None, false, purpose));
        }
        if !items.is_empty() {
            driver.citation(CitationRequest::new(items, style, Some(LocaleCode(code.into())), locale_files, None));
        }
    }
    let rendered = driver.finish(BibliographyRequest::new(style, Some(LocaleCode(code.into())), locale_files));
    // Words of the cited items as written: those with inner capitals are restored where the style
    // changed their case ("arXiv", "eLife", "BERT").
    let mut words: HashMap<String, String> = HashMap::new();
    let mut written: std::collections::HashSet<String> = std::collections::HashSet::new();
    for &i in &cited {
        for (_, v) in &lib.entries[i].fields {
            for w in v.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()) {
                if w.chars().skip(1).any(char::is_uppercase) {
                    words.entry(w.to_lowercase()).or_insert_with(|| w.to_string());
                }
                written.insert(w.to_string());
            }
        }
    }
    let restore = |s: String| restore_words(&s, &words, &written);
    // A group whose every key is missing still answers, empty, so answers pair with requests.
    let mut out = rendered.citations.iter();
    let citations = groups
        .iter()
        .map(|g| {
            if g.iter().all(|c| !by_key.contains_key(c.key.as_str())) {
                return Citation { html: String::new(), text: String::new() };
            }
            let c = out.next().map(|c| tidy(&c.citation));
            let (mut h, mut t) = (c.as_ref().map(html).unwrap_or_default(), c.as_ref().map(plain).unwrap_or_default());
            // hayagriva leaves a citation's affixes off when an item asks for a form; Pandoc's
            // [-@key] keeps them: (2021).
            let suppressed = g.iter().any(|c| c.mode == Mode::SuppressAuthor) && g.iter().all(|c| c.mode != Mode::Narrative);
            if suppressed {
                let layout = &style.citation.layout;
                let (pre, post) = (layout.prefix.as_deref().unwrap_or(""), layout.suffix.as_deref().unwrap_or(""));
                if !t.starts_with(pre) || pre.is_empty() {
                    let (mut ep, mut es) = (String::new(), String::new());
                    escape(&mut ep, pre);
                    escape(&mut es, post);
                    h = format!("{ep}{h}{es}");
                    t = format!("{pre}{t}{post}");
                }
            }
            Citation { html: restore(h), text: restore(t) }
        })
        .collect();
    let bibliography = rendered
        .bibliography
        .map(|b| {
            b.items
                .into_iter()
                .map(|item| Reference {
                    key: item.key,
                    label: item.first_field.map(|f| restore(html(&tidy(&ElemChildren(vec![f]))))).unwrap_or_default(),
                    html: restore(html(&tidy(&item.content))),
                })
                .collect()
        })
        .unwrap_or_default();
    Ok(Formatted { locale: code.into(), citations, bibliography, missing })
}

/// The rendered tree without two of hayagriva's leftovers: the delimiter a date writes before a part
/// the item lacks ("2019 " for a year-only date in NLM's "year month day"), trimmed from the date's
/// ends; and the delimiter a group writes before an element that turned out empty, which leaves a
/// comma before the period that ends the part ("Preprint, arXiv,." in Chicago).
fn tidy(c: &ElemChildren) -> ElemChildren {
    fn texts<'a>(c: &'a mut ElemChildren, out: &mut Vec<&'a mut String>) {
        for child in c.0.iter_mut() {
            match child {
                ElemChild::Text(t) => out.push(&mut t.text),
                ElemChild::Elem(e) => texts(&mut e.children, out),
                ElemChild::Markup(m) => out.push(m),
                ElemChild::Link { text, .. } => out.push(&mut text.text),
                ElemChild::Transparent { .. } => {}
            }
        }
    }
    fn dates(c: &mut ElemChildren) {
        for child in c.0.iter_mut() {
            if let ElemChild::Elem(e) = child {
                if e.meta == Some(hayagriva::ElemMeta::Date) {
                    let mut t = Vec::new();
                    texts(&mut e.children, &mut t);
                    if let Some(last) = t.iter_mut().rev().find(|s| !s.is_empty()) {
                        let n = last.trim_end().len();
                        last.truncate(n);
                    }
                    if let Some(first) = t.iter_mut().find(|s| !s.is_empty()) {
                        let n = first.len() - first.trim_start().len();
                        first.drain(..n);
                    }
                } else {
                    dates(&mut e.children);
                }
            }
        }
    }
    let mut c = c.clone();
    dates(&mut c);
    // A comma right before a period, across runs: the comma goes.
    let mut t = Vec::new();
    texts(&mut c, &mut t);
    let mut prev: Option<usize> = None;
    for i in 0..t.len() {
        if t[i].starts_with('.')
            && let Some(p) = prev
            && t[p].ends_with(',')
        {
            t[p].pop();
        }
        while let Some(at) = t[i].find(",.") {
            t[i].remove(at);
        }
        if !t[i].is_empty() {
            prev = Some(i);
        }
    }
    c
}

fn plain(c: &ElemChildren) -> String {
    let mut s = String::new();
    let _ = c.write_buf(&mut s, BufWriteFormat::Plain);
    s
}

/// Each word outside tags whose case the style changed back to how the entries write it, if it has
/// inner capitals; runs of spaces as one.
fn restore_words(s: &str, words: &HashMap<String, String>, written: &std::collections::HashSet<String>) -> String {
    let mut out = String::with_capacity(s.len());
    let mut in_tag = false;
    let mut word = String::new();
    let flush = |out: &mut String, word: &mut String| {
        if !word.is_empty() {
            match words.get(&word.to_lowercase()) {
                Some(w) if !written.contains(word.as_str()) => out.push_str(w),
                _ => out.push_str(word),
            }
            word.clear();
        }
    };
    for c in s.chars() {
        if !in_tag && c.is_alphanumeric() {
            word.push(c);
            continue;
        }
        flush(&mut out, &mut word);
        match c {
            '<' => in_tag = true,
            '>' => in_tag = false,
            ' ' if !in_tag && out.ends_with(' ') => continue,
            _ => {}
        }
        out.push(c);
    }
    flush(&mut out, &mut word);
    out
}

fn escape(out: &mut String, s: &str) {
    for c in s.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            c => out.push(c),
        }
    }
}

/// The opening tags of a formatting, outermost first; closing is their reverse.
fn tags(f: &Formatting) -> Vec<(&'static str, &'static str)> {
    use hayagriva::citationberg::{FontStyle, FontVariant, FontWeight, TextDecoration, VerticalAlign};
    let mut t = Vec::new();
    if f.font_weight == FontWeight::Bold {
        t.push(("<b>", "</b>"));
    }
    if f.font_style == FontStyle::Italic {
        t.push(("<i>", "</i>"));
    }
    if f.font_variant == FontVariant::SmallCaps {
        t.push(("<span style=\"font-variant:small-caps\">", "</span>"));
    }
    if f.text_decoration == TextDecoration::Underline {
        t.push(("<u>", "</u>"));
    }
    match f.vertical_align {
        VerticalAlign::Sup => t.push(("<sup>", "</sup>")),
        VerticalAlign::Sub => t.push(("<sub>", "</sub>")),
        _ => {}
    }
    t
}

/// Rendered CSL as HTML; neighbouring runs with the same formatting share their tags.
fn html(children: &ElemChildren) -> String {
    enum Run<'a> {
        Text(&'a str),
        Link(&'a str, &'a str),
    }
    fn flatten<'a>(c: &'a ElemChildren, runs: &mut Vec<(Formatting, Run<'a>)>) {
        for child in &c.0 {
            match child {
                ElemChild::Text(t) => runs.push((t.formatting, Run::Text(&t.text))),
                ElemChild::Elem(e) => flatten(&e.children, runs),
                ElemChild::Markup(m) => runs.push((Formatting::default(), Run::Text(m))),
                ElemChild::Link { text, url } => runs.push((text.formatting, Run::Link(&text.text, url))),
                ElemChild::Transparent { .. } => {}
            }
        }
    }
    let mut runs = Vec::new();
    flatten(children, &mut runs);
    let mut out = String::new();
    let mut open: Option<Formatting> = None;
    let close = |out: &mut String, f: &Formatting| tags(f).iter().rev().for_each(|(_, c)| out.push_str(c));
    for (f, run) in &runs {
        if open.as_ref() != Some(f) {
            if let Some(o) = &open {
                close(&mut out, o);
            }
            tags(f).iter().for_each(|(o, _)| out.push_str(o));
            open = Some(*f);
        }
        match run {
            Run::Text(t) => escape(&mut out, t),
            Run::Link(t, url) => {
                out.push_str("<a href=\"");
                escape(&mut out, url);
                out.push_str("\">");
                escape(&mut out, t);
                out.push_str("</a>");
            }
        }
    }
    if let Some(o) = &open {
        close(&mut out, o);
    }
    out
}

// ── The C boundary ──

#[derive(Deserialize)]
struct ReadRequest {
    kind: Kind,
    text_blob: Blob,
}

#[derive(Serialize)]
struct ReadResponse<'a> {
    entries: &'a [Entry],
    problems: &'a [Problem],
}

pub fn parse(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: ReadRequest = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let lib = read(req.kind, frame.text(req.text_blob)?);
    crate::util::answer(&ReadResponse { entries: &lib.entries, problems: &lib.problems })
}

#[derive(Deserialize)]
struct FormatRequest {
    kind: Kind,
    text_blob: Blob,
    style: String,
    locale: String,
    citations: Vec<Vec<Cite>>,
}

pub fn format(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: FormatRequest = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let lib = read(req.kind, frame.text(req.text_blob)?);
    let f = format_library(&lib, &req.style, &req.locale, &req.citations)?;
    crate::util::answer(&f)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A journal article, a book and an arXiv preprint as APA 7's own examples, and a paper in
    /// edited proceedings.
    pub(crate) const BIB: &str = r#"@article{grady2019,
  author = {Grady, Jessica S. and Her, Malina and Moreno, Geena and Perez, Catherine and Yelinek, Jillian},
  title = {Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the {United States}},
  journal = {Psychology of Popular Media Culture},
  year = {2019}, volume = {8}, number = {3}, pages = {207--217},
  doi = {10.1037/ppm0000185}
}
@book{jackson2019,
  author = {Jackson, Lynne M.},
  title = {The psychology of prejudice: From attitudes to social action},
  edition = {2}, publisher = {American Psychological Association}, year = {2019},
  doi = {https://doi.org/10.1037/0000168-000}
}
@inproceedings{vaswani2017,
  author = {Vaswani, Ashish and Shazeer, Noam and Parmar, Niki},
  title = {Attention is all you need},
  booktitle = {Advances in Neural Information Processing Systems 30},
  editor = {Guyon, Isabelle and von Luxburg, Ulrike},
  pages = {5998--6008}, year = {2017}, publisher = {Curran Associates}, address = {Red Hook, NY, USA}
}
@misc{devlin2018,
  author = {Devlin, Jacob and Chang, Ming-Wei and Lee, Kenton and Toutanova, Kristina},
  title = {{BERT}: Pre-training of deep bidirectional transformers for language understanding},
  year = {2018}, eprint = {1810.04805}, archivePrefix = {arXiv}, primaryClass = {cs.CL}
}
"#;

    fn cite(keys: &[&str]) -> Vec<Cite> {
        keys.iter().map(|k| Cite { key: k.to_string(), locator: None, mode: Mode::Normal }).collect()
    }

    fn formatted(style: &str, locale: &str, groups: &[Vec<Cite>]) -> Formatted {
        let lib = read(Kind::Bibtex, BIB);
        assert!(lib.problems.is_empty(), "{:?}", lib.problems);
        format_library(&lib, style, locale, groups).unwrap()
    }

    fn each(style: &str) -> Formatted {
        let keys = ["grady2019", "jackson2019", "vaswani2017", "devlin2018"];
        formatted(style, "en-US", &keys.iter().map(|k| cite(&[k])).collect::<Vec<_>>())
    }

    #[test]
    fn entries_are_read_with_their_fields() {
        let lib = read(Kind::Bibtex, BIB);
        let e = &lib.entries;
        assert_eq!(e.len(), 4);
        assert_eq!((e[0].key.as_str(), e[0].kind.as_str(), e[0].year, e[0].line), ("grady2019", "article-journal", Some(2019), 1));
        assert_eq!(e[0].authors[0], Name { family: "Grady".into(), given: "Jessica S.".into() });
        assert_eq!(e[0].container.as_deref(), Some("Psychology of Popular Media Culture"));
        assert_eq!((e[0].volume.as_deref(), e[0].issue.as_deref(), e[0].pages.as_deref()), (Some("8"), Some("3"), Some("207-217")));
        assert_eq!(e[1].doi.as_deref(), Some("10.1037/0000168-000"));
        assert_eq!(e[2].kind, "paper-conference");
        assert_eq!(e[2].editors[1], Name { family: "von Luxburg".into(), given: "Ulrike".into() });
        assert_eq!((e[3].kind.as_str(), e[3].arxiv.as_deref()), ("article", Some("1810.04805")));
        assert_eq!(e[3].doi.as_deref(), Some("10.48550/arXiv.1810.04805"));
        assert!(e[3].fields.contains(&("primaryclass".into(), "cs.CL".into())));
    }

    #[test]
    fn apa_as_its_published_examples() {
        let f = each("apa");
        let c: Vec<_> = f.citations.iter().map(|c| c.text.as_str()).collect();
        assert_eq!(c, ["(Grady et al., 2019)", "(Jackson, 2019)", "(Vaswani et al., 2017)", "(Devlin et al., 2018)"]);
        let b: Vec<_> = f.bibliography.iter().map(|r| r.html.as_str()).collect();
        for (got, want) in b.iter().zip([
            "Devlin, J., Chang, M.-W., Lee, K., &amp; Toutanova, K. (2018). <i>BERT: Pre-training of deep bidirectional transformers for language understanding</i> (arXiv:1810.04805). arXiv. <a href=\"https://doi.org/10.48550/arXiv.1810.04805\">https://doi.org/10.48550/arXiv.1810.04805</a>",
            "Grady, J. S., Her, M., Moreno, G., Perez, C., &amp; Yelinek, J. (2019). Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the United States. <i>Psychology of Popular Media Culture</i>, <i>8</i>(3), 207–217. <a href=\"https://doi.org/10.1037/ppm0000185\">https://doi.org/10.1037/ppm0000185</a>",
            "Jackson, L. M. (2019). <i>The psychology of prejudice: From attitudes to social action</i> (2nd ed.). American Psychological Association. <a href=\"https://doi.org/10.1037/0000168-000\">https://doi.org/10.1037/0000168-000</a>",
            "Vaswani, A., Shazeer, N., &amp; Parmar, N. (2017). Attention is all you need. In I. Guyon &amp; U. von Luxburg (Eds.), <i>Advances in Neural Information Processing Systems 30</i> (pp. 5998–6008). Curran Associates.",
        ]) {
            assert_eq!(*got, want);
        }
        assert!(f.bibliography.iter().all(|r| r.label.is_empty()));
    }

    #[test]
    fn ieee_as_its_published_examples() {
        let f = each("ieee");
        let c: Vec<_> = f.citations.iter().map(|c| c.text.as_str()).collect();
        assert_eq!(c, ["[1]", "[2]", "[3]", "[4]"]);
        let b: Vec<_> = f.bibliography.iter().map(|r| (r.label.as_str(), r.html.as_str())).collect();
        for (got, want) in b.iter().zip([
            ("[1]", "J. S. Grady, M. Her, G. Moreno, C. Perez, and J. Yelinek, “Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the United States,” <i>Psychology of Popular Media Culture</i>, vol. 8, no. 3, pp. 207–217, 2019, doi: <a href=\"https://doi.org/10.1037/ppm0000185\">10.1037/ppm0000185</a>."),
            ("[2]", "L. M. Jackson, <i>The psychology of prejudice: From attitudes to social action</i>, 2nd ed. American Psychological Association, 2019. doi: <a href=\"https://doi.org/10.1037/0000168-000\">10.1037/0000168-000</a>."),
            ("[3]", "A. Vaswani, N. Shazeer, and N. Parmar, “Attention is all you need,” in <i>Advances in Neural Information Processing Systems 30</i>, I. Guyon and U. von Luxburg, Eds., Red Hook, NY, USA: Curran Associates, 2017, pp. 5998–6008."),
            ("[4]", "J. Devlin, M.-W. Chang, K. Lee, and K. Toutanova, “BERT: Pre-training of deep bidirectional transformers for language understanding,” 2018, <i>arXiv</i>: arXiv:1810.04805. doi: <a href=\"https://doi.org/10.48550/arXiv.1810.04805\">10.48550/arXiv.1810.04805</a>."),
        ]) {
            assert_eq!(*got, want);
        }
    }

    #[test]
    fn every_style_names_the_authors() {
        for style in ["vancouver", "chicago", "nature"] {
            let f = each(style);
            assert_eq!(f.bibliography.len(), 4, "{style}");
            assert!(f.bibliography.iter().any(|r| r.html.contains("Grady")), "{style}: {:?}", f.bibliography);
        }
        let v = each("vancouver");
        assert!(v.bibliography.iter().any(|r| r.html.starts_with("Grady JS, Her M, Moreno G, Perez C, Yelinek J.")), "{:?}", v.bibliography);
        let n = each("nature");
        assert_eq!(n.citations[0].html, "<sup>1</sup>");
    }

    #[test]
    fn year_only_dates_and_empty_parts_leave_no_stray_punctuation() {
        // Citing Medicine's journal form: "Journal. 2019;8(3):207-17."
        let v = each("vancouver");
        let g = v.bibliography.iter().find(|r| r.key == "grady2019").unwrap();
        assert_eq!(
            g.html,
            "Grady JS, Her M, Moreno G, Perez C, Yelinek J. Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the United States. Psychology of Popular Media Culture. 2019;8(3):207–17. doi:<a href=\"https://doi.org/10.1037/ppm0000185\">10.1037/ppm0000185</a>"
        );
        // CMOS 18 (14.86) for a preprint: "… Preprint, arXiv, <month day>. URL." — without the day,
        // "Preprint, arXiv. URL."
        let c = each("chicago");
        let d = c.bibliography.iter().find(|r| r.key == "devlin2018").unwrap();
        assert_eq!(
            d.html,
            "Devlin, Jacob, Ming-Wei Chang, Kenton Lee, and Kristina Toutanova. 2018. “BERT: Pre-Training of Deep Bidirectional Transformers for Language Understanding.” arXiv:1810.04805. Preprint, arXiv. <a href=\"https://doi.org/10.48550/arXiv.1810.04805\">https://doi.org/10.48550/arXiv.1810.04805</a>."
        );
        // With the full date the day stays.
        let lib = read(Kind::Bibtex, &BIB.replace("year = {2018}, eprint", "date = {2018-10-11}, eprint"));
        let f = format_library(&lib, "chicago", "en-US", &[cite(&["devlin2018"])]).unwrap();
        assert!(f.bibliography[0].html.contains("Preprint, arXiv, October 11. <a"), "{}", f.bibliography[0].html);
        for style in ["apa", "ieee", "vancouver", "chicago", "nature"] {
            for r in each(style).bibliography {
                assert!(!r.html.contains(",.") && !r.html.contains(" ;") && !r.html.contains("  "), "{style}: {}", r.html);
            }
        }
    }

    #[test]
    fn groups_locators_and_modes() {
        let groups = vec![
            vec![Cite { key: "grady2019".into(), locator: Some("p. 4".into()), mode: Mode::Normal }, Cite { key: "jackson2019".into(), locator: None, mode: Mode::Normal }],
            vec![Cite { key: "jackson2019".into(), locator: Some("chap. 2".into()), mode: Mode::Narrative }],
            vec![Cite { key: "nobody2020".into(), locator: None, mode: Mode::Normal }],
            vec![Cite { key: "grady2019".into(), locator: None, mode: Mode::SuppressAuthor }],
        ];
        let f = formatted("apa", "en-US", &groups);
        let c: Vec<_> = f.citations.iter().map(|c| c.text.as_str()).collect();
        assert_eq!(c, ["(Grady et al., 2019, p. 4; Jackson, 2019)", "Jackson (2019, Chapter 2)", "", "(2019)"]);
        assert_eq!(f.missing, ["nobody2020"]);
        assert_eq!(f.bibliography.len(), 2);
        let i = formatted("ieee", "en-US", &groups);
        assert_eq!(i.citations[0].text, "[1, p. 4], [2]");
    }

    #[test]
    fn the_paper_language_sets_the_terms() {
        let groups = vec![vec![Cite { key: "vaswani2017".into(), locator: Some("p. 4".into()), mode: Mode::Normal }]];
        let f = formatted("apa", "de", &groups);
        assert_eq!(f.locale, "de-DE");
        // APA keeps "et al." in German (its own locale section); the terms are German.
        assert_eq!(f.citations[0].text, "(Vaswani et al., 2017, S. 4)");
        assert!(f.bibliography[0].html.contains("(Hrsg.)") && f.bibliography[0].html.contains("(S. 5998–6008)"), "{:?}", f.bibliography);
        let i = formatted("ieee", "de-DE", &groups);
        assert!(i.bibliography[0].html.contains("Hrsg."), "{:?}", i.bibliography);
        assert_eq!(locale_for("pt_BR"), "pt-BR");
        assert_eq!(locale_for("fr"), "fr-FR");
        assert_eq!(locale_for("es-MX"), "es-ES");
        assert_eq!(locale_for("pl"), "en-US");
    }

    #[test]
    fn csl_json_is_read_and_formatted_alike() {
        let json = r#"[
  {"id": "grady2019", "type": "article-journal", "title": "Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the United States",
   "author": [{"family": "Grady", "given": "Jessica S."}, {"family": "Her", "given": "Malina"}, {"family": "Moreno", "given": "Geena"}, {"family": "Perez", "given": "Catherine"}, {"family": "Yelinek", "given": "Jillian"}],
   "container-title": "Psychology of Popular Media Culture", "issued": {"date-parts": [[2019], [2020]]}, "volume": "8", "issue": 3, "page": "207-217", "DOI": "10.1037/ppm0000185"},
  {"id": "x", "title": "no type"}
]"#;
        let lib = read(Kind::CslJson, json);
        assert_eq!(lib.entries.len(), 1);
        assert_eq!(lib.entries[0].issue.as_deref(), Some("3"));
        assert_eq!((lib.problems[0].message.as_str(), lib.problems[0].line), ("the item x has no \"type\"", 5));
        let f = format_library(&lib, "apa", "en-US", &[cite(&["grady2019"])]).unwrap();
        assert_eq!(f.bibliography[0].html, each("apa").bibliography[1].html);
        let bad = read(Kind::CslJson, "[\n  {\"id\": 1,}\n]");
        assert_eq!((bad.problems[0].line, bad.entries.len()), (2, 0));
    }

    #[test]
    fn broken_bibtex_is_located() {
        let lib = read(Kind::Bibtex, "@article{a, title = {Fine}}\n\n@book{b,\n  title = {Unclosed\n");
        assert!(lib.entries.is_empty());
        assert_eq!(lib.problems.len(), 1);
        assert!(lib.problems[0].line >= 3, "{:?}", lib.problems);
        let scholar = read(Kind::Bibtex, "@article{s, author={Doe, Jane}, title={T}, journal={arXiv preprint arXiv:2301.12345}, year={2023}}");
        assert_eq!(scholar.entries[0].arxiv.as_deref(), Some("2301.12345"));
        assert_eq!(scholar.entries[0].container, None);
    }

    #[test]
    fn html_is_escaped_and_lowercase_first_words_stay() {
        let lib = read(Kind::Bibtex, "@article{e, author={Doe, Jane}, title={Cats & <dogs> in eLife}, journal={eLife}, year={2020}, volume={9}}");
        let f = format_library(&lib, "chicago", "en-US", &[cite(&["e"])]).unwrap();
        let h = &f.bibliography[0].html;
        assert_eq!(h, "Doe, Jane. 2020. “Cats &amp; &lt;dogs&gt; in eLife.” <i>eLife</i> 9.");
        let words = HashMap::from([("arxiv".to_string(), "arXiv".to_string())]);
        let written = ["Bert".to_string()].into_iter().collect();
        assert_eq!(restore_words("ArXiv:  XArXiv <a href=\"ArXiv\">ARXIV.</a>", &words, &written), "arXiv: XArXiv <a href=\"ArXiv\">arXiv.</a>");
    }

    #[test]
    fn names_without_a_name_child_get_one() {
        let x = with_names(r#"<names variable="author"><label prefix=", "/><substitute><names variable="editor"/></substitute></names><names variable="x"><name form="short"/></names>"#);
        assert_eq!(x, r#"<names variable="author"><name/><label prefix=", "/><substitute><names variable="editor"/></substitute></names><names variable="x"><name form="short"/></names>"#);
        for (n, _) in STYLES {
            style(n).unwrap();
        }
    }

    /// Each style in each language reads only the locales it can consult, and answers as with every
    /// shipped locale.
    #[test]
    fn a_languages_locales_answer_as_all_of_them() {
        let all: Vec<Locale> = LOCALES.iter().map(|(n, xml)| read_locale(xml).unwrap_or_else(|| panic!("{n} reads"))).collect();
        let lib = read(Kind::Bibtex, BIB);
        let keys = ["grady2019", "jackson2019", "vaswani2017", "devlin2018"];
        let mut groups: Vec<Vec<Cite>> = keys.iter().map(|k| cite(&[k])).collect();
        groups.push(vec![Cite { key: "vaswani2017".into(), locator: Some("p. 4".into()), mode: Mode::Normal }, Cite { key: "jackson2019".into(), locator: Some("ch. 2".into()), mode: Mode::Normal }]);
        for (style, _) in STYLES {
            for (code, _) in LOCALES {
                let own = locales(code);
                assert!(own.len() < all.len() && own.iter().any(|l| l.lang.as_ref().is_some_and(|c| c.0 == code)), "{code}");
                assert_eq!(format_library(&lib, style, code, &groups), format_with(&lib, style, code, &groups, &all), "{style} {code}");
            }
        }
    }

    #[test]
    fn the_same_request_is_the_same_answer() {
        assert_eq!(each("apa"), each("apa"));
        assert_eq!(each("nature"), each("nature"));
    }

    #[test]
    #[ignore = "timing: cargo test --release bib::tests::speed -- --ignored --nocapture"]
    fn speed() {
        let mut src = String::new();
        for i in 0..30 {
            src.push_str(&BIB.replace("{grady2019,", &format!("{{grady{i},")).replace("{jackson2019,", &format!("{{jackson{i},"))
                .replace("{vaswani2017,", &format!("{{vaswani{i},")).replace("{devlin2018,", &format!("{{devlin{i},")));
        }
        let lib = read(Kind::Bibtex, &src);
        let keys: Vec<String> = lib.entries.iter().take(30).map(|e| e.key.clone()).collect();
        let groups: Vec<Vec<Cite>> = keys.iter().map(|k| cite(&[k.as_str()])).collect();
        format_library(&lib, "apa", "en-US", &groups).unwrap();
        for style in ["apa", "ieee"] {
            let t = std::time::Instant::now();
            let lib = read(Kind::Bibtex, &src);
            let f = format_library(&lib, style, "en-US", &groups).unwrap();
            assert_eq!(f.bibliography.len(), 30);
            eprintln!("{style}: {:.2} ms for 30 cited of 120 entries (read and format)", t.elapsed().as_secs_f64() * 1e3);
        }
    }
}

//! HTML5 parsing for pages lfm did not build (`lfm check`, design 6.5), as browsers parse them:
//! the bytes decoded as the Encoding Standard says (byte-order mark, the transport's charset, the
//! `<meta>` prescan, UTF-8), html5ever's tree builder into an arena, then a compact pre-order stream
//! that OCaml reads into its own tree. Many documents per call, parsed in parallel.
//!
//! The stream, little-endian, strings as a u32 length and UTF-8 bytes:
//! - `1` element: namespace (u8: 0 HTML, 1 SVG, 2 MathML, 3 other), line (u32), name, attribute
//!   count (u32), each attribute's name and value; then its children, then `2`. A template's
//!   children are its template contents.
//! - `3` text, `4` raw text (the body of script, style, xmp, iframe, noembed, noframes, plaintext,
//!   noscript: printed as it is), `5` comment, `6` doctype (its name, public and system identifiers).
use crate::util::{par_map, Blob, Frame, Writer};
use encoding_rs::{Encoding, UTF_8, UTF_16BE, UTF_16LE, WINDOWS_1252, X_USER_DEFINED};
use html5ever::tendril::{StrTendril, TendrilSink};
use html5ever::tree_builder::{ElementFlags, NodeOrText, QuirksMode, TreeSink};
use html5ever::{local_name, ns, parse_document, Attribute, ExpandedName, ParseOpts, QualName};
use serde::{Deserialize, Serialize};
use std::borrow::Cow;
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};

/// Nesting beyond this depth is attached at this depth, as Blink does
/// (`kMaximumHTMLParserDOMTreeDepth`): the tree matches a browser's, and no reader of it recurses
/// without bound.
const MAX_DEPTH: usize = 512;
/// Parse errors kept per document, with their lines; the rest are counted.
const MAX_ERRORS: usize = 200;
/// A document larger than this is refused rather than parsed (`lfm check` fetches at most 8 MiB).
const MAX_BYTES: usize = 64 << 20;

// ── Encoding ──

fn space(b: u8) -> bool { matches!(b, 0x09 | 0x0A | 0x0C | 0x0D | 0x20) }

/// A label as the Encoding Standard reads it, with the prescan's two substitutions: UTF-16 from a
/// `<meta>` cannot be right (the bytes being read are ASCII-compatible), and x-user-defined means
/// windows-1252.
fn meta_encoding(label: &[u8]) -> Option<&'static Encoding> {
    let e = Encoding::for_label(label)?;
    Some(if e == UTF_16BE || e == UTF_16LE { UTF_8 } else if e == X_USER_DEFINED { WINDOWS_1252 } else { e })
}

/// "Extracting a character encoding from a meta element" (HTML, 2.6.5): the charset parameter of a
/// `content` value.
fn charset_in_content(v: &[u8]) -> Option<&'static Encoding> {
    let lower: Vec<u8> = v.to_ascii_lowercase();
    let mut pos = 0;
    loop {
        let at = lower[pos..].windows(7).position(|w| w == b"charset")? + pos + 7;
        let mut p = at;
        while p < v.len() && space(v[p]) { p += 1; }
        if p < v.len() && v[p] == b'=' {
            p += 1;
            while p < v.len() && space(v[p]) { p += 1; }
            if p >= v.len() { return None; }
            let q = v[p];
            if q == b'"' || q == b'\'' {
                let end = v[p + 1..].iter().position(|&b| b == q)? + p + 1;
                return meta_encoding(&v[p + 1..end]);
            }
            let end = v[p..].iter().position(|&b| space(b) || b == b';').map_or(v.len(), |e| e + p);
            if end == p { return None; }
            return meta_encoding(&v[p..end]);
        }
        pos = at;
    }
}

/// "Get an attribute" of the prescan: a name and value, lowercased, from `pos`; `None` at `>` or the
/// end. `pos` is left where the algorithm leaves it.
fn get_attribute(b: &[u8], pos: &mut usize) -> Option<(Vec<u8>, Vec<u8>)> {
    let n = b.len();
    while *pos < n && (space(b[*pos]) || b[*pos] == b'/') { *pos += 1; }
    if *pos >= n || b[*pos] == b'>' { return None; }
    let mut name = Vec::new();
    let mut value = Vec::new();
    // The name.
    loop {
        if *pos >= n { return None; }
        let c = b[*pos];
        if c == b'=' && !name.is_empty() { *pos += 1; break; }
        if space(c) {
            while *pos < n && space(b[*pos]) { *pos += 1; }
            if *pos >= n { return None; }
            if b[*pos] != b'=' { return Some((name, value)); }
            *pos += 1;
            break;
        }
        if c == b'/' || c == b'>' { return Some((name, value)); }
        name.push(c.to_ascii_lowercase());
        *pos += 1;
    }
    // The value.
    while *pos < n && space(b[*pos]) { *pos += 1; }
    if *pos >= n { return None; }
    let c = b[*pos];
    if c == b'"' || c == b'\'' {
        *pos += 1;
        loop {
            if *pos >= n { return None; }
            if b[*pos] == c { *pos += 1; return Some((name, value)); }
            value.push(b[*pos].to_ascii_lowercase());
            *pos += 1;
        }
    }
    if c == b'>' { return Some((name, value)); }
    loop {
        if *pos >= n { return None; }
        let c = b[*pos];
        if space(c) || c == b'>' { return Some((name, value)); }
        value.push(c.to_ascii_lowercase());
        *pos += 1;
    }
}

/// "Prescan a byte stream to determine its encoding" (HTML, 13.2.3.2), over the first 1024 bytes.
fn prescan(bytes: &[u8]) -> Option<&'static Encoding> {
    let b = &bytes[..bytes.len().min(1024)];
    let n = b.len();
    let starts = |p: usize, s: &[u8]| b.len() >= p + s.len() && b[p..p + s.len()].eq_ignore_ascii_case(s);
    let mut pos = 0;
    while pos < n {
        if starts(pos, b"<!--") {
            // To the end of the first "-->" after "<!" (the dashes may be the opener's own).
            match b[pos + 2..].windows(3).position(|w| w == b"-->") {
                Some(i) => pos = pos + 2 + i + 2,
                None => return None,
            }
        } else if starts(pos, b"<meta") && pos + 5 < n && (space(b[pos + 5]) || b[pos + 5] == b'/') {
            pos += 5;
            let mut seen: Vec<Vec<u8>> = Vec::new();
            // charset: None while unset; Some(None) once a label was given that names no encoding.
            let (mut got_pragma, mut need_pragma, mut charset) = (false, None, None::<Option<&'static Encoding>>);
            while let Some((name, value)) = get_attribute(b, &mut pos) {
                if seen.contains(&name) { continue; }
                match name.as_slice() {
                    b"http-equiv" if value == b"content-type" => got_pragma = true,
                    b"content" if charset.is_none() => {
                        if let Some(e) = charset_in_content(&value) {
                            charset = Some(Some(e));
                            need_pragma = Some(true);
                        }
                    }
                    b"charset" if charset.is_none() => {
                        charset = Some(meta_encoding(&value));
                        need_pragma = Some(false);
                    }
                    _ => {}
                }
                seen.push(name);
            }
            match (need_pragma, charset) {
                (Some(true), Some(Some(e))) if got_pragma => return Some(e),
                (Some(false), Some(Some(e))) => return Some(e),
                _ => {}
            }
        } else if b[pos] == b'<' && pos + 1 < n
            && (b[pos + 1].is_ascii_alphabetic() || (b[pos + 1] == b'/' && pos + 2 < n && b[pos + 2].is_ascii_alphabetic()))
        {
            while pos < n && !space(b[pos]) && b[pos] != b'>' { pos += 1; }
            while get_attribute(b, &mut pos).is_some() {}
        } else if starts(pos, b"<!") || starts(pos, b"</") || starts(pos, b"<?") {
            match b[pos..].iter().position(|&c| c == b'>') {
                Some(i) => pos += i,
                None => return None,
            }
        }
        pos += 1;
    }
    None
}

/// The document's encoding as a browser decides it, and its text: a byte-order mark first, then the
/// transport's charset, then the `<meta>` prescan, then UTF-8. `true` when bytes were not valid in
/// it (they became U+FFFD).
fn decode<'a>(bytes: &'a [u8], charset: Option<&str>) -> (&'static Encoding, Cow<'a, str>, bool) {
    let (enc, skip) = match Encoding::for_bom(bytes) {
        Some((e, n)) => (e, n),
        None => (charset.and_then(|c| Encoding::for_label(c.as_bytes())).or_else(|| prescan(bytes)).unwrap_or(UTF_8), 0),
    };
    let (text, malformed) = enc.decode_without_bom_handling(&bytes[skip..]);
    (enc, text, malformed)
}

// ── The tree ──

enum Data {
    Document,
    /// A template's contents, with the template it belongs to (for the depth).
    Fragment { host: RefCell<Weak<Node>> },
    Doctype { name: StrTendril, public: StrTendril, system: StrTendril },
    Text { text: RefCell<StrTendril> },
    Comment { text: StrTendril },
    Element { name: QualName, attrs: RefCell<Vec<Attribute>>, contents: Option<Rc<Node>>, aip: bool, line: u32 },
}

struct Node { parent: RefCell<Weak<Node>>, children: RefCell<Vec<Rc<Node>>>, data: Data }

type Handle = Rc<Node>;

fn node(data: Data) -> Handle { Rc::new(Node { parent: RefCell::new(Weak::new()), children: RefCell::new(Vec::new()), data }) }

impl Node {
    fn parent(&self) -> Option<Handle> { self.parent.borrow().upgrade() }
    /// The parent, or for template contents the template: what nesting depth counts through.
    fn up(&self) -> Option<Handle> {
        match &self.data {
            Data::Fragment { host } => host.borrow().upgrade(),
            _ => self.parent(),
        }
    }
}

/// Detach a node from its parent, if it has one.
fn detach(n: &Handle) {
    if let Some(p) = n.parent() {
        p.children.borrow_mut().retain(|c| !Rc::ptr_eq(c, n));
    }
    *n.parent.borrow_mut() = Weak::new();
}

struct Sink {
    document: Handle,
    // On a descent the next parent is the node just appended. Carry its depth
    // across that edge, discarding it whenever the tree builder moves nodes.
    last: Cell<(Weak<Node>, usize)>,
    line: Cell<u32>,
    errors: RefCell<Vec<(u32, Cow<'static, str>)>>,
    error_count: Cell<usize>,
    quirks: Cell<QuirksMode>,
}

impl Sink {
    fn new() -> Self {
        Sink { document: node(Data::Document), last: Cell::default(), line: Cell::new(1), errors: RefCell::new(Vec::new()), error_count: Cell::new(0), quirks: Cell::new(QuirksMode::NoQuirks) }
    }

    /// Where a child of `parent` goes: `parent` itself, or, when that is already `MAX_DEPTH` deep,
    /// its ancestor one level above the limit, so the child lands at the limit.
    /// Also return the depth the child will have.
    fn capped(&self, parent: &Handle) -> (Handle, usize) {
        // The parent's depth below its root (the document, or a node not attached yet).
        let (last, mut depth) = self.last.take();
        if last.as_ptr() != Rc::as_ptr(parent) {
            depth = 0;
            let mut n = parent.clone();
            while let Some(up) = n.up() { depth += 1; n = up; }
        }
        if depth < MAX_DEPTH { return (parent.clone(), depth + 1); }
        // The ancestor at depth MAX_DEPTH - 1: the child then lands at MAX_DEPTH.
        let mut n = parent.clone();
        for _ in 0..depth - (MAX_DEPTH - 1) {
            match n.up() { Some(up) => n = up, None => break }
        }
        (n, MAX_DEPTH)
    }

    fn append_text(parent: &Handle, text: StrTendril) {
        let mut kids = parent.children.borrow_mut();
        if let Some(last) = kids.last()
            && let Data::Text { text: t } = &last.data
        {
            t.borrow_mut().push_tendril(&text);
            return;
        }
        let t = node(Data::Text { text: RefCell::new(text) });
        *t.parent.borrow_mut() = Rc::downgrade(parent);
        kids.push(t);
    }

    fn append_node(parent: &Handle, child: Handle) {
        detach(&child);
        *child.parent.borrow_mut() = Rc::downgrade(parent);
        parent.children.borrow_mut().push(child);
    }
}

impl TreeSink for Sink {
    type Handle = Handle;
    type Output = Self;
    type ElemName<'a> = ExpandedName<'a>;

    fn finish(self) -> Self { self }

    fn parse_error(&self, msg: Cow<'static, str>) {
        self.error_count.set(self.error_count.get() + 1);
        let mut errors = self.errors.borrow_mut();
        if errors.len() < MAX_ERRORS { errors.push((self.line.get(), msg)); }
    }

    fn get_document(&self) -> Handle { self.document.clone() }

    fn elem_name<'a>(&'a self, target: &'a Handle) -> ExpandedName<'a> {
        match &target.data {
            Data::Element { name, .. } => name.expanded(),
            _ => unreachable!("html5ever asks names of elements only"),
        }
    }

    fn create_element(&self, name: QualName, attrs: Vec<Attribute>, flags: ElementFlags) -> Handle {
        let contents = flags.template.then(|| node(Data::Fragment { host: RefCell::new(Weak::new()) }));
        let el = node(Data::Element { name, attrs: RefCell::new(attrs), contents: contents.clone(), aip: flags.mathml_annotation_xml_integration_point, line: self.line.get() });
        if let Some(c) = contents
            && let Data::Fragment { host } = &c.data
        {
            *host.borrow_mut() = Rc::downgrade(&el);
        }
        el
    }

    fn create_comment(&self, text: StrTendril) -> Handle { node(Data::Comment { text }) }

    /// HTML has no processing instructions; html5ever never asks for one. Kept as a comment.
    fn create_pi(&self, target: StrTendril, data: StrTendril) -> Handle {
        node(Data::Comment { text: StrTendril::from(format!("?{target} {data}")) })
    }

    fn append(&self, parent: &Handle, child: NodeOrText<Handle>) {
        let (parent, depth) = self.capped(parent);
        match child {
            NodeOrText::AppendNode(n) => {
                self.last.set((Rc::downgrade(&n), depth));
                Self::append_node(&parent, n);
            }
            NodeOrText::AppendText(t) => Self::append_text(&parent, t),
        }
    }

    fn append_based_on_parent_node(&self, element: &Handle, prev_element: &Handle, child: NodeOrText<Handle>) {
        if element.parent().is_some() { self.append_before_sibling(element, child) } else { self.append(prev_element, child) }
    }

    fn append_doctype_to_document(&self, name: StrTendril, public: StrTendril, system: StrTendril) {
        Self::append_node(&self.document, node(Data::Doctype { name, public, system }));
    }

    fn get_template_contents(&self, target: &Handle) -> Handle {
        match &target.data {
            Data::Element { contents: Some(c), .. } => c.clone(),
            _ => unreachable!("html5ever asks template contents of templates only"),
        }
    }

    fn same_node(&self, x: &Handle, y: &Handle) -> bool { Rc::ptr_eq(x, y) }

    fn set_quirks_mode(&self, mode: QuirksMode) { self.quirks.set(mode) }

    fn append_before_sibling(&self, sibling: &Handle, new_node: NodeOrText<Handle>) {
        self.last.take();
        let Some(parent) = sibling.parent() else { return };
        let mut kids = parent.children.borrow_mut();
        let Some(i) = kids.iter().position(|c| Rc::ptr_eq(c, sibling)) else { return };
        match new_node {
            NodeOrText::AppendText(text) => {
                if i > 0
                    && let Data::Text { text: t } = &kids[i - 1].data
                {
                    t.borrow_mut().push_tendril(&text);
                    return;
                }
                let t = node(Data::Text { text: RefCell::new(text) });
                *t.parent.borrow_mut() = Rc::downgrade(&parent);
                kids.insert(i, t);
            }
            NodeOrText::AppendNode(n) => {
                drop(kids);
                detach(&n);
                let mut kids = parent.children.borrow_mut();
                let i = kids.iter().position(|c| Rc::ptr_eq(c, sibling)).unwrap_or(kids.len());
                *n.parent.borrow_mut() = Rc::downgrade(&parent);
                kids.insert(i, n);
            }
        }
    }

    fn add_attrs_if_missing(&self, target: &Handle, attrs: Vec<Attribute>) {
        if let Data::Element { attrs: existing, .. } = &target.data {
            let mut existing = existing.borrow_mut();
            for a in attrs {
                if !existing.iter().any(|e| e.name == a.name) { existing.push(a); }
            }
        }
    }

    fn remove_from_parent(&self, target: &Handle) {
        self.last.take();
        detach(target);
    }

    fn reparent_children(&self, node: &Handle, new_parent: &Handle) {
        self.last.take();
        let moved: Vec<Handle> = std::mem::take(&mut *node.children.borrow_mut());
        let mut kids = new_parent.children.borrow_mut();
        for c in moved {
            *c.parent.borrow_mut() = Rc::downgrade(new_parent);
            kids.push(c);
        }
    }

    fn is_mathml_annotation_xml_integration_point(&self, handle: &Handle) -> bool {
        matches!(&handle.data, Data::Element { aip: true, .. })
    }

    fn set_current_line(&self, line: u64) { self.line.set(u32::try_from(line).unwrap_or(u32::MAX)) }

    /// A declarative shadow root stays a template: lfm reads what the page wrote.
    fn allow_declarative_shadow_roots(&self, _intended_parent: &Handle) -> bool { false }
}

// ── The stream ──

/// HTML elements whose text the HTML serializer prints as it is (HTML, 13.3, with scripting on).
fn raw_parent(name: &QualName) -> bool {
    name.ns == ns!(html)
        && matches!(name.local, local_name!("script") | local_name!("style") | local_name!("xmp") | local_name!("iframe")
            | local_name!("noembed") | local_name!("noframes") | local_name!("plaintext") | local_name!("noscript"))
}

fn put_str(out: &mut Vec<u8>, s: &str) {
    out.extend_from_slice(&(s.len() as u32).to_le_bytes());
    out.extend_from_slice(s.as_bytes());
}

/// A name as written: `xlink:href`; an empty prefix is none (the parser gives `xmlns` on <svg> one).
fn qualified(n: &QualName) -> Cow<'_, str> {
    match &n.prefix {
        Some(p) if !p.is_empty() => Cow::Owned(format!("{p}:{}", n.local)),
        _ => Cow::Borrowed(&n.local),
    }
}

/// The tree in pre-order, without recursion: a stack of what is still to be written.
fn stream(document: &Handle) -> (Vec<u8>, usize) {
    enum Step { Open(Handle, bool), Close }
    let mut out = Vec::new();
    let mut elements = 0;
    let mut stack: Vec<Step> = document.children.borrow().iter().rev().map(|c| Step::Open(c.clone(), false)).collect();
    while let Some(step) = stack.pop() {
        let (n, raw) = match step {
            Step::Close => { out.push(2); continue; }
            Step::Open(n, raw) => (n, raw),
        };
        match &n.data {
            Data::Element { name, attrs, contents, line, .. } => {
                elements += 1;
                out.push(1);
                out.push(if name.ns == ns!(html) { 0 } else if name.ns == ns!(svg) { 1 } else if name.ns == ns!(mathml) { 2 } else { 3 });
                out.extend_from_slice(&line.to_le_bytes());
                put_str(&mut out, &name.local);
                let attrs = attrs.borrow();
                out.extend_from_slice(&(attrs.len() as u32).to_le_bytes());
                for a in attrs.iter() {
                    put_str(&mut out, &qualified(&a.name));
                    put_str(&mut out, &a.value);
                }
                stack.push(Step::Close);
                let source = contents.as_ref().unwrap_or(&n);
                let raw = raw_parent(name);
                for c in source.children.borrow().iter().rev() { stack.push(Step::Open(c.clone(), raw)); }
            }
            Data::Text { text } => {
                out.push(if raw { 4 } else { 3 });
                put_str(&mut out, &text.borrow());
            }
            Data::Comment { text } => { out.push(5); put_str(&mut out, text); }
            Data::Doctype { name, public, system } => {
                out.push(6);
                put_str(&mut out, name);
                put_str(&mut out, public);
                put_str(&mut out, system);
            }
            Data::Document | Data::Fragment { .. } => {}
        }
    }
    (out, elements)
}

// ── The engine ──

#[derive(Deserialize)]
struct DocIn { code_blob: Blob, charset: Option<String> }

#[derive(Deserialize)]
pub struct Request { docs: Vec<DocIn> }

#[derive(Serialize)]
struct ParseError { line: u32, message: String }

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    #[serde(skip)]
    tree: Vec<u8>,
    tree_blob: Blob,
    elements: usize,
    encoding: String,
    malformed: bool,
    quirks: &'static str,
    errors: Vec<ParseError>,
    error_count: usize,
}

fn one(bytes: &[u8], charset: Option<&str>) -> DocOut {
    if bytes.len() > MAX_BYTES {
        return DocOut { error: Some(format!("the document is {} MiB, over lfm's limit of {} MiB", bytes.len() >> 20, MAX_BYTES >> 20)), ..Default::default() };
    }
    let (enc, text, malformed) = decode(bytes, charset);
    let sink = parse_document(Sink::new(), ParseOpts::default()).one(StrTendril::from(&*text));
    let (tree, elements) = stream(&sink.document);
    let quirks = match sink.quirks.get() { QuirksMode::NoQuirks => "no", QuirksMode::LimitedQuirks => "limited", QuirksMode::Quirks => "quirks" };
    let errors = sink.errors.take().into_iter().map(|(line, m)| ParseError { line, message: m.into_owned() }).collect();
    DocOut { error: None, tree, tree_blob: [0, 0], elements, encoding: enc.name().to_string(), malformed, quirks, errors, error_count: sink.error_count.get() }
}

#[derive(Serialize)]
struct Response { docs: Vec<DocOut> }

pub fn parse(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let docs = req.docs.iter().map(|d| Ok((frame.blob(d.code_blob)?, d.charset.as_deref()))).collect::<Result<Vec<_>, String>>()?;
    let mut out = par_map(&docs, |(b, c)| one(b, *c), |_, m| DocOut { error: Some(format!("the parser failed on this document: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out { d.tree_blob = w.place(d.tree.len()); }
    let response = Response { docs: out };
    w.finish(&response, response.docs.iter().map(|d| d.tree.as_slice()))
}

#[cfg(test)]
mod tests;

//! The style model (design 6.5, section 13): every page styled by Blitz's Stylo cascade and laid out
//! by Taffy, at each viewport in light and dark, and every element's resolved values (what
//! `getComputedStyle` answers) for the properties the checks read, with its layout box.
//!
//! The site's files (stylesheets, fonts) travel once per call, shared by every page. Fonts are the
//! page's own and one bundled fallback; system fonts are never loaded, so the answer
//! depends only on the project. Pages are styled in parallel, one document each, reused across its
//! variants.
//!
//! A document's answer, little-endian u32 unless said otherwise:
//! - element count E, variant count V, property count P;
//! - the string table: count S, then each string as a u32 length and UTF-8 bytes;
//! - E name ids (each element's local name, in the string table);
//! - the row table: count R, then R rows of P string ids (one value per property);
//! - V × E row ids (`u32::MAX`: not rendered in that variant: `display: none` or inside it, or
//!   template content);
//! - V × E boxes of four f32: x, y, width, height of the border box, in CSS pixels from the page's
//!   top left.
//!
//! Elements are in document order, a template's contents in its place, as lfm's own trees have them.
use crate::util::{par_map, Blob, Frame, Writer};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::{NetHandler, NetProvider, Request as NetRequest};
use blitz_traits::shell::{ColorScheme, Viewport};
use parley::fontique::{Blob as FontBlob, Collection, CollectionOptions, SourceCache};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, OnceLock};
use style::properties::{LonghandId, PropertyDeclarationId, PropertyId};

/// The face for every family a page does not ship: deterministic, the same on every machine.
static FALLBACK: &[u8] = include_bytes!("../assets/fallback.ttf");

#[derive(Deserialize)]
struct FileIn { url: String, data_blob: Blob }

#[derive(Deserialize)]
struct DocIn { html_blob: Blob, base: String }

#[derive(Deserialize)]
pub struct Request { props: Vec<String>, viewports: Vec<[u32; 2]>, files: Vec<FileIn>, docs: Vec<DocIn> }

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    #[serde(skip)]
    data: Vec<u8>,
    styles_blob: Blob,
    elements: usize,
}

#[derive(Serialize)]
struct Response { docs: Vec<DocOut>, variants: usize }

/// The compiler's files for one page, served to Blitz from memory: nothing is fetched.
struct MemNet {
    files: HashMap<String, bytes::Bytes>,
    /// Some file names the colour scheme (see `names_scheme`).
    scheme: bool,
}

impl NetProvider for MemNet {
    fn fetch(&self, _doc: usize, req: NetRequest, h: Box<dyn NetHandler>) {
        let url = req.url.to_string();
        match self.files.get(&url) {
            Some(b) => h.bytes(url, b.clone()),
            None => h.error(url, "not part of the build".into()),
        }
    }
}

/// Properties Servo's Stylo keeps behind preferences that every browser has on: the design rules
/// read them (glass, gradient text, masks). Set once, before the first document.
fn prefs() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        stylo_static_prefs::set_pref!("layout.css.backdrop-filter.enabled", true);
        stylo_static_prefs::set_pref!("layout.css.webkit-text-fill-color.enabled", true);
        stylo_static_prefs::set_pref!("layout.css.masking.enabled", true);
    });
}

/// One font context for every document: the fallback registered once, never system fonts.
fn font_context() -> parley::FontContext {
    static CX: OnceLock<parley::FontContext> = OnceLock::new();
    CX.get_or_init(|| {
        let mut cx = parley::FontContext {
            source_cache: SourceCache::new_shared(),
            collection: Collection::new(CollectionOptions { shared: true, system_fonts: false }),
        };
        cx.collection.register_fonts(FontBlob::new(Arc::new(FALLBACK.to_vec())), None);
        cx
    })
    .clone()
}

/// Strings and rows, each stored once.
#[derive(Default)]
struct Interner { strings: Vec<String>, ids: HashMap<String, u32>, rows: Vec<Vec<u32>>, row_ids: HashMap<Vec<u32>, u32> }

impl Interner {
    fn string(&mut self, s: String) -> u32 {
        if let Some(&i) = self.ids.get(&s) { return i; }
        let i = self.strings.len() as u32;
        self.ids.insert(s.clone(), i);
        self.strings.push(s);
        i
    }
    fn row(&mut self, r: Vec<u32>) -> u32 {
        if let Some(&i) = self.row_ids.get(&r) { return i; }
        let i = self.rows.len() as u32;
        self.row_ids.insert(r.clone(), i);
        self.rows.push(r);
        i
    }
}

/// Every element in document order, template contents in their template's place.
fn elements(doc: &BaseDocument) -> Vec<NodeId> {
    let mut out = Vec::new();
    let mut stack = vec![doc.root_node().id];
    // Children are pushed in reverse, so they come off the stack in order.
    while let Some(id) = stack.pop() {
        let Some(node) = doc.get_node(id) else { continue };
        let mut kids: Vec<NodeId> = node.children.iter().copied().collect();
        if let Some(el) = node.element_data() {
            out.push(id);
            if let Some(t) = el.template_contents
                && let Some(frag) = doc.get_node(t)
            {
                kids.extend(frag.children.iter().copied());
            }
        }
        stack.extend(kids.into_iter().rev());
    }
    out
}

/// What a row's values depend on: the addresses of the style structs holding the properties read.
fn key(s: &style::properties::ComputedValues) -> [usize; 10] {
    fn at<T>(r: &T) -> usize { r as *const T as usize }
    [
        at(s.get_box()), at(s.get_inherited_box()), at(s.get_effects()), at(s.get_position()),
        at(s.get_inherited_text()), at(s.get_background()), at(s.get_font()), at(s.get_border()),
        at(s.get_svg()), at(s.get_ui()),
    ]
}

/// A node's border box origin from the page's top left: its offset in its containing block plus
/// that block's origin, each block's computed once per variant.
fn origin(doc: &BaseDocument, id: NodeId, memo: &mut HashMap<NodeId, (f32, f32)>) -> (f32, f32) {
    if let Some(&p) = memo.get(&id) { return p; }
    let Some(node) = doc.get_node(id) else { return (0.0, 0.0) };
    let loc = node.final_layout().location;
    let scroll = node.scroll_offset();
    let (bx, by) = match node.containing_block() { Some(cb) => origin(doc, cb, memo), None => (0.0, 0.0) };
    let p = (bx + loc.x - scroll.x as f32, by + loc.y - scroll.y as f32);
    memo.insert(id, p);
    p
}

/// Whether anything can make dark mode differ: a page or stylesheet that never names the colour
/// scheme renders the same in dark as in light, as browsers do.
fn names_scheme(text: &[u8]) -> bool {
    let has = |n: &[u8]| text.windows(n.len()).any(|w| w.eq_ignore_ascii_case(n));
    has(b"color-scheme") || has(b"light-dark")
}

fn one(d: &(String, String), net: &Arc<MemNet>, props: &[LonghandId], viewports: &[[u32; 2]]) -> DocOut {
    let (html, base) = d;
    let scheme = net.scheme;
    let net = net.clone();
    let mut doc = HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.clone()),
        net_provider: Some(net as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(viewports[0][0], viewports[0][1], 1.0, ColorScheme::Light)),
        ..Default::default()
    });
    doc.handle_messages();
    let ids = elements(&doc);
    let mut t = Interner::default();
    let names: Vec<u32> = ids.iter().map(|&id| {
        let name = doc.get_node(id).and_then(|n| n.element_data()).map(|e| e.name.local.to_string()).unwrap_or_default();
        t.string(name)
    }).collect();
    let mut rows = Vec::new();
    let mut boxes = Vec::new();
    // Rows by the style structs that hold the values read: Stylo shares a struct among elements
    // styled alike and keeps it across restyles that do not change it, so each distinct style is
    // serialised once per page, not once per element and variant.
    // Each entry keeps its style alive, so no struct it names is freed and its address reused.
    let mut seen: HashMap<[usize; 10], (u32, style::servo_arc::Arc<style::properties::ComputedValues>)> = HashMap::new();
    let dark = scheme || names_scheme(html.as_bytes());
    for scheme in [ColorScheme::Light, ColorScheme::Dark] {
        if scheme == ColorScheme::Dark && !dark {
            // Dark is light: the same rows and boxes, without styling again.
            rows.extend_from_within(..);
            boxes.extend_from_within(..);
            break;
        }
        for &[w, h] in viewports {
            doc.set_viewport(Viewport::new(w, h, 1.0, scheme));
            doc.resolve(0.0);
            let mut memo = HashMap::with_capacity(ids.len());
            for &id in &ids {
                let node = doc.get_node(id).expect("an element of this document");
                // No box: inside `display: none` (unstyled), or `display: none` itself.
                let Some(styles) = node.primary_styles().filter(|s| !s.get_box().display.is_none()) else {
                    rows.push(u32::MAX);
                    boxes.extend([0f32; 4]);
                    continue;
                };
                let row = match seen.get(&key(&styles)) {
                    Some(&(r, _)) => r,
                    None => {
                        let values: Vec<u32> = props.iter()
                            .map(|&p| t.string(styles.computed_value_to_string(PropertyDeclarationId::Longhand(p))))
                            .collect();
                        let r = t.row(values);
                        seen.insert(key(&styles), (r, (*styles).clone()));
                        r
                    }
                };
                drop(styles);
                rows.push(row);
                let (x, y) = origin(&doc, id, &mut memo);
                let size = node.final_layout().size;
                boxes.extend([x, y, size.width, size.height]);
            }
        }
    }
    let mut out = Vec::with_capacity(64 + 4 * (rows.len() * 5 + t.rows.len() * props.len()));
    let u32s = |o: &mut Vec<u8>, v: u32| o.extend_from_slice(&v.to_le_bytes());
    u32s(&mut out, ids.len() as u32);
    u32s(&mut out, (2 * viewports.len()) as u32);
    u32s(&mut out, props.len() as u32);
    u32s(&mut out, t.strings.len() as u32);
    for s in &t.strings { u32s(&mut out, s.len() as u32); out.extend_from_slice(s.as_bytes()); }
    for n in names { u32s(&mut out, n); }
    u32s(&mut out, t.rows.len() as u32);
    for r in &t.rows { for &v in r { u32s(&mut out, v); } }
    for r in rows { u32s(&mut out, r); }
    for b in boxes { out.extend_from_slice(&b.to_le_bytes()); }
    DocOut { elements: ids.len(), data: out, ..Default::default() }
}

pub fn compute(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    if req.viewports.is_empty() { return Err("no viewport to style at".into()); }
    prefs();
    let props = req.props.iter().map(|p| {
        PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id())
            .ok_or_else(|| format!("unknown CSS longhand property {p}"))
    }).collect::<Result<Vec<_>, String>>()?;
    // The site's stylesheets and fonts, once for every page.
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<HashMap<_, _>, String>>()?;
    let scheme = files.values().any(|f| names_scheme(f));
    let net = Arc::new(MemNet { files, scheme });
    let docs = req.docs.iter().map(|d| Ok((frame.text(d.html_blob)?.to_string(), d.base.clone())))
        .collect::<Result<Vec<_>, String>>()?;
    let mut out = par_map(&docs, |d| one(d, &net, &props, &req.viewports),
        |_, m| DocOut { error: Some(format!("styling failed on this page: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out { d.styles_blob = w.place(d.data.len()); }
    let response = Response { docs: out, variants: 2 * req.viewports.len() };
    w.finish(&response, response.docs.iter().map(|d| d.data.as_slice()))
}


#[cfg(test)]
mod tests {
    #[test]
    fn every_property_the_rules_read_is_known_with_the_prefs_on() {
        super::prefs();
        for p in ["backdrop-filter", "-webkit-text-fill-color", "mask-image", "filter", "background-clip"] {
            assert!(blitz_dom::css_property_is_supported(p), "{p}");
        }
    }
}

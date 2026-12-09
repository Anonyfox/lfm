//! Critical CSS (design 6.5, tier 2): the rules a page's first screen needs, split from a
//! render-blocking stylesheet so the first screen paints without waiting for the whole file.
//!
//! Part of the style model (style.rs), which lays each page out with its full stylesheets at every
//! viewport anyway: in each light viewport it records what the first screen shows, with every
//! element around it (inherited values), and that set is what the critical rules must style. A
//! style rule stays when one of its selectors, dynamic pseudo-classes and pseudo-elements taken
//! off, matches an element of that set (Stylo's own matching, through Blitz). Font faces,
//! registered properties, layer and namespace statements stay; keyframes stay when a kept rule
//! names them; conditional rules keep the children that stay.
//!
//! The split is verified: the page is laid out again with only the critical rules, and every
//! element a first screen shows must have the same box and paint the same values. Otherwise the
//! stylesheet keeps blocking and the answer names the first difference. Fonts are the page's own
//! and nothing is asynchronous, so the answer is the same on every run.

use crate::style::{elements, font_context, settle_containers, MemNet};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};
use lightningcss::rules::CssRule;
use lightningcss::stylesheet::{ParserOptions, PrinterOptions, StyleSheet};
use lightningcss::traits::ToCss;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use style::properties::{LonghandId, PropertyDeclarationId, PropertyId};

/// What became of a page's blocking stylesheets.
pub(crate) enum Answer {
    /// The critical rules of all of them, in their order.
    Split(String),
    /// Why they keep blocking: the split changed the first screen, or gained nothing.
    Kept(String),
    Failed(String),
}

/// What the comparison reads of an element: everything that changes how it paints.
const PAINTED_NAMES: &[&str] = &[
    "display", "visibility", "opacity", "color", "background-color", "background-image", "background-position-x",
    "background-position-y", "background-size", "background-repeat", "border-top-width", "border-right-width",
    "border-bottom-width", "border-left-width", "border-top-color", "border-right-color", "border-bottom-color",
    "border-left-color", "border-top-style", "border-right-style", "border-bottom-style", "border-left-style",
    "border-top-left-radius", "border-top-right-radius", "border-bottom-left-radius", "border-bottom-right-radius",
    "box-shadow", "text-shadow", "font-family", "font-size", "font-weight", "font-style", "line-height",
    "letter-spacing", "text-transform", "text-decoration-line", "text-decoration-color", "text-align", "transform",
    "filter", "outline-width", "outline-style", "outline-color", "list-style-type", "object-fit", "z-index",
    "clip-path", "mask-image", "mix-blend-mode", "backdrop-filter", "content",
];

/// The painted properties as Stylo's longhands.
pub(crate) fn painted() -> Vec<LonghandId> {
    PAINTED_NAMES.iter()
        .filter_map(|p| PropertyId::parse_enabled_for_all_content(p).ok().and_then(|id| id.longhand_id()))
        .collect()
}

/// Pseudo-classes that depend on what the visitor does, and every pseudo-element: taken off a
/// selector before matching, so a rule for `a:hover` or `p::before` stays when `a` or `p` is shown.
const DYNAMIC: &[&str] = &[
    "hover", "focus", "focus-visible", "focus-within", "active", "visited", "target", "target-within",
    "before", "after", "first-line", "first-letter", "marker", "placeholder", "selection", "backdrop",
    "file-selector-button", "placeholder-shown", "user-invalid", "user-valid",
];

/// The selector without dynamic pseudo-classes and pseudo-elements (`::name`, `:name`, with any
/// arguments; vendor-prefixed ones too).
fn base_selector(sel: &str) -> String {
    let b = sel.as_bytes();
    let mut out = String::with_capacity(sel.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b':' {
            let start = i;
            let mut j = i + 1;
            if j < b.len() && b[j] == b':' { j += 1; }
            let name_start = j;
            while j < b.len() && (b[j].is_ascii_alphanumeric() || b[j] == b'-' || b[j] == b'_') { j += 1; }
            let name = &sel[name_start..j];
            let element = j > start + 1 && b[start + 1] == b':';
            let drop = element || name.starts_with("-webkit-") || name.starts_with("-moz-") || DYNAMIC.contains(&name.to_ascii_lowercase().as_str());
            // Arguments, balanced.
            let mut k = j;
            if k < b.len() && b[k] == b'(' {
                let mut depth = 0;
                while k < b.len() {
                    if b[k] == b'(' { depth += 1; } else if b[k] == b')' { depth -= 1; if depth == 0 { k += 1; break; } }
                    k += 1;
                }
            }
            if !drop { out.push_str(&sel[start..k]); }
            i = k;
        } else {
            let ch = sel[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    let t = out.trim();
    // Only a combinator or nothing left: the selector applied to everything.
    if t.is_empty() || t.ends_with(['>', '+', '~']) { "*".into() } else { t.to_string() }
}

/// A selector list split at its top-level commas.
fn selectors(list: &str) -> Vec<String> {
    let mut out = Vec::new();
    let (mut depth, mut start) = (0i32, 0usize);
    for (i, ch) in list.char_indices() {
        match ch {
            '(' | '[' => depth += 1,
            ')' | ']' => depth -= 1,
            ',' if depth == 0 => { out.push(list[start..i].trim().to_string()); start = i + 1; }
            _ => {}
        }
    }
    out.push(list[start..].trim().to_string());
    out
}

struct Matcher<'a> {
    doc: &'a BaseDocument,
    shown: &'a HashSet<NodeId>,
    cache: HashMap<String, bool>,
}

impl Matcher<'_> {
    /// One of the selectors matches a shown element; a selector the engine cannot parse counts as
    /// matching, so nothing it might need is dropped.
    fn any(&mut self, list: &str) -> bool {
        selectors(list).into_iter().any(|s| {
            let base = base_selector(&s);
            if let Some(&m) = self.cache.get(&base) { return m; }
            let m = match self.doc.query_selector_all(&base) {
                Ok(nodes) => nodes.iter().any(|n| self.shown.contains(n)),
                Err(_) => true,
            };
            self.cache.insert(base, m);
            m
        })
    }
}

fn print(rule: &CssRule) -> Option<String> {
    rule.to_css_string(PrinterOptions { minify: true, ..Default::default() }).ok()
}

/// The rules of `list` the shown elements need, printed; keyframes are decided afterwards.
fn keep(list: &[CssRule], m: &mut Matcher, out: &mut String, keyframes: &mut Vec<(String, String)>) {
    for rule in list {
        match rule {
            CssRule::Style(r) => {
                let sel = r.selectors.to_css_string(PrinterOptions::default()).unwrap_or_default();
                if m.any(&sel) { if let Some(s) = print(rule) { out.push_str(&s); } }
            }
            CssRule::Media(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::Media(x) = c { x.rules.0 = rules; }),
            CssRule::Supports(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::Supports(x) = c { x.rules.0 = rules; }),
            CssRule::LayerBlock(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::LayerBlock(x) = c { x.rules.0 = rules; }),
            CssRule::Container(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::Container(x) = c { x.rules.0 = rules; }),
            CssRule::Scope(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::Scope(x) = c { x.rules.0 = rules; }),
            CssRule::StartingStyle(r) => wrap(rule, &r.rules.0, m, out, keyframes, |c, rules| if let CssRule::StartingStyle(x) = c { x.rules.0 = rules; }),
            CssRule::Keyframes(k) => {
                let name = match &k.name {
                    lightningcss::rules::keyframes::KeyframesName::Ident(id) => id.0.to_string(),
                    lightningcss::rules::keyframes::KeyframesName::Custom(s) => s.to_string(),
                };
                if let Some(s) = print(rule) { keyframes.push((name, s)); }
            }
            CssRule::Ignored => {}
            // Font faces, registered properties, layer and namespace statements, imports, counter
            // styles and the rest: small, and needed wherever they apply.
            _ => if let Some(s) = print(rule) { out.push_str(&s); },
        }
    }
}

/// A conditional rule with only the children that stay; nothing when none does.
fn wrap<'i>(rule: &CssRule<'i>, children: &[CssRule<'i>], m: &mut Matcher, out: &mut String, keyframes: &mut Vec<(String, String)>, set: impl Fn(&mut CssRule<'i>, Vec<CssRule<'i>>)) {
    let mut inner = String::new();
    let kept: Vec<CssRule<'i>> = children.iter().filter(|c| {
        let mut s = String::new();
        keep(std::slice::from_ref(*c), m, &mut s, keyframes);
        inner.push_str(&s);
        !s.is_empty()
    }).cloned().collect();
    if inner.is_empty() { return; }
    // Children that are themselves conditional keep only what stays: print them filtered.
    let mut filtered = rule.clone();
    set(&mut filtered, kept);
    match print(&filtered) {
        Some(s) => {
            // The wrapper with filtered children printed as kept; nested conditionals inside were
            // filtered when printed above, so take the wrapper's prelude and the filtered body.
            match s.find('{') {
                Some(k) => { out.push_str(&s[..=k]); out.push_str(&inner); out.push('}'); }
                None => out.push_str(&s),
            }
        }
        None => {}
    }
}

/// The critical rules of `css` for the shown elements.
fn critical(css: &str, doc: &BaseDocument, shown: &HashSet<NodeId>) -> Result<String, String> {
    let sheet = StyleSheet::parse(css, ParserOptions::default()).map_err(|e| e.to_string())?;
    let mut m = Matcher { doc, shown, cache: HashMap::new() };
    let mut out = String::new();
    let mut keyframes = Vec::new();
    keep(&sheet.rules.0, &mut m, &mut out, &mut keyframes);
    for (name, s) in keyframes {
        if out.contains(name.as_str()) { out.push_str(&s); }
    }
    Ok(out)
}

/// An element's box as the first screen shows it (clipped to the viewport) and the values it paints
/// with, in one viewport.
pub(crate) type Seen = ([f64; 4], Vec<String>);

/// What the first screen of a document laid out at `w`×`h` shows, with every element around it, and
/// how each looks; by index in `ids`.
pub(crate) fn seen_at(doc: &BaseDocument, ids: &[NodeId], index: &HashMap<NodeId, u32>, w: u32, h: u32, props: &[LonghandId]) -> HashMap<usize, Seen> {
    let mut seen = HashMap::new();
    for &id in ids {
        let Some(node) = doc.get_node(id) else { continue };
        let Some(st) = node.primary_styles() else { continue };
        if st.get_box().display.is_none() { continue; }
        let Some(r) = doc.get_client_bounding_rect(id) else { continue };
        let on = r.x < w as f64 && r.x + r.width > 0.0 && r.y < h as f64 && r.y + r.height > 0.0 && (r.width > 0.0 || r.height > 0.0);
        if !on { continue; }
        // The element and every element around it.
        let mut cur = Some(id);
        while let Some(c) = cur {
            let Some(&kc) = index.get(&c) else { cur = doc.get_node(c).and_then(|n| n.parent); continue };
            let kc = kc as usize;
            if seen.contains_key(&kc) { break; }
            let Some(n) = doc.get_node(c) else { break };
            let values = n.primary_styles().map(|s| props.iter().map(|&p| s.computed_value_to_string(PropertyDeclarationId::Longhand(p))).collect()).unwrap_or_default();
            // What of the box the first screen shows: an element around the screen (the root,
            // a long section) may grow below it without the screen changing.
            let b = doc.get_client_bounding_rect(c).map(|r| {
                let (x0, y0) = (r.x.max(0.0), r.y.max(0.0));
                let (x1, y1) = ((r.x + r.width).min(w as f64), (r.y + r.height).min(h as f64));
                [x0, y0, (x1 - x0).max(0.0), (y1 - y0).max(0.0)]
            }).unwrap_or_default();
            seen.insert(kc, (b, values));
            cur = n.parent;
        }
    }
    seen
}

/// The page split for its first screens: `doc` is the page laid out with its full stylesheets, and
/// `shown_by` what each light viewport's first screen showed (from [`seen_at`]).
pub(crate) fn decide(html: &str, base: &str, net: &Arc<MemNet>, sheets: &[String], doc: &BaseDocument, ids: &[NodeId], shown_by: &[HashMap<usize, Seen>], viewports: &[[u32; 2]], props: &[LonghandId], split_any: bool) -> Answer {
    let mut fulls = Vec::with_capacity(sheets.len());
    for sheet in sheets {
        match net.files.get(sheet) {
            Some(f) => fulls.push(String::from_utf8_lossy(f).into_owned()),
            None => return Answer::Kept(format!("the stylesheet {sheet} did not load")),
        }
    }
    let shown: HashSet<NodeId> = shown_by.iter().flat_map(|m| m.keys().map(|&k| ids[k])).collect();
    // Each stylesheet's critical rules, in order: the cascade between them stays as it was.
    let mut parts = Vec::with_capacity(fulls.len());
    for full in &fulls {
        match critical(full, doc, &shown) {
            Ok(c) => parts.push(c),
            Err(e) => return Answer::Failed(format!("a stylesheet does not parse: {e}")),
        }
    }
    let total: usize = fulls.iter().map(String::len).sum();
    let css: String = parts.concat();
    // A build inlines nothing for that little gain; asked for the rules themselves, they are given.
    if !split_any && css.len() * 10 >= total * 9 {
        return Answer::Kept("the first screen needs nearly all of the stylesheets".into());
    }
    // The same page with only the critical rules where each stylesheet was.
    let mut files = net.files.clone();
    for (sheet, part) in sheets.iter().zip(&parts) {
        files.insert(sheet.clone(), bytes::Bytes::from(part.clone()));
    }
    let split = Arc::new(MemNet { files, paths: net.paths.clone(), sizes: net.sizes.clone(), scheme: net.scheme, reduce: net.reduce, gzipped: Default::default() });
    let [w0, h0] = viewports[0];
    let mut doc2 = HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.to_string()),
        net_provider: Some(split as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(w0, h0, 1.0, ColorScheme::Light)),
        ..Default::default()
    });
    doc2.handle_messages();
    let ids2 = elements(&doc2);
    if ids2.len() != ids.len() {
        return Answer::Kept("the page reads differently without its stylesheet".into());
    }
    let index2: HashMap<NodeId, u32> = ids2.iter().enumerate().map(|(k, &id)| (id, k as u32)).collect();
    for (v, before) in shown_by.iter().enumerate() {
        let [w, h] = viewports[v];
        doc2.set_viewport(Viewport::new(w, h, 1.0, ColorScheme::Light));
        doc2.resolve(0.0);
        settle_containers(&mut doc2, &ids2);
        let after = seen_at(&doc2, &ids2, &index2, w, h, props);
        // In document order, so the first difference named is the same on every run.
        let mut order: Vec<&usize> = before.keys().collect();
        order.sort_unstable();
        for k in order {
            let (b, values) = &before[k];
            let differs = match after.get(k) {
                None => Some("leaves the first screen".to_string()),
                Some((b2, v2)) => {
                    if b.iter().zip(b2).any(|(x, y)| (x - y).abs() > 0.5) {
                        Some(format!("moves from {:.0},{:.0} {:.0}×{:.0} to {:.0},{:.0} {:.0}×{:.0}", b[0], b[1], b[2], b[3], b2[0], b2[1], b2[2], b2[3]))
                    } else {
                        props.iter().zip(values.iter().zip(v2)).find(|(_, (x, y))| x != y)
                            .map(|(p, (x, y))| format!("paints {} as {y} instead of {x}", p.name()))
                    }
                }
            };
            if let Some(what) = differs {
                let name = doc.get_node(ids[*k]).and_then(|n| n.element_data()).map(|e| e.name.local.to_string()).unwrap_or_default();
                return Answer::Kept(format!("at {w}×{h} <{name}> (element {k}) {what} with only the critical rules"));
            }
        }
    }
    Answer::Split(css)
}

#[cfg(test)]
mod tests {
    use super::{base_selector, selectors};

    #[test]
    fn selectors_lose_what_depends_on_the_visitor() {
        assert_eq!(base_selector("a:hover"), "a");
        assert_eq!(base_selector(".card:focus-within .x::before"), ".card .x");
        assert_eq!(base_selector("input::-webkit-input-placeholder"), "input");
        assert_eq!(base_selector("::selection"), "*");
        assert_eq!(base_selector("li:nth-child(2n+1):not(.x)"), "li:nth-child(2n+1):not(.x)");
        assert_eq!(base_selector("p:first-letter"), "p");
        assert_eq!(selectors("a, b:is(c, d), [x=\"1,2\"]"), vec!["a", "b:is(c, d)", "[x=\"1,2\"]"]);
    }
}

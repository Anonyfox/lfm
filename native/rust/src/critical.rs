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

use crate::style::{elements, font_context, MemNet};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};
use lightningcss::rules::CssRule;
use lightningcss::stylesheet::{ParserOptions, PrinterOptions, StyleSheet};
use lightningcss::traits::ToCss;
use crate::util::{FastMap as HashMap, FastSet as HashSet};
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

/// What the rightmost compound of a selector requires of the element it matches: its tag and the
/// classes and ids named outside any parentheses or brackets, lowercased (so quirks mode, where
/// they match without case, is covered too). `None` when it cannot tell (escapes, namespaces):
/// then nothing is ruled out.
fn requires(sel: &str) -> Option<(Option<String>, Vec<String>, Vec<String>)> {
    if sel.contains(['\\', '|', '"', '\'']) { return None; }
    let b = sel.as_bytes();
    // The start of the rightmost compound: after the last combinator outside brackets.
    let (mut depth, mut start) = (0i32, 0usize);
    for (i, &c) in b.iter().enumerate() {
        match c {
            b'(' | b'[' => depth += 1,
            b')' | b']' => depth -= 1,
            b' ' | b'\t' | b'\n' | b'>' | b'+' | b'~' if depth == 0 => start = i + 1,
            _ => {}
        }
    }
    let c = &sel[start..];
    let ident = |s: &str| s.bytes().take_while(|&ch| ch.is_ascii_alphanumeric() || ch == b'-' || ch == b'_' || ch >= 0x80).count();
    let n = ident(c);
    let tag = (n > 0).then(|| c[..n].to_ascii_lowercase());
    let (mut classes, mut ids) = (Vec::new(), Vec::new());
    let (mut depth, mut i) = (0i32, n);
    let cb = c.as_bytes();
    while i < cb.len() {
        match cb[i] {
            b'(' | b'[' => { depth += 1; i += 1; }
            b')' | b']' => { depth -= 1; i += 1; }
            k @ (b'.' | b'#') if depth == 0 => {
                let m = ident(&c[i + 1..]);
                if m == 0 { return None; }
                let name = c[i + 1..i + 1 + m].to_ascii_lowercase();
                if k == b'.' { classes.push(name) } else { ids.push(name) }
                i += 1 + m;
            }
            _ => i += 1,
        }
    }
    Some((tag, classes, ids))
}

struct Matcher<'a> {
    doc: &'a BaseDocument,
    shown: &'a HashSet<NodeId>,
    cache: HashMap<String, bool>,
    /// The tags, classes and ids of the shown elements, lowercased: a selector whose rightmost
    /// compound names one none of them has matches none of them.
    names: Option<(HashSet<String>, HashSet<String>, HashSet<String>)>,
}

impl Matcher<'_> {
    fn names(&mut self) -> &(HashSet<String>, HashSet<String>, HashSet<String>) {
        let (doc, shown) = (self.doc, self.shown);
        self.names.get_or_insert_with(|| {
            let (mut tags, mut classes, mut ids) = (HashSet::default(), HashSet::default(), HashSet::default());
            for &n in shown {
                let Some(e) = doc.get_node(n).and_then(|x| x.element_data()) else { continue };
                tags.insert(e.name.local.to_ascii_lowercase().to_string());
                if let Some(c) = e.attr(blitz_dom::local_name!("class")) {
                    for k in c.split_ascii_whitespace() { classes.insert(k.to_ascii_lowercase()); }
                }
                if let Some(i) = e.attr(blitz_dom::local_name!("id")) { ids.insert(i.to_ascii_lowercase()); }
            }
            (tags, classes, ids)
        })
    }

    /// No shown element can match: the rightmost compound names a tag, class or id none has.
    fn ruled_out(&mut self, sel: &str) -> bool {
        let Some((tag, classes, ids)) = requires(sel) else { return false };
        let (t, c, i) = self.names();
        tag.is_some_and(|x| !t.contains(&x)) || classes.iter().any(|x| !c.contains(x)) || ids.iter().any(|x| !i.contains(x))
    }
}

impl Matcher<'_> {
    /// One of the selectors matches a shown element; a selector the engine cannot parse counts as
    /// matching, so nothing it might need is dropped.
    fn any(&mut self, list: &str) -> bool {
        selectors(list).into_iter().any(|s| {
            let base = base_selector(&s);
            if let Some(&m) = self.cache.get(&base) { return m; }
            // Each shown element tested until one matches: the same answer as every match in the
            // document intersected with them, without walking the rest of the page.
            let m = if self.ruled_out(&base) { false } else { match self.doc.try_parse_selector_list(&base) {
                Ok(sel) => self.shown.iter().any(|&n| self.doc.get_node(n).is_some_and(|x| x.matches_selector_raw(&sel))),
                Err(_) => true,
            } };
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
                if m.any(&sel) && let Some(s) = print(rule) { out.push_str(&s); }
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
    if let Some(s) = print(&filtered) {
        // The wrapper with filtered children printed as kept; nested conditionals inside were
        // filtered when printed above, so take the wrapper's prelude and the filtered body.
        match s.find('{') {
            Some(k) => { out.push_str(&s[..=k]); out.push_str(&inner); out.push('}'); }
            None => out.push_str(&s),
        }
    }
}

/// The critical rules of `css` for the shown elements.
fn critical(css: &str, doc: &BaseDocument, shown: &HashSet<NodeId>) -> Result<String, String> {
    let sheet = StyleSheet::parse(css, ParserOptions::default()).map_err(|e| e.to_string())?;
    let mut m = Matcher { doc, shown, cache: HashMap::default(), names: None };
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
    let mut seen = HashMap::default();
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
/// Two computed values that paint the same: equal, or equal once every zero is one zero (`0px`,
/// `0%` and `0` place a background, an offset or a radius identically).
fn paints_alike(a: &str, b: &str) -> bool {
    fn zero(t: &str) -> bool {
        let n = t.trim_end_matches(|c: char| c.is_ascii_alphabetic() || c == '%');
        !n.is_empty() && n.trim_start_matches('-').chars().all(|c| c == '0' || c == '.') && n.contains('0')
    }
    fn canon(v: &str) -> String {
        v.split([' ', ',']).filter(|t| !t.is_empty()).map(|t| if zero(t) { "0" } else { t }).collect::<Vec<_>>().join(" ")
    }
    // A transform's functions in one spelling: translate3d(x, y, 0), translateX(x) and
    // translate(x, 0) are translate(x, y); scale3d(a, b, 1) and scale(a, a) are scale(a, b).
    fn transform(v: &str) -> String {
        let mut out = Vec::new();
        let mut rest = v.trim();
        while let Some(open) = rest.find('(') {
            let name = rest[..open].trim().to_ascii_lowercase();
            let Some(close) = rest[open..].find(')') else { return v.to_string() };
            let args: Vec<String> = rest[open + 1..open + close].split(',').map(|a| {
                let a = a.trim();
                if zero(a) { "0".to_string() } else { a.to_string() }
            }).collect();
            let a = |k: usize, d: &str| args.get(k).cloned().unwrap_or_else(|| d.to_string());
            let f = match name.as_str() {
                "translate" => format!("translate({},{})", a(0, "0"), a(1, "0")),
                "translatex" => format!("translate({},0)", a(0, "0")),
                "translatey" => format!("translate(0,{})", a(0, "0")),
                "translate3d" if a(2, "0") == "0" => format!("translate({},{})", a(0, "0"), a(1, "0")),
                "scale" => { let x = a(0, "1"); format!("scale({},{})", x, a(1, &x)) }
                "scalex" => format!("scale({},1)", a(0, "1")),
                "scaley" => format!("scale(1,{})", a(0, "1")),
                "scale3d" if a(2, "1") == "1" => format!("scale({},{})", a(0, "1"), a(1, "1")),
                _ => format!("{name}({})", args.join(",")),
            };
            // translate(0,0) and scale(1,1) do nothing.
            if f != "translate(0,0)" && f != "scale(1,1)" { out.push(f); }
            rest = &rest[open + close + 1..];
        }
        if out.is_empty() && !rest.is_empty() { rest.to_string() } else { out.join(" ") }
    }
    a == b || canon(a) == canon(b) || ((a.contains('(') || b.contains('(')) && transform(a) == transform(b))
}

/// The CSS's relative url()s, written for the stylesheet at `sheet`, as the page at `page` reads
/// them: relative to the page when on its origin, absolute otherwise. Data URLs and fragments stay.
pub(crate) fn rebase(css: &str, sheet: &str, page: &str) -> String {
    let (Ok(sheet), Ok(page)) = (url::Url::parse(sheet), url::Url::parse(page)) else { return css.to_string() };
    let mut out = String::with_capacity(css.len());
    let mut rest = css;
    while let Some(i) = rest.find("url(") {
        out.push_str(&rest[..i + 4]);
        let after = &rest[i + 4..];
        let (raw, quoted, len) = match after.chars().next() {
            Some(q @ ('"' | '\'')) => match after[1..].find(q) {
                Some(e) => (&after[1..1 + e], true, e + 2),
                None => { rest = after; continue; }
            },
            _ => match after.find(')') { Some(e) => (&after[..e], false, e), None => { rest = after; continue; } },
        };
        let v = raw.trim();
        let keep = v.is_empty() || v.starts_with('#') || v.starts_with("data:") || url::Url::parse(v).is_ok();
        let now = if keep { None } else {
            sheet.join(v).ok().map(|abs| {
                if abs.origin() == page.origin() { page.make_relative(&abs).unwrap_or_else(|| abs.to_string()) } else { abs.to_string() }
            })
        };
        match now {
            Some(n) => { out.push('"'); out.push_str(&n.replace('"', "%22")); out.push('"'); }
            None => { if quoted { out.push_str(&after[..len]); } else { out.push_str(raw); } }
        }
        rest = &after[len..];
    }
    out.push_str(rest);
    out
}

/// The page with `css` in a `<style>` right before the head's link to `sheet` (resolved from
/// `base`), marked so the comparison leaves it out; `None` when the head does not link it.
fn place_style(html: &str, base: &str, sheet: &str, css: &str) -> Option<String> {
    let base = url::Url::parse(base).ok()?;
    let want = url::Url::parse(sheet).ok()?;
    let lower = html.to_ascii_lowercase();
    let end = lower.find("</head").or_else(|| lower.find("<body")).unwrap_or(html.len());
    let attr = |tag: &str, name: &str| -> Option<String> {
        let t = tag.to_ascii_lowercase();
        let mut k = 0;
        while let Some(i) = t[k..].find(name) {
            let i = k + i;
            let before = t[..i].chars().last();
            let rest = t[i + name.len()..].trim_start();
            if before.is_some_and(|c| c.is_whitespace()) && rest.starts_with('=') {
                let off = tag.len() - rest.len() + 1;
                let v = tag[off..].trim_start();
                return Some(match v.chars().next() {
                    Some(q @ ('"' | '\'')) => v[1..].split(q).next().unwrap_or("").to_string(),
                    _ => v.split(|c: char| c.is_whitespace() || c == '>').next().unwrap_or("").to_string(),
                }.replace("&amp;", "&"));
            }
            k = i + name.len();
        }
        None
    };
    let mut k = 0;
    while k < end {
        let Some(i) = lower[k..end].find('<').map(|i| k + i) else { break };
        if lower[i..].starts_with("<!--") {
            k = lower[i..].find("-->").map_or(end, |e| i + e + 3);
            continue;
        }
        for raw in ["<script", "<style", "<noscript", "<template"] {
            if lower[i..].starts_with(raw) {
                let close = format!("</{}", &raw[1..]);
                k = lower[i..].find(&close).map_or(end, |e| i + e + close.len());
            }
        }
        if k > i { continue; }
        let j = lower[i..].find('>').map_or(end, |e| i + e + 1);
        if lower[i..].starts_with("<link") {
            let tag = &html[i..j];
            let is_sheet = attr(tag, "rel").is_some_and(|r| r.split_whitespace().any(|x| x.eq_ignore_ascii_case("stylesheet")));
            if is_sheet && attr(tag, "href").and_then(|h| base.join(h.trim()).ok()).is_some_and(|u| u == want) {
                return Some(format!("{}<style data-lfm-critical>{}</style>{}", &html[..i], css.replace("</style", "<\\/style"), &html[i..]));
            }
        }
        k = j.max(i + 1);
    }
    None
}

/// The page as served: its HTML and URL, what it loads, and its blocking stylesheets.
pub(crate) struct Served<'a> { pub html: &'a str, pub base: &'a str, pub net: &'a Arc<MemNet>, pub sheets: &'a [String] }

/// A split worth trying: the critical rules, and the page as it would ship with them.
pub(crate) struct Plan {
    css: String,
    shipped: String,
    split: Arc<MemNet>,
    /// Each element's tag, by index: what a difference names.
    names: Vec<String>,
}

/// The critical rules from the page as laid out (`doc`), and the page that would ship with them;
/// or the answer already, when there is nothing to try.
pub(crate) fn plan(served: &Served, doc: &BaseDocument, ids: &[NodeId], shown_by: &[HashMap<usize, Seen>], split_any: bool) -> Result<Plan, Answer> {
    let Served { html, base, net, sheets } = *served;
    let mut fulls = Vec::with_capacity(sheets.len());
    for sheet in sheets {
        match net.files.get(sheet) {
            Some(f) => fulls.push(String::from_utf8_lossy(f).into_owned()),
            None => return Err(Answer::Kept(format!("the stylesheet {sheet} did not load"))),
        }
    }
    let mut shown: HashSet<NodeId> = shown_by.iter().flat_map(|m| m.keys().map(|&k| ids[k])).collect();
    // What a first-screen element hides is part of its first screen too: a rule that sets
    // `display: none` on a child matches nothing visible, and without it the child would show.
    // Every element without a box below a shown one joins, with its subtree.
    fn hidden_below(doc: &BaseDocument, id: NodeId, out: &mut Vec<NodeId>) {
        let Some(node) = doc.get_node(id) else { return };
        for &c in &node.children {
            let Some(child) = doc.get_node(c) else { continue };
            if child.element_data().is_none() { continue; }
            let boxless = child.primary_styles().is_none_or(|s| s.get_box().display.is_none());
            if boxless {
                out.push(c);
                let mut stack = vec![c];
                while let Some(n) = stack.pop() {
                    if let Some(x) = doc.get_node(n) {
                        for &k in &x.children {
                            if doc.get_node(k).is_some_and(|y| y.element_data().is_some()) { out.push(k); stack.push(k); }
                        }
                    }
                }
            }
        }
    }
    // Everything before the first screen's last element in the flow, shown or not: a skip link
    // moved off the screen or a banner hidden until scrolled takes room without its rules, and
    // would push the first screen down. Fixed and absolutely placed elements end nothing: a cookie
    // bar at the body's end is shown without the page before it.
    let in_flow = |k: usize| doc.get_node(ids[k]).and_then(|n| n.primary_styles()).is_some_and(|st| {
        use style::computed_values::position::T as P;
        !matches!(st.get_box().position, P::Fixed | P::Absolute)
    });
    let last = shown_by.iter().flat_map(|m| m.keys().copied()).filter(|&k| in_flow(k)).max();
    if let Some(last) = last { shown.extend(ids[..=last].iter().copied()); }
    let mut hidden = Vec::new();
    for &id in &shown { hidden_below(doc, id, &mut hidden); }
    shown.extend(hidden);
    // Each stylesheet's critical rules, in order: the cascade between them stays as it was. Their
    // url()s were written for the stylesheet's address; in the page they resolve from the page's.
    let mut parts = Vec::with_capacity(fulls.len());
    for (full, sheet) in fulls.iter().zip(sheets) {
        match critical(full, doc, &shown) {
            Ok(c) => parts.push(rebase(&c, sheet, base)),
            Err(e) => return Err(Answer::Failed(format!("a stylesheet does not parse: {e}"))),
        }
    }
    let total: usize = fulls.iter().map(String::len).sum();
    let css: String = parts.concat();
    // A build inlines nothing for that little gain; asked for the rules themselves, they are given.
    if !split_any && css.len() * 10 >= total * 9 {
        return Err(Answer::Kept("the first screen needs nearly all of the stylesheets".into()));
    }
    // The page as it ships, at its first paint: the critical rules in a <style> before the first
    // split stylesheet, the split stylesheets not yet arrived.
    let Some(shipped) = place_style(html, base, &sheets[0], &css) else {
        return Err(Answer::Kept(format!("the page does not link {} in its head", sheets[0])));
    };
    let mut files = net.files.clone();
    for sheet in sheets {
        files.insert(sheet.clone(), bytes::Bytes::new());
    }
    let split = Arc::new(MemNet { files, paths: net.paths.clone(), sizes: net.sizes.clone(), scheme: net.scheme, reduce: net.reduce, gzipped: Default::default() });
    let names = ids.iter().map(|&id| doc.get_node(id).and_then(|n| n.element_data()).map(|e| e.name.local.to_string()).unwrap_or_default()).collect();
    Ok(Plan { css, shipped, split, names })
}

/// Whether the page as it would ship (`plan`) shows its first screens as the full stylesheets do:
/// the split, or why the stylesheets keep blocking. Its own document: it runs beside the page's.
pub(crate) fn judge(plan: Plan, base: &str, count: usize, shown_by: &[HashMap<usize, Seen>], viewports: &[[u32; 2]], props: &[LonghandId]) -> Answer {
    let Plan { css, shipped, split, names } = plan;
    let [w0, h0] = viewports[0];
    let mut doc2 = HtmlDocument::from_html(&shipped, DocumentConfig {
        base_url: Some(base.to_string()),
        net_provider: Some(split as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(w0, h0, 1.0, ColorScheme::Light)),
        ..Default::default()
    });
    doc2.handle_messages();
    // The <style> it gained is no element of the page's own.
    let ids2: Vec<NodeId> = elements(&doc2).into_iter()
        .filter(|&id| doc2.get_node(id).and_then(|n| n.element_data()).is_none_or(|e| e.attr(blitz_dom::LocalName::from("data-lfm-critical")).is_none()))
        .collect();
    if ids2.len() != count {
        return Answer::Kept("the page reads differently without its stylesheet".into());
    }
    let index2: HashMap<NodeId, u32> = ids2.iter().enumerate().map(|(k, &id)| (id, k as u32)).collect();
    for (v, before) in shown_by.iter().enumerate() {
        let [w, h] = viewports[v];
        doc2.set_viewport(Viewport::new(w, h, 1.0, ColorScheme::Light));
        doc2.resolve(0.0);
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
                        props.iter().zip(values.iter().zip(v2)).find(|(_, (x, y))| !paints_alike(x, y))
                            .map(|(p, (x, y))| format!("paints {} as {y} instead of {x}", p.name()))
                    }
                }
            };
            if let Some(what) = differs {
                let name = &names[*k];
                return Answer::Kept(format!("at {w}×{h} <{name}> (element {k}) {what} with only the critical rules"));
            }
        }
    }
    Answer::Split(css)
}

#[cfg(test)]
mod tests {
    #[test]
    fn urls_are_rebased_for_the_page() {
        use super::rebase;
        let css = r#"@font-face{src:url(../fonts/a.woff2)format("woff2")}a{background:url("img/x.png")}b{background:url(data:image/png;base64,AA)}c{mask:url(#m)}"#;
        let out = rebase(css, "https://x.dev/static/css/site.css", "https://x.dev/");
        assert!(out.contains(r#"url("static/fonts/a.woff2")"#), "{out}");
        assert!(out.contains(r#"url("static/css/img/x.png")"#), "{out}");
        assert!(out.contains("url(data:image/png;base64,AA)") && out.contains("url(#m)"), "{out}");
        let cdn = rebase("a{background:url(/i.png)}", "https://cdn.dev/s.css", "https://x.dev/p/");
        assert!(cdn.contains(r#"url("https://cdn.dev/i.png")"#), "{cdn}");
    }

    #[test]
    fn a_selector_requires_what_its_rightmost_compound_names_outside_brackets() {
        use super::requires;
        let s = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert_eq!(requires(".nav > li.Item#Top"), Some((Some("li".into()), s(&["item"]), s(&["top"]))));
        assert_eq!(requires("main :not(.x) .y"), Some((None, s(&["y"]), vec![])));
        assert_eq!(requires("a:not(.x)"), Some((Some("a".into()), vec![], vec![])));
        assert_eq!(requires("div[data-k=.z] *"), Some((None, vec![], vec![])));
        assert_eq!(requires(".a~.b+.c"), Some((None, s(&["c"]), vec![])));
        assert_eq!(requires(".md\\:flex"), None);
        assert_eq!(requires("svg|rect"), None);
        assert_eq!(requires("[title=\"a .b\"]"), None);
    }

    #[test]
    fn the_style_goes_right_before_the_first_split_link() {
        use super::place_style;
        let html = r#"<html><head><!-- <link rel=stylesheet href=a.css> --><link rel="preload" href="a.css" as="style"><LINK REL="stylesheet" HREF="/a.css"></head><body></body></html>"#;
        let out = place_style(html, "https://x.dev/", "https://x.dev/a.css", "p{}").unwrap();
        assert!(out.contains(r#"<style data-lfm-critical>p{}</style><LINK REL="stylesheet""#), "{out}");
        assert!(place_style(html, "https://x.dev/", "https://x.dev/b.css", "p{}").is_none());
    }

    #[test]
    fn zeros_paint_alike_and_nothing_else_does() {
        use super::paints_alike;
        assert!(paints_alike("0px", "0%"));
        assert!(paints_alike("0px 0px", "0% 0%"));
        assert!(paints_alike("-0.0em", "0"));
        assert!(!paints_alike("0px", "10%"));
        assert!(!paints_alike("10px", "10%"));
        assert!(!paints_alike("rgb(0, 0, 0)", "rgb(0, 0, 1)"));
        assert!(paints_alike("translate(-50%) scale(2)", "translate3d(-50%, 0px, 0px) scale(2)"));
        assert!(paints_alike("translateX(10px)", "translate(10px, 0px)"));
        assert!(paints_alike("scale(2)", "scale3d(2, 2, 1)"));
        assert!(!paints_alike("translate(-50%) scale(2)", "translate3d(-50%, 0px, 4px) scale(2)"));
        assert!(!paints_alike("translateX(10px)", "translateY(10px)"));
        assert!(!paints_alike("rotate(1deg)", "rotate(2deg)"));
    }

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

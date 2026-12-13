//! Books (design 6.6): one HTML document whose body is top-level `<section>`s, laid out by Blitz in
//! the print media type as one column at the text block's width, cut into pages, and written by
//! Krilla through the same replay, tags and links as every other PDF (`pdf.rs`).
//!
//! The paginator. Every section starts a page; in the paperback profile a chapter (`class="chapter"`)
//! starts a right-hand page, after a blank one when needed, and the page count is even. Within a
//! section the text flows: the column is read as bands that must not be split (line boxes, images
//! and figures, rows, and elements the book's CSS keeps whole with `break-inside: avoid`), and a page
//! ends before the band that would cross its foot. A heading never ends a page, and a paragraph
//! never leaves a single line alone at the foot or the head of a page when moving the break
//! repairs it (orphans and widows of 2). A band taller than a page is cut at the page's foot.
//!
//! Each page is painted by the screen painter scrolled to its share of the column, so the painter's
//! own culling keeps a page's work to what is on it, and replayed with its share's lines only.
//! Pages carry their number in the bottom margin (centred on screen, in the outer corner in
//! print), except blank pages and the first page of a `nonumber` section (a title page); paperback
//! margins mirror, the inner one at the binding. The screen PDF has an outline (each section with
//! an `h1`), links to `#id` that open their page and links to outside addresses that open in the
//! reader's browser, and is validated as PDF/UA-1; the paperback
//! has neither (KDP wants plain) and is tagged only.
//!
//! The answer: `pdf_blob`, `pages`, `starts` (each section with an id and the number of its first
//! page, from 1: the caller fills a contents page with them), `unlinked`, or `error`.
use crate::pdf::{alt_of, block_of, failure, heading_title, is_figure, links_of, replay, settings, Link, Marked, Recorder, Shared, PT_PER_PX};
use crate::style::{data_url, font_context, prefs};
use crate::util::{Blob, Frame, Writer};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::{NetHandler, NetProvider, Request as NetRequest};
use blitz_traits::shell::{ColorScheme, Viewport};
use krilla::geom::{Point as KPoint, Rect as KRect, Size as KSize, Transform as KTransform};
use krilla::paint::{Fill as KFill, FillRule};
use krilla::surface::Surface;
use krilla::tagging::{Artifact, ArtifactType, ContentTag, Tag, TagGroup, TagTree};
use krilla::text::{GlyphId, KrillaGlyph};
use krilla::Document;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::Arc;

#[derive(Deserialize)]
struct Request { book: BookIn }

#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub(crate) enum Profile { Screen, Paperback }

/// Margins in points; `inner` is at the binding (left on right-hand pages). On screen there is no
/// binding: `inner` is the left margin of every page.
#[derive(Deserialize, Clone, Copy)]
pub(crate) struct Margins { pub(crate) top: f32, pub(crate) bottom: f32, pub(crate) inner: f32, pub(crate) outer: f32 }

/// A document's running text (rewrite/document.md 7.3): a header at the left of the top margin and
/// a footer at the right of the bottom one, `{page}` and `{pages}` filled in, set in the body's
/// font at `size` points in `color`, `distance` points from the paper's edge; with `bare_first`
/// the first page carries neither (a cover).
#[derive(Deserialize, Clone, Default)]
pub(crate) struct Running {
    #[serde(default)]
    pub(crate) header: String,
    #[serde(default)]
    pub(crate) footer: String,
    pub(crate) size: f32,
    pub(crate) color: [u8; 3],
    pub(crate) distance: f32,
    #[serde(default)]
    pub(crate) bare_first: bool,
}

#[derive(Deserialize)]
struct BookIn {
    html_blob: Blob,
    /// The book's folder: images, stylesheets and fonts are read from it, and from nowhere else.
    base: String,
    lang: String,
    title: String,
    #[serde(default)]
    author: String,
    /// The page in points.
    size: [f32; 2],
    margins: Margins,
    profile: Profile,
    numbers: bool,
    #[serde(default)]
    running: Option<Running>,
}

/// One book to print.
pub(crate) struct Book<'a> {
    pub(crate) html: &'a str,
    pub(crate) base: &'a str,
    pub(crate) lang: &'a str,
    pub(crate) title: &'a str,
    pub(crate) author: &'a str,
    pub(crate) size: [f32; 2],
    pub(crate) margins: Margins,
    pub(crate) profile: Profile,
    pub(crate) numbers: bool,
    pub(crate) running: Option<Running>,
}

#[derive(Serialize, Default)]
pub(crate) struct BookOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(crate) error: Option<String>,
    pdf_blob: Blob,
    pub(crate) pages: usize,
    /// Each section with an id, and the number of its first page (from 1).
    pub(crate) starts: Vec<(String, usize)>,
    /// Links to #id the PDF found no place for, by id.
    pub(crate) unlinked: Vec<String>,
    #[serde(skip)]
    pub(crate) pdf: Vec<u8>,
    /// The pages as the paginator cut them: what the tests check.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) leaves: Vec<Leaf>,
    /// Each section's bands, merged: what the tests hold the cuts against.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) bands: Vec<Vec<Band>>,
    /// Glyph runs written without their text, or with text that did not fit them: held to zero.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) untexted: usize,
}

/// A page of the book: blank, or a share of a section's column, in CSS px from the column's top.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Leaf { Blank, Cut { section: usize, top: f64, bottom: f64, first: bool } }

/// The book's folder, served to Blitz: `file:` URLs inside it and `data:` URLs; anything else
/// (the network, files beside the folder) is refused, so a book prints the same on every machine.
struct FolderNet { root: PathBuf }

impl FolderNet {
    fn read(&self, url: &str) -> Result<Vec<u8>, String> {
        if let Some(bytes) = data_url(url) { return Ok(bytes); }
        let path = url::Url::parse(url).ok().filter(|u| u.scheme() == "file").and_then(|u| u.to_file_path().ok())
            .ok_or_else(|| "not a file of the book".to_string())?;
        let path = path.canonicalize().map_err(|e| e.to_string())?;
        if !path.starts_with(&self.root) { return Err("outside the book's folder".into()); }
        std::fs::read(&path).map_err(|e| e.to_string())
    }
}

impl NetProvider for FolderNet {
    fn fetch(&self, _doc: usize, req: NetRequest, h: Box<dyn NetHandler>) {
        let url = req.url.to_string();
        match self.read(&url) {
            Ok(b) => h.bytes(url, bytes::Bytes::from(b)),
            Err(e) => h.error(url, e),
        }
    }
}

/// A stretch of the column no page may end inside, in CSS px; a line box also names its paragraph
/// (its inline root) and where it stands in it, for widows and orphans.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Band { pub(crate) top: f64, pub(crate) bottom: f64, pub(crate) para: Option<NodeId>, pub(crate) heading: bool }

/// The elements the book's CSS keeps whole (`break-inside: avoid`, or the older
/// `page-break-inside`). Read from the stylesheets here: Stylo parses these properties only in
/// Gecko builds, so Blitz's computed styles do not carry them. Rules under any media query count.
fn kept_whole(doc: &BaseDocument, net: &FolderNet, base: &url::Url) -> HashSet<NodeId> {
    use lightningcss::rules::CssRule;
    use lightningcss::stylesheet::{ParserOptions, PrinterOptions, StyleSheet};
    use lightningcss::traits::ToCss;
    let avoids = |name: &str, value: &str| matches!(name.trim().to_ascii_lowercase().as_str(), "break-inside" | "page-break-inside") && value.trim().starts_with("avoid");
    let mut sheets: Vec<String> = Vec::new();
    for id in doc.query_selector_all("style").unwrap_or_default() {
        if let Some(n) = doc.get_node(id) { sheets.push(n.text_content()); }
    }
    for id in doc.query_selector_all("link[rel~=stylesheet][href]").unwrap_or_default() {
        let href = doc.get_node(id).and_then(|n| n.attr(blitz_dom::local_name!("href")));
        if let Some(css) = href.and_then(|h| base.join(h).ok()).and_then(|u| net.read(u.as_str()).ok()).and_then(|b| String::from_utf8(b).ok()) {
            sheets.push(css);
        }
    }
    let mut selectors: Vec<String> = Vec::new();
    fn walk(rules: &[CssRule], avoids: &dyn Fn(&str, &str) -> bool, out: &mut Vec<String>) {
        for rule in rules {
            match rule {
                CssRule::Style(r) => {
                    let kept = r.declarations.declarations.iter().chain(&r.declarations.important_declarations)
                        .any(|p| p.value_to_css_string(PrinterOptions::default()).is_ok_and(|v| avoids(p.property_id().name(), &v)));
                    if kept && let Ok(sel) = r.selectors.to_css_string(PrinterOptions::default()) { out.push(sel); }
                }
                CssRule::Media(r) => walk(&r.rules.0, avoids, out),
                CssRule::Supports(r) => walk(&r.rules.0, avoids, out),
                CssRule::LayerBlock(r) => walk(&r.rules.0, avoids, out),
                _ => {}
            }
        }
    }
    for css in &sheets {
        if let Ok(sheet) = StyleSheet::parse(css, ParserOptions::default()) { walk(&sheet.rules.0, &avoids, &mut selectors); }
    }
    let mut out: HashSet<NodeId> = selectors.iter().flat_map(|s| doc.query_selector_all(s).unwrap_or_default()).collect();
    for id in doc.query_selector_all("[style]").unwrap_or_default() {
        let style = doc.get_node(id).and_then(|n| n.attr(blitz_dom::local_name!("style"))).unwrap_or("");
        if style.split(';').filter_map(|d| d.split_once(':')).any(|(k, v)| avoids(k, &v.trim().to_ascii_lowercase())) { out.insert(id); }
    }
    out
}

/// The bands of an element's box, at `top` (its border box's top in the column), into `out`.
fn bands_of(doc: &BaseDocument, id: NodeId, top: f64, whole: &HashSet<NodeId>, page: f64, out: &mut Vec<Band>) {
    let Some(node) = doc.get_node(id) else { return };
    let height = node.final_layout().size.height as f64;
    let name = node.element_data().map(|e| &*e.name.local);
    // Replaced content, figures and rows are never split; neither is what the CSS keeps whole,
    // unless it is taller than a page, where it has to break.
    let atomic = matches!(name, Some("img" | "svg" | "video" | "canvas" | "iframe" | "object" | "picture" | "figure" | "tr" | "math")) || whole.contains(&id);
    if atomic && height > 0.0 && height <= page {
        out.push(Band { top, bottom: top + height, para: None, heading: false });
        return;
    }
    if let Some(text) = node.element_data().and_then(|e| e.inline_layout_data.as_ref()) {
        // Each line box, where the painter puts it: below the padding and border, shifted by
        // align-content.
        let l = node.unrounded_layout();
        let origin = top + (l.padding.top + l.border.top + text.block_offset) as f64;
        let scale = text.layout.scale() as f64;
        let heading = matches!(name, Some("h1" | "h2" | "h3" | "h4" | "h5" | "h6"));
        for line in text.layout.lines() {
            let m = line.metrics();
            out.push(Band { top: origin + m.block_min_coord as f64 / scale, bottom: origin + m.block_max_coord as f64 / scale, para: Some(id), heading });
        }
        return;
    }
    let children = node.layout_children.borrow();
    match children.as_deref() {
        Some(c) if !c.is_empty() => {
            for &child in c {
                let y = doc.get_node(child).map(|n| n.final_layout().location.y as f64).unwrap_or(0.0);
                bands_of(doc, child, top + y, whole, page, out);
            }
        }
        // An empty box with a height (a rule, a spacer) is a band of its own.
        _ => if height > 0.0 { out.push(Band { top, bottom: top + height, para: None, heading: false }) },
    }
}

/// Bands sorted top to bottom, overlapping ones merged: side-by-side content (table cells,
/// columns, floats) breaks only where all of it does. A merged band is no single paragraph's line,
/// and a heading only when all of it is. Parley and Taffy round the edges of line boxes and blocks
/// each on its own, so neighbours overlap by up to a pixel: that is rounding, not overlap, and the
/// lower band starts where the upper one ends.
fn merged(mut bands: Vec<Band>) -> Vec<Band> {
    const ROUNDING: f64 = 1.01;
    bands.sort_by(|a, b| a.top.total_cmp(&b.top));
    let mut out: Vec<Band> = Vec::with_capacity(bands.len());
    for mut b in bands {
        match out.last_mut() {
            Some(m) if b.top < m.bottom - ROUNDING => {
                m.bottom = m.bottom.max(b.bottom);
                m.heading &= b.heading;
                if m.para != b.para || b.para.is_none() { m.para = None; }
            }
            Some(m) => {
                b.top = b.top.max(m.bottom).min(b.bottom);
                out.push(b);
            }
            None => out.push(b),
        }
    }
    out
}

/// Where a section's column of `bands` (from `top` to `bottom`) breaks into pages `page` px tall:
/// each page's span of heights.
pub(crate) fn cut(bands: &[Band], top: f64, bottom: f64, page: f64) -> Vec<(f64, f64)> {
    const EPS: f64 = 0.01;
    let mut pages = Vec::new();
    let (mut t, mut i) = (top, 0usize);
    loop {
        let foot = t + page;
        let Some(k) = (i..bands.len()).find(|&k| bands[k].bottom > foot + EPS) else {
            pages.push((t, bottom.min(foot).max(t)));
            return pages;
        };
        if k == i {
            // A band taller than the page: it has to be cut, at the page's foot.
            pages.push((t, foot));
            t = foot;
            continue;
        }
        let b = settle(bands, i, k);
        pages.push((t, bands[b].top));
        t = bands[b].top;
        i = b;
    }
}

/// The break before band `k` (the first that does not fit), moved earlier, never to the page's
/// first band `i`, so that a paragraph leaves at least two lines on each side of it and a heading
/// stays with what follows it.
fn settle(bands: &[Band], i: usize, k: usize) -> usize {
    let mut b = k;
    if let Some(p) = bands[b].para && bands[b - 1].para == Some(p) {
        // The paragraph's lines are the bands from `start` to `end` that name it.
        let start = (0..b).rev().take_while(|&x| bands[x].para == Some(p)).last().unwrap_or(b);
        let end = (b..bands.len()).take_while(|&x| bands[x].para == Some(p)).last().map_or(b, |x| x + 1);
        let (before, after) = (b - start, end - b);
        let moved = if before < 2 { start } else if after < 2 { if before >= 3 { b - 1 } else { start } } else { b };
        if moved > i { b = moved; }
    }
    while b - 1 > i && bands[b - 1].heading { b -= 1; }
    b
}

/// The page number's face: the body text's font, a little smaller, in its colour, shaped by
/// Parley in a font context of its own that holds only that font.
struct Folio {
    fcx: parley::FontContext,
    lcx: parley::LayoutContext<()>,
    family: String,
    /// In points.
    size: f32,
    color: (krilla::color::rgb::Color, f32),
}

impl Folio {
    /// From the first paragraph with text (any text when there is no paragraph).
    fn of(doc: &BaseDocument) -> Option<Folio> {
        let runs = |sel: &str| doc.query_selector_all(sel).unwrap_or_default().into_iter().find_map(|id| {
            let node = doc.get_node(id)?;
            let text = node.element_data()?.inline_layout_data.as_ref()?;
            let line = text.layout.lines().next()?;
            let run = line.items().find_map(|item| match item { parley::PositionedLayoutItem::GlyphRun(g) => Some(g), _ => None })?;
            let font = run.run().font().clone();
            let color = node.primary_styles().map(|s| s.get_inherited_text().color.to_color_space(style::color::ColorSpace::Srgb).raw_components().to_owned())?;
            Some((font, run.run().font_size(), color))
        });
        let (font, size, [r, g, b, a]) = runs("p").or_else(|| runs("body *"))?;
        let mut fcx = parley::FontContext {
            source_cache: parley::fontique::SourceCache::default(),
            collection: parley::fontique::Collection::new(parley::fontique::CollectionOptions { shared: false, system_fonts: false }),
        };
        let families = fcx.collection.register_fonts(font.data.clone(), None);
        let id = families.iter().find(|(_, fonts)| fonts.iter().any(|f| f.index() == font.index)).or(families.first())?.0;
        let family = fcx.collection.family_name(id)?.to_string();
        let byte = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        Some(Folio { fcx, lcx: parley::LayoutContext::new(), family, size: size * PT_PER_PX * 0.85, color: (krilla::color::rgb::Color::new(byte(r), byte(g), byte(b)), a) })
    }

    /// Any `text` at its glyphs, each carrying the text of its cluster (a ligature the whole of
    /// its atom), so the PDF's text reads as written: the font, the glyphs, the width in points.
    fn shape_text(&mut self, text: &str) -> Option<(peniko::FontData, Vec<KrillaGlyph>, f32)> {
        let family = format!("\"{}\"", self.family.replace('"', "\\\""));
        let mut b = self.lcx.ranged_builder(&mut self.fcx, text, 1.0, false);
        b.push_default(parley::StyleProperty::FontFamily(parley::FontFamily::Source(family.into())));
        b.push_default(parley::StyleProperty::FontSize(self.size));
        let mut layout = b.build(text);
        layout.break_all_lines(None);
        let line = layout.lines().next()?;
        let run = line.items().find_map(|item| match item { parley::PositionedLayoutItem::GlyphRun(g) => Some(g), _ => None })?;
        let clusters: Vec<_> = run.run().visual_clusters().collect();
        // Each cluster with glyphs owns the text up to the next one that has glyphs.
        let starts: Vec<usize> = clusters.iter().filter(|c| c.glyphs().next().is_some()).map(|c| c.text_range().start).collect();
        let mut out = Vec::new();
        let mut k = 0;
        for c in &clusters {
            let glyphs: Vec<parley::Glyph> = c.glyphs().collect();
            if glyphs.is_empty() { continue; }
            let start = starts[k];
            let end = starts.get(k + 1).copied().unwrap_or(text.len()).max(c.text_range().end);
            k += 1;
            for g in glyphs {
                out.push(KrillaGlyph::new(GlyphId::new(g.id), g.advance / self.size, g.x / self.size, 0.0, 0.0, start..end, None));
            }
        }
        Some((run.run().font().clone(), out, run.advance()))
    }

    /// `text` at its glyphs: the font, the glyphs, and the width, in points.
    fn shape(&mut self, text: &str) -> Option<(peniko::FontData, Vec<KrillaGlyph>, f32)> {
        let family = format!("\"{}\"", self.family.replace('"', "\\\""));
        let mut b = self.lcx.ranged_builder(&mut self.fcx, text, 1.0, false);
        b.push_default(parley::StyleProperty::FontFamily(parley::FontFamily::Source(family.into())));
        b.push_default(parley::StyleProperty::FontSize(self.size));
        let mut layout = b.build(text);
        layout.break_all_lines(None);
        let line = layout.lines().next()?;
        let run = line.items().find_map(|item| match item { parley::PositionedLayoutItem::GlyphRun(g) => Some(g), _ => None })?;
        let glyphs: Vec<parley::Glyph> = run.positioned_glyphs().collect();
        let x0 = glyphs.first()?.x;
        // Digits are one glyph a character; anything else carries the whole text on each glyph.
        let one = glyphs.len() == text.len() && text.is_ascii();
        let out = glyphs.iter().enumerate().map(|(k, g)| {
            let range = if one { k..k + 1 } else { 0..text.len() };
            KrillaGlyph::new(GlyphId::new(g.id), g.advance / self.size, (g.x - x0 - glyphs[..k].iter().map(|p| p.advance).sum::<f32>()) / self.size, 0.0, 0.0, range, None)
        }).collect();
        Some((run.run().font().clone(), out, run.advance()))
    }
}

/// A page number in the bottom margin, as an artifact: centred on screen; in print in the outer
/// corner, at the text block's edge (right on right-hand pages).
fn folio(s: &mut Surface, folio: &mut Folio, shared: &mut Shared, number: usize, book: &Book) {
    let text = number.to_string();
    let Some((font, glyphs, width)) = folio.shape(&text) else { return };
    let Some(font) = shared.font(&font, &[]) else { return };
    let [w, h] = book.size;
    let m = book.margins;
    let x = match book.profile {
        Profile::Screen => (w - width) / 2.0,
        Profile::Paperback if number % 2 == 1 => w - m.outer - width,
        Profile::Paperback => m.outer,
    };
    // The digits' middle at the margin's middle: digits stand about 0.7 em above the baseline.
    let y = h - m.bottom / 2.0 + folio.size * 0.35;
    s.start_tagged(ContentTag::Artifact(Artifact::new(ArtifactType::PageNumber, None)));
    s.set_fill(Some(KFill { paint: folio.color.0.into(), opacity: krilla::num::NormalizedF32::new(folio.color.1.clamp(0.0, 1.0)).unwrap_or(krilla::num::NormalizedF32::ONE), rule: FillRule::NonZero }));
    s.set_stroke(None);
    s.draw_glyphs(KPoint::from_xy(x, y), &glyphs, font, &text, folio.size, false);
    s.end_tagged();
}

/// The running header and footer of page `number` of `pages`, as artifacts: the header's top at
/// `distance` from the paper's top edge and at the left margin, the footer's foot at `distance`
/// from the bottom edge and at the right margin.
fn running(s: &mut Surface, face: &mut Folio, shared: &mut Shared, number: usize, pages: usize, book: &Book, r: &Running) {
    let fill = |t: &str| t.replace("{page}", &number.to_string()).replace("{pages}", &pages.to_string());
    let [w, h] = book.size;
    let m = book.margins;
    for (text, header) in [(fill(&r.header), true), (fill(&r.footer), false)] {
        if text.trim().is_empty() { continue; }
        let Some((font, glyphs, width)) = face.shape_text(&text) else { continue };
        let Some(font) = shared.font(&font, &[]) else { continue };
        // A line's top sits about 0.8 em above its baseline, its foot 0.2 em below.
        let (x, y) = if header { (m.inner, r.distance + face.size * 0.8) } else { (w - m.outer - width, h - r.distance - face.size * 0.2) };
        let kind = if header { ArtifactType::Header } else { ArtifactType::Footer };
        s.start_tagged(ContentTag::Artifact(Artifact::new(kind, None)));
        s.set_fill(Some(KFill { paint: face.color.0.into(), opacity: krilla::num::NormalizedF32::ONE, rule: FillRule::NonZero }));
        s.set_stroke(None);
        s.draw_glyphs(KPoint::from_xy(x, y), &glyphs, font, &text, face.size, false);
        s.end_tagged();
    }
}

/// A class in an element's class attribute.
fn has_class(doc: &BaseDocument, id: NodeId, class: &str) -> bool {
    doc.get_node(id).and_then(|n| n.attr(blitz_dom::local_name!("class"))).is_some_and(|c| c.split_ascii_whitespace().any(|k| k == class))
}

/// The first descendant element named `tag`, depth first.
fn first_named(doc: &BaseDocument, id: NodeId, tag: &str) -> Option<NodeId> {
    let node = doc.get_node(id)?;
    node.children.iter().find_map(|&c| {
        let child = doc.get_node(c)?;
        if child.element_data().is_some_and(|e| &*e.name.local == tag) { Some(c) } else { first_named(doc, c, tag) }
    })
}

/// The book laid out, cut into pages and written.
pub(crate) fn paginate(book: &Book) -> BookOut {
    let fail = |e: String| BookOut { error: Some(e), ..Default::default() };
    let root = match std::path::Path::new(book.base).canonicalize() { Ok(r) => r, Err(e) => return fail(format!("the book's folder {}: {e}", book.base)) };
    let Ok(base) = url::Url::from_directory_path(&root) else { return fail(format!("the book's folder {} is no folder", book.base)) };
    let [pw, ph] = book.size;
    let m = book.margins;
    // The text block, in CSS px: the column's width and each page's height.
    let (cw, ch) = ((pw - m.inner - m.outer) / PT_PER_PX, (ph - m.top - m.bottom) / PT_PER_PX);
    if !(cw >= 1.0 && ch >= 1.0) { return fail("the margins leave no room for text".into()); }
    let Some(page_size) = KSize::from_wh(pw, ph) else { return fail("the page has no size".into()) };
    // A PDF keeps the geometry as laid out (no snapping to a screen's pixels), and the painter
    // records each run's text for the tags; both are put back however this returns.
    struct Restore;
    impl Drop for Restore { fn drop(&mut self) { blitz_paint::set_pixel_snap(true); blitz_paint::set_run_text(false); } }
    let _restore = Restore;
    blitz_paint::set_pixel_snap(false);
    prefs();
    let net = Arc::new(FolderNet { root });
    let mut doc = HtmlDocument::from_html(book.html, DocumentConfig {
        base_url: Some(base.to_string()),
        net_provider: Some(net.clone() as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(cw.round() as u32, ch.round() as u32, 1.0, ColorScheme::Light)),
        media_type: Some(style::media_queries::MediaType::print()),
        ..Default::default()
    });
    doc.handle_messages();
    doc.resolve(0.0);
    let sections: Vec<NodeId> = doc.query_selector_all("body > section").unwrap_or_default().into_iter().collect();
    if sections.is_empty() { return fail("the book has no sections".into()); }
    let page = ch as f64;
    let whole = kept_whole(&doc, &net, &base);

    // The pages: each section's share of the column, blank pages where a chapter must open on the
    // right, and one at the end of a paperback with an odd count.
    let mut leaves: Vec<Leaf> = Vec::new();
    let mut starts: Vec<(String, usize)> = Vec::new();
    let mut columns: Vec<Vec<Band>> = Vec::new();
    for (k, &id) in sections.iter().enumerate() {
        let Some(node) = doc.get_node(id) else { continue };
        let top = node.absolute_position(0.0, 0.0).y as f64;
        let bottom = top + node.final_layout().size.height as f64;
        let mut bands = Vec::new();
        bands_of(&doc, id, top, &whole, page, &mut bands);
        if book.profile == Profile::Paperback && has_class(&doc, id, "chapter") && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }
        if let Some(name) = node.attr(blitz_dom::local_name!("id")) { starts.push((name.to_string(), leaves.len() + 1)); }
        let bands = merged(bands);
        for (n, (t, b)) in cut(&bands, top, bottom, page).into_iter().enumerate() {
            leaves.push(Leaf::Cut { section: k, top: t, bottom: b, first: n == 0 });
        }
        columns.push(bands);
    }
    if book.profile == Profile::Paperback && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }

    // Where on which page a height of the column is: the last share that starts at or above it.
    let place = |y: f64| -> Option<(usize, f64)> {
        leaves.iter().enumerate().rev().find_map(|(p, l)| match *l { Leaf::Cut { top, .. } if top <= y + 0.5 => Some((p, y - top)), _ => None })
    };
    // Links, read before the viewport scrolls; placed on screen only.
    let (found, mut unlinked) = links_of(&doc);
    let mut links: HashMap<usize, Vec<(KRect, krilla::destination::XyzDestination, String, Option<String>)>> = HashMap::new();
    for l in found {
        let (Some((p, y)), Some((tp, ty))) = (place(l.rect[1]), place(l.target[1])) else { unlinked.push(l.id); continue };
        if book.profile == Profile::Paperback { continue; }
        let left = margin_left(book, p);
        let Some(rect) = KRect::from_xywh(left + l.rect[0] as f32 * PT_PER_PX, m.top + y as f32 * PT_PER_PX, l.rect[2] as f32 * PT_PER_PX, l.rect[3] as f32 * PT_PER_PX) else { continue };
        let dest = krilla::destination::XyzDestination::new(tp, KPoint::from_xy(0.0, m.top + ty as f32 * PT_PER_PX));
        links.entry(p).or_default().push((rect, dest, l.text.trim().to_string(), l.uri));
    }

    // The screen PDF is validated as PDF/UA-1; the paperback is the printer's file, without the
    // outline UA asks for (KDP wants it plain).
    let mut pdf = Document::new_with(settings(book.profile == Profile::Screen));
    let mut shared = Shared::default();
    let mut folio_face = if book.numbers { Folio::of(&doc) } else { None };
    // The running text's face: the body's font at the running size, in the running colour.
    let mut running_face = book.running.as_ref().and_then(|r| {
        let mut f = Folio::of(&doc)?;
        f.size = r.size;
        f.color = (krilla::color::rgb::Color::new(r.color[0], r.color[1], r.color[2]), 1.0);
        Some(f)
    });
    let total = leaves.len();
    // The tag tree: a section per top-level section, holding its blocks in reading order, a block
    // whose lines run over a page break one element.
    #[derive(Default)]
    struct Tags { blocks: Vec<TagGroup>, index: HashMap<NodeId, usize>, links: Vec<TagGroup> }
    let mut groups: Vec<Tags> = sections.iter().map(|_| Tags::default()).collect();
    let mut untexted = 0;
    let cw_px = cw.round() as u32;
    blitz_paint::set_run_text(true);
    for (p, leaf) in leaves.iter().enumerate() {
        let mut out = pdf.start_page_with(krilla::page::PageSettings::new(page_size));
        let Leaf::Cut { section, top, bottom, first } = *leaf else { out.finish(); continue };
        doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: top });
        let mut rec = Recorder::new();
        blitz_paint::paint_scene(&mut rec, &mut doc, 1.0, cw_px, (bottom - top).ceil() as u32 + 1, 0, 0);
        let mut s = out.surface();
        s.push_transform(&KTransform::from_row(PT_PER_PX, 0.0, 0.0, PT_PER_PX, margin_left(book, p), m.top));
        let replayed = replay(&mut s, rec, &mut shared, &|node| alt_of(&doc, node).is_some(), Some((0.0, bottom - top)));
        s.pop();
        untexted += replayed.untexted + replayed.misplaced;
        let numbered = !(first && has_class(&doc, sections[section], "nonumber"));
        if numbered && let Some(f) = folio_face.as_mut() { folio(&mut s, f, &mut shared, p + 1, book); }
        if let (Some(r), Some(f)) = (book.running.as_ref(), running_face.as_mut())
            && !(p == 0 && r.bare_first)
        {
            running(&mut s, f, &mut shared, p + 1, total, book, r);
        }
        s.finish();
        let Tags { blocks, index, links: link_tags } = &mut groups[section];
        for (rect, dest, text, uri) in links.remove(&p).unwrap_or_default() {
            let link = krilla::annotation::LinkAnnotation::new(rect, Link::target_of(&uri, dest));
            let id = out.add_tagged_annotation(krilla::annotation::Annotation::new_link(link, Some(text).filter(|t| !t.is_empty())));
            let mut g = TagGroup::new(Tag::Link);
            g.push(id);
            link_tags.push(g);
        }
        out.finish();
        for mark in replayed.marked {
            let (key, id) = match mark { Marked::Text(node, id) => (block_of(&doc, node).0, id), Marked::Figure(node, id) => (node, id) };
            let at = *index.entry(key).or_insert_with(|| {
                let tag: krilla::tagging::TagKind = if is_figure(&doc, key) {
                    Tag::Figure(alt_of(&doc, key)).into()
                } else {
                    match block_of(&doc, key).1 {
                        Some(l) => Tag::Hn(std::num::NonZeroU16::new(l).unwrap_or(std::num::NonZeroU16::MIN), heading_title(&doc, key)).into(),
                        None => Tag::P.into(),
                    }
                };
                blocks.push(TagGroup::new(tag));
                blocks.len() - 1
            });
            blocks[at].push(id);
        }
    }
    let mut tree = TagTree::new().with_lang(Some(book.lang.to_string()));
    for Tags { blocks, links, .. } in groups {
        let mut sect = TagGroup::new(Tag::Section);
        for g in blocks.into_iter().chain(links) { sect.push(g); }
        if !sect.children.is_empty() { tree.push(sect); }
    }
    let mut meta = krilla::metadata::Metadata::new().title(book.title.to_string()).language(book.lang.to_string()).creator("lfm".into());
    if !book.author.is_empty() { meta = meta.authors(vec![book.author.to_string()]); }
    pdf.set_metadata(meta);
    pdf.set_tag_tree(tree);
    if book.profile == Profile::Screen {
        let mut outline = krilla::outline::Outline::new();
        for (k, &id) in sections.iter().enumerate() {
            let Some(h1) = first_named(&doc, id, "h1") else { continue };
            let Some(p) = leaves.iter().position(|l| matches!(*l, Leaf::Cut { section, .. } if section == k)) else { continue };
            let title = doc.get_node(h1).map(|n| n.text_content().split_whitespace().collect::<Vec<_>>().join(" ")).unwrap_or_default();
            outline.push_child(krilla::outline::OutlineNode::new(title, krilla::destination::XyzDestination::new(p, KPoint::from_xy(0.0, 0.0))));
        }
        pdf.set_outline(outline);
    }
    match pdf.finish() {
        Ok(bytes) => BookOut { pages: leaves.len(), starts, unlinked, pdf: bytes, leaves, bands: columns, untexted, ..Default::default() },
        Err(e) => fail(failure(&e)),
    }
}

/// The left margin of page `p` (from 0), in points: the inner one on right-hand (odd-numbered)
/// pages of a paperback and on every screen page, the outer one on left-hand pages.
fn margin_left(book: &Book, p: usize) -> f32 {
    match book.profile { Profile::Paperback if p % 2 == 1 => book.margins.outer, _ => book.margins.inner }
}

pub fn print(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let b = &req.book;
    let book = Book {
        html: frame.text(b.html_blob)?, base: &b.base, lang: &b.lang, title: &b.title, author: &b.author,
        size: b.size, margins: b.margins, profile: b.profile, numbers: b.numbers, running: b.running.clone(),
    };
    let mut out = paginate(&book);
    let mut w = Writer::default();
    out.pdf_blob = w.place(out.pdf.len());
    w.finish(&out, std::iter::once(out.pdf.as_slice()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(top: f64, para: u64) -> Band { Band { top, bottom: top + 10.0, para: Some(NodeId::from_u64(para)), heading: false } }
    fn heading(top: f64) -> Band { Band { top, bottom: top + 10.0, para: Some(NodeId::from_u64(999)), heading: true } }

    /// A page holds ten lines of 10 px; the eleventh does not fit.
    #[test]
    fn a_page_ends_before_the_line_that_would_cross_its_foot() {
        let bands: Vec<Band> = (0..25).map(|k| line(k as f64 * 10.0, 1)).collect();
        assert_eq!(cut(&bands, 0.0, 250.0, 100.0), vec![(0.0, 100.0), (100.0, 200.0), (200.0, 250.0)]);
    }

    /// One line of a paragraph alone at the foot goes over with the rest; so does the line before
    /// one that would stand alone at the head; and a heading goes over with what follows it.
    #[test]
    fn orphans_widows_and_headings_move_the_break_earlier() {
        // Paragraph 1 fills nine lines; paragraph 2 would leave one line at the foot.
        let orphan: Vec<Band> = (0..9).map(|k| line(k as f64 * 10.0, 1)).chain((9..14).map(|k| line(k as f64 * 10.0, 2))).collect();
        assert_eq!(cut(&orphan, 0.0, 140.0, 100.0)[0], (0.0, 90.0));
        // Paragraph 1 has eleven lines: its last alone on the next page would be a widow.
        let widow: Vec<Band> = (0..11).map(|k| line(k as f64 * 10.0, 1)).collect();
        assert_eq!(cut(&widow, 0.0, 110.0, 100.0)[0], (0.0, 90.0));
        // A heading as the page's last line goes with the paragraph after it.
        let head: Vec<Band> = (0..9).map(|k| line(k as f64 * 10.0, 1)).chain([heading(90.0)]).chain((10..14).map(|k| line(k as f64 * 10.0, 3))).collect();
        assert_eq!(cut(&head, 0.0, 140.0, 100.0)[0], (0.0, 90.0));
        // A band taller than a page is cut at the page's foot.
        let tall = vec![Band { top: 0.0, bottom: 250.0, para: None, heading: false }];
        assert_eq!(cut(&tall, 0.0, 250.0, 100.0), vec![(0.0, 100.0), (100.0, 200.0), (200.0, 250.0)]);
    }

    const MARGINS: Margins = Margins { top: 54.0, bottom: 54.0, inner: 54.0, outer: 40.0 };

    fn print(html: &str, profile: Profile) -> BookOut {
        let base = std::env::temp_dir();
        paginate(&Book { html, base: base.to_str().unwrap(), lang: "en", title: "A book", author: "Fox", size: [396.0, 612.0], margins: MARGINS, profile, numbers: true, running: None })
    }

    fn words(n: usize, seed: usize) -> String {
        const W: [&str; 12] = ["the", "quiet", "river", "carried", "stories", "past", "every", "village", "and", "nobody", "listened", "twice"];
        (0..n).map(|k| W[(k * 7 + seed) % W.len()]).collect::<Vec<_>>().join(" ")
    }

    fn chapter(id: &str, class: &str, paras: usize) -> String {
        let body: String = (0..paras).map(|k| format!("<p>{}.</p>", words(60 + k % 5 * 11, k))).collect();
        format!(r#"<section id="{id}" class="{class}"><h1>Chapter {id}</h1><h2>A part</h2>{body}</section>"#)
    }

    const HEAD: &str = "<!doctype html><html lang=en><head><style>body{margin:0;font:11pt/1.4 serif} h1{font-size:20pt;margin:0 0 1em} p{margin:0;text-indent:1.5em;text-align:justify} figure{margin:1em 0} .tall{height:300px;background:#ddd}</style></head><body>";

    /// A long chapter flows over pages, and no page cuts through a line: every line box of the
    /// column lies whole inside one page's share.
    #[test]
    fn a_long_section_flows_over_pages_without_cutting_a_line() {
        let html = format!("{HEAD}{}<section id=end><p>Last.</p></section></body></html>", chapter("one", "chapter", 40));
        let out = print(&html, Profile::Screen);
        assert_eq!(out.error, None);
        assert!(out.pages > 4, "{} pages", out.pages);
        assert_eq!(out.untexted, 0);
        for (k, bands) in out.bands.iter().enumerate() {
            let cuts: Vec<(f64, f64)> = out.leaves.iter().filter_map(|l| match *l { Leaf::Cut { section, top, bottom, .. } if section == k => Some((top, bottom)), _ => None }).collect();
            for b in bands.iter().filter(|b| b.para.is_some()) {
                assert!(cuts.iter().any(|&(t, e)| t <= b.top + 0.01 && b.bottom <= e + 0.01), "line {b:?} is cut by {cuts:?}");
            }
        }
        // The second section, one line long, starts its own page: the last.
        assert_eq!(out.starts, vec![("one".to_string(), 1), ("end".to_string(), out.pages)]);
        let pdf = String::from_utf8_lossy(&out.pdf);
        for needle in ["/StructTreeRoot", "/Outlines", "/Lang", "A book"] { assert!(pdf.contains(needle), "the PDF lacks {needle}"); }
        if let Ok(dir) = std::env::var("LFM_PDF_OUT") { std::fs::write(format!("{dir}/book.pdf"), &out.pdf).unwrap(); }
    }

    /// In print, chapters open on right-hand pages after a blank where needed, the count is even,
    /// and the PDF is plain: no outline, no link annotations.
    #[test]
    fn a_paperback_opens_chapters_on_the_right_and_ends_even() {
        let html = format!("{HEAD}<section id=title class=nonumber><h1>A book</h1><p><a href=\"#two\">Two</a></p></section>{}{}</body></html>", chapter("one", "chapter", 3), chapter("two", "chapter", 3));
        let out = print(&html, Profile::Paperback);
        assert_eq!(out.error, None);
        assert_eq!(out.starts, vec![("title".to_string(), 1), ("one".to_string(), 3), ("two".to_string(), 5)]);
        assert_eq!(out.leaves.iter().filter(|l| **l == Leaf::Blank).count(), 3);
        assert_eq!(out.pages % 2, 0);
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert!(!pdf.contains("/Outlines") && !pdf.contains("/Link"), "a paperback is plain");
        // On screen the same book has no blank pages, and its link opens chapter two's page.
        let screen = print(&html, Profile::Screen);
        assert_eq!(screen.starts, vec![("title".to_string(), 1), ("one".to_string(), 2), ("two".to_string(), 3)]);
        assert!(String::from_utf8_lossy(&screen.pdf).contains("/Link"));
        assert!(screen.unlinked.is_empty());
    }

    /// What the CSS keeps whole (and a figure) moves to the next page whole.
    #[test]
    fn what_the_css_keeps_whole_is_never_split() {
        let html = format!("{HEAD}<style>.box{{break-inside:avoid}}</style><section><p>{}</p><div class=box><p>{}</p><p>{}</p></div></section></body></html>", words(900, 1), words(60, 2), words(60, 3));
        let out = print(&html, Profile::Screen);
        assert_eq!(out.error, None);
        let block = out.bands[0].iter().find(|b| b.para.is_none() && b.bottom - b.top > 50.0).expect("the box is one band");
        assert!(out.leaves.iter().any(|l| matches!(*l, Leaf::Cut { top, bottom, .. } if top <= block.top + 0.01 && block.bottom <= bottom + 0.01)));
    }

    #[test]
    fn running_text_is_drawn_with_its_text_and_filled_numbers() {
        let html = format!("{HEAD}<section><p>{}</p></section></body></html>", words(900, 4));
        let (base, _) = (std::env::temp_dir(), ());
        let book = |running: Option<Running>| paginate(&Book { html: &html, base: base.to_str().unwrap(), lang: "en", title: "A book", author: "", size: [396.0, 612.0], margins: MARGINS, profile: Profile::Screen, numbers: false, running });
        let plain = book(None);
        let run = book(Some(Running { header: "Riverside Allotment Society".into(), footer: "{page} / {pages}".into(), size: 8.5, color: [91, 95, 102], distance: 31.2, bare_first: true }));
        assert_eq!(run.error, None);
        assert!(run.pages > 1);
        assert_eq!(run.untexted, 0);
        assert_eq!(plain.pages, run.pages);
        assert_ne!(plain.pdf, run.pdf);
    }
}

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
//! own culling keeps a page's work to what is on it, and its text band to its share's lines; and
//! replayed with those lines only, on a thread of its own while the next page paints.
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
use krilla::tagging::{Artifact, ArtifactType, ContentTag, Tag, TagGroup, TagKind, TagTree};
use krilla::text::{GlyphId, KrillaGlyph};
use krilla::Document;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::sync::Arc;

#[derive(Deserialize)]
struct Request { book: BookIn, resources: crate::resource::Inputs }

#[derive(Deserialize, Clone, Copy, PartialEq, Debug)]
#[serde(rename_all = "lowercase")]
pub(crate) enum Profile { Screen, Paperback }

/// Margins in points; `inner` is at the binding (left on right-hand pages). On screen there is no
/// binding: `inner` is the left margin of every page.
#[derive(Deserialize, Clone, Copy)]
pub(crate) struct Margins { pub(crate) top: f32, pub(crate) bottom: f32, pub(crate) inner: f32, pub(crate) outer: f32 }

/// A document's running text (spec/document.md 7.3): a header at the left of the top margin and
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
    /// The header and footer of even-numbered pages, when they differ from the odd ones'.
    #[serde(default)]
    pub(crate) header_even: Option<String>,
    #[serde(default)]
    pub(crate) footer_even: Option<String>,
    /// Header and footer at the outer edge: right on odd pages, left on even ones.
    #[serde(default)]
    pub(crate) mirror: bool,
}

/// The paper's page layout (spec/paper.md 5), each part opt-in; all off is the book's paginator
/// as it was. `columns`: 1, or 2 with `column_gap` points between them (default 18), elements of
/// class `span` laid out at the full width and placed at the page's top. `footnotes`: every
/// `aside.footnote` leaves the flow and is set at the foot of the column that holds its first
/// reference (`a.fnref` linking to it). `floats`: every `.float` leaves the flow and is placed at
/// the top of a column (of the page, when it also has class `span`) on or after the one holding its
/// reference (`data-ref`, the referencing element's id; its own place in the source without one).
/// `line_numbers`: every that many lines numbered in the margin, as artifacts.
#[derive(Deserialize, Clone, Copy, Default, Debug)]
pub(crate) struct Layout {
    #[serde(default)]
    pub(crate) columns: u8,
    #[serde(default)]
    pub(crate) column_gap: f32,
    #[serde(default)]
    pub(crate) footnotes: bool,
    #[serde(default)]
    pub(crate) floats: bool,
    #[serde(default)]
    pub(crate) line_numbers: u32,
}

impl Layout {
    /// No part asked for: one slice a page, cut as books always were.
    fn plain(&self) -> bool { self.columns <= 1 && !self.footnotes && !self.floats && self.line_numbers == 0 }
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
    #[serde(default)]
    layout: Layout,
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
    pub(crate) layout: Layout,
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
    /// With a layout: the page (from 0) each element with an id landed on.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) ids: HashMap<String, usize>,
    /// Each page's `{section}`, when the running text asks for it.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) titles: Vec<String>,
}

/// A page of the book: blank, a share of a section's column, in CSS px from the column's top, or
/// (with a [`Layout`]) a page assembled from several slices.
#[derive(Clone, Debug, PartialEq)]
pub(crate) enum Leaf { Blank, Cut { section: usize, top: f64, bottom: f64, first: bool }, Laid(Laid) }

/// What a slice of a laid-out page shows.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Kind { Flow, Float, Note, Span }

/// A share of one layout (`doc` 0: the column's; 1: the full width's, for `span` elements), from
/// `top` to `bottom` of it, set at `x`, `y` in the text block; all in CSS px.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct Slice { pub(crate) doc: usize, pub(crate) kind: Kind, pub(crate) top: f64, pub(crate) bottom: f64, pub(crate) x: f64, pub(crate) y: f64 }

/// A page assembled from slices, with the rules above its footnotes (`x`, `y`, width) and its line
/// numbers (the number, the column's left edge and width, the line's top and foot on the page, and
/// whether it stands in the right margin), in CSS px of the text block.
#[derive(Clone, Debug, PartialEq, Default)]
pub(crate) struct Laid {
    pub(crate) section: usize,
    pub(crate) first: bool,
    pub(crate) slices: Vec<Slice>,
    pub(crate) rules: Vec<[f64; 3]>,
    pub(crate) numbers: Vec<(usize, f64, f64, f64, f64, bool)>,
}

impl Leaf {
    fn section(&self) -> Option<usize> { match self { Leaf::Blank => None, Leaf::Cut { section, .. } => Some(*section), Leaf::Laid(l) => Some(l.section) } }
}

/// The book's folder, served to Blitz: `file:` URLs inside it and `data:` URLs; anything else
/// (the network, files beside the folder) is refused, so a book prints the same on every machine.
struct FolderNet { root: PathBuf, files: Arc<crate::resource::Resources> }

impl FolderNet {
    fn read(&self, url: &str) -> Result<Vec<u8>, String> {
        if let Some(bytes) = data_url(url) { return Ok(bytes); }
        let path = url::Url::parse(url).ok().filter(|u| u.scheme() == "file").and_then(|u| u.to_file_path().ok())
            .ok_or_else(|| "not a file of the book".to_string())?;
        if !path.starts_with(&self.root) { return Err("outside the book's folder".into()); }
        self.files.get(&path).map(<[u8]>::to_vec).ok_or_else(|| "missing book asset".to_owned())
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

/// A link on a page: where it is, where it goes, its text and its URL when it leaves the book.
type PageLink = (KRect, krilla::destination::XyzDestination, String, Option<String>);

/// What [lay_out] answers: the leaves, each section's id with its first page, each section's
/// bands, and each page's column tops and bottoms.
type LaidOut = (Vec<Leaf>, Vec<(String, usize)>, Vec<Vec<Band>>, Vec<(f64, f64)>);

/// The bands of an element's box, at `top` (its border box's top in the column), into `out`. What
/// `skip` names leaves the flow: its border box goes to `holes` with its top margin, and no bands.
#[allow(clippy::too_many_arguments)]
fn bands_of(doc: &BaseDocument, id: NodeId, top: f64, page: f64, skip: &HashSet<NodeId>, holes: &mut Vec<(f64, f64, f64)>, out: &mut Vec<Band>) {
    let Some(node) = doc.get_node(id) else { return };
    let height = node.final_layout().size.height as f64;
    if skip.contains(&id) {
        holes.push((top, top + height, node.final_layout().margin.top as f64));
        return;
    }
    let name = node.element_data().map(|e| &*e.name.local);
    // Replaced content, figures and rows are never split; neither is what the CSS keeps whole,
    // unless it is taller than a page, where it has to break.
    let kept = node.primary_styles().is_some_and(|s| s.get_box().break_inside != style::values::specified::box_::BreakWithin::Auto);
    let atomic = matches!(name, Some("img" | "svg" | "video" | "canvas" | "iframe" | "object" | "picture" | "figure" | "tr" | "math")) || kept;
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
                bands_of(doc, child, top + y, page, skip, holes, out);
            }
        }
        // An empty box with a height (a rule, a spacer) is a band of its own.
        _ => if height > 0.0 { out.push(Band { top, bottom: top + height, para: None, heading: false }) },
    }
}

/// How far neighbouring bands overlap by rounding alone: Parley and Taffy round the edges of line
/// boxes and blocks each on its own, so a line 20.5 px tall spans 21 whole pixels and reaches one
/// into the next. Inside a line's half-leading, so no glyph is cut where a page ends there.
const ROUNDING: f64 = 1.01;

/// Bands sorted top to bottom, overlapping ones merged: side-by-side content (table cells,
/// columns, floats) breaks only where all of it does. A merged band is no single paragraph's line,
/// and a heading only when all of it is. Neighbours that overlap by [`ROUNDING`] are not merged:
/// the lower band starts where the upper one ends.
fn merged(mut bands: Vec<Band>) -> Vec<Band> {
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
/// from the bottom edge and at the right margin (both at the outer edge with `mirror`). `{section}`
/// is the title of the last `h1` begun on the page or before; even pages take their own text when
/// given.
#[allow(clippy::too_many_arguments)]
fn running(s: &mut Surface, face: &mut Folio, shared: &mut Shared, number: usize, pages: usize, section: &str, book: &Book, r: &Running) {
    let fill = |t: &str| t.replace("{page}", &number.to_string()).replace("{pages}", &pages.to_string()).replace("{section}", section);
    let even = number.is_multiple_of(2);
    let (header, footer) = if even { (r.header_even.as_ref().unwrap_or(&r.header), r.footer_even.as_ref().unwrap_or(&r.footer)) } else { (&r.header, &r.footer) };
    let [w, h] = book.size;
    let m = book.margins;
    // The text block's edges on this page.
    let left = margin_left(book, number - 1);
    let right = w - (m.inner + m.outer - left);
    for (text, header) in [(fill(header), true), (fill(footer), false)] {
        if text.trim().is_empty() { continue; }
        let Some((font, glyphs, width)) = face.shape_text(&text) else { continue };
        let Some(font) = shared.font(&font, &[]) else { continue };
        // A line's top sits about 0.8 em above its baseline, its foot 0.2 em below.
        let y = if header { r.distance + face.size * 0.8 } else { h - r.distance - face.size * 0.2 };
        let x = match (r.mirror, header) {
            (true, _) if even => left,
            (true, _) => right - width,
            (false, true) => m.inner,
            (false, false) => w - m.outer - width,
        };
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
#[cfg(test)]
fn paginate(book: &Book) -> BookOut {
    paginate_with(book, Arc::default())
}

fn paginate_with(book: &Book, files: Arc<crate::resource::Resources>) -> BookOut {
    let fail = |e: String| BookOut { error: Some(e), ..Default::default() };
    let root = PathBuf::from(book.base);
    let Ok(base) = url::Url::from_directory_path(&root) else { return fail(format!("the book's folder {} is no folder", book.base)) };
    let [pw, ph] = book.size;
    let m = book.margins;
    let layout = book.layout;
    // The text block, in CSS px: its width and each page's height; and the column's width.
    let (cw, ch) = ((pw - m.inner - m.outer) / PT_PER_PX, (ph - m.top - m.bottom) / PT_PER_PX);
    if !(cw >= 1.0 && ch >= 1.0) { return fail("the margins leave no room for text".into()); }
    let two = layout.columns >= 2;
    let colw = if two { (cw - if layout.column_gap > 0.0 { layout.column_gap } else { 18.0 } / PT_PER_PX) / 2.0 } else { cw };
    if colw.partial_cmp(&1.0).is_none_or(|o| o.is_lt()) { return fail("the column gap leaves no room for text".into()); }
    let Some(page_size) = KSize::from_wh(pw, ph) else { return fail("the page has no size".into()) };
    // A PDF keeps the geometry as laid out (no snapping to a screen's pixels), and the painter
    // records each run's text for the tags and paints a page's lines only; all are put back however
    // this returns.
    struct Restore;
    impl Drop for Restore { fn drop(&mut self) { blitz_paint::set_pixel_snap(true); blitz_paint::set_run_text(false); blitz_paint::set_text_band(None); } }
    let _restore = Restore;
    blitz_paint::set_pixel_snap(false);
    prefs();
    let net = Arc::new(FolderNet { root, files });
    // The column's layout, and in two columns the full width's, for what spans both.
    let open = |width: f32| {
        let mut doc = HtmlDocument::from_html(book.html, DocumentConfig {
            base_url: Some(base.to_string()),
            net_provider: Some(net.clone() as Arc<dyn NetProvider>),
            font_ctx: Some(font_context()),
            viewport: Some(Viewport::new(width.round() as u32, ch.round() as u32, 1.0, ColorScheme::Light)),
            media_type: Some(style::media_queries::MediaType::print()),
            ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        doc
    };
    // A book's paragraphs are shaped on every core the engines may use: they are most of its
    // layout, and nothing else runs on this thread meanwhile.
    let spread = blitz_dom::lfm_spread::spread(crate::util::cores().saturating_sub(1));
    let mut docs: Vec<HtmlDocument> = vec![open(colw)];
    if two { docs.push(open(cw)); }
    drop(spread);
    if net.files.pending().is_some() { return BookOut::default(); }
    let widths: Vec<u32> = [colw, cw].iter().take(docs.len()).map(|w| w.round() as u32).collect();
    let sections: Vec<NodeId> = docs[0].query_selector_all("body > section").unwrap_or_default().into_iter().collect();
    if sections.is_empty() { return fail("the book has no sections".into()); }
    let page = ch as f64;

    // The pages: each section's share of the column, blank pages where a chapter must open on the
    // right, and one at the end of a paperback with an odd count.
    let mut leaves: Vec<Leaf> = Vec::new();
    let mut starts: Vec<(String, usize)> = Vec::new();
    let mut columns: Vec<Vec<Band>> = Vec::new();
    // The column's stretches whose content the full width's layout shows.
    let mut span_holes: Vec<(f64, f64)> = Vec::new();
    if layout.plain() {
        let doc = &docs[0];
        for (k, &id) in sections.iter().enumerate() {
            let Some(node) = doc.get_node(id) else { continue };
            let top = node.absolute_position(0.0, 0.0).y as f64;
            let bottom = top + node.final_layout().size.height as f64;
            let mut bands = Vec::new();
            bands_of(doc, id, top, page, &HashSet::new(), &mut Vec::new(), &mut bands);
            if book.profile == Profile::Paperback && has_class(doc, id, "chapter") && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }
            if let Some(name) = node.attr(blitz_dom::local_name!("id")) { starts.push((name.to_string(), leaves.len() + 1)); }
            let bands = merged(bands);
            for (n, (t, b)) in cut(&bands, top, bottom, page).into_iter().enumerate() {
                leaves.push(Leaf::Cut { section: k, top: t, bottom: b, first: n == 0 });
            }
            columns.push(bands);
        }
        if book.profile == Profile::Paperback && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }
    } else {
        let refs: Vec<&BaseDocument> = docs.iter().map(|d| &**d).collect();
        (leaves, starts, columns, span_holes) = lay_out(&refs, &sections, page, colw as f64, cw as f64, layout, book.profile);
    }
    // Each page's slices.
    let slices_of = |l: &Leaf| -> Vec<Slice> {
        match l {
            Leaf::Blank => Vec::new(),
            Leaf::Cut { top, bottom, .. } => vec![Slice { doc: 0, kind: Kind::Flow, top: *top, bottom: *bottom, x: 0.0, y: 0.0 }],
            Leaf::Laid(l) => l.slices.clone(),
        }
    };
    let spots: Vec<(usize, Slice)> = leaves.iter().enumerate().flat_map(|(p, l)| slices_of(l).into_iter().map(move |s| (p, s))).collect();
    // Where on which page a height of a layout is (page, x and y in the text block): in the float,
    // note or full-width slice that holds it, or in the column's flow, the last share that starts at
    // or above it. The column's stretches the full width shows are not in it.
    let place = |doc: usize, x: f64, y: f64| -> Option<(usize, f64, f64)> {
        let at = |(p, s): &(usize, Slice)| (*p, s.x + x, s.y + y - s.top);
        if let Some(hit) = spots.iter().find(|(_, s)| s.doc == doc && s.kind != Kind::Flow && s.top <= y + 0.5 && y < s.bottom + 0.5) { return Some(at(hit)); }
        if doc != 0 || span_holes.iter().any(|&(t, b)| t <= y && y < b) { return None; }
        spots.iter().rev().find(|(_, s)| s.doc == 0 && s.kind == Kind::Flow && s.top <= y + 0.5).map(at)
    };
    let find_id = |doc: &BaseDocument, id: &str| doc.query_selector(&format!("[id=\"{}\"]", id.replace('\\', "\\\\").replace('"', "\\\""))).ok().flatten();
    // Links, read before the viewport scrolls; placed on screen only. The full width's layout
    // answers only for what it shows.
    let mut unlinked: Vec<String> = Vec::new();
    let mut links: HashMap<usize, Vec<PageLink>> = HashMap::new();
    for (d, doc) in docs.iter().enumerate() {
        let (found, missing) = links_of(doc);
        if d == 0 { unlinked.extend(missing); }
        for l in found {
            let Some((p, x, y)) = place(d, l.rect[0], l.rect[1]) else { if d == 0 && !span_holes.iter().any(|&(t, b)| t <= l.rect[1] && l.rect[1] < b) { unlinked.push(l.id); } continue };
            let target = place(d, l.target[0], l.target[1]).or_else(|| {
                if l.uri.is_some() { return None; }
                docs.iter().enumerate().filter(|&(e, _)| e != d).find_map(|(e, other)| {
                    let r = crate::pdf::rect_of(other, find_id(other, &l.id)?)?;
                    place(e, r[0], r[1])
                })
            });
            let Some((tp, _, ty)) = target else { unlinked.push(l.id); continue };
            if book.profile == Profile::Paperback { continue; }
            let left = margin_left(book, p);
            let Some(rect) = KRect::from_xywh(left + x as f32 * PT_PER_PX, m.top + y as f32 * PT_PER_PX, l.rect[2] as f32 * PT_PER_PX, l.rect[3] as f32 * PT_PER_PX) else { continue };
            let dest = krilla::destination::XyzDestination::new(tp, KPoint::from_xy(0.0, m.top + ty as f32 * PT_PER_PX));
            links.entry(p).or_default().push((rect, dest, l.text.trim().to_string(), l.uri));
        }
    }
    // Each page's section title, for running heads: the last `h1` begun on it or before.
    let titled = book.running.as_ref().is_some_and(|r| [Some(&r.header), Some(&r.footer), r.header_even.as_ref(), r.footer_even.as_ref()].into_iter().flatten().any(|t| t.contains("{section}")));
    let mut titles: Vec<String> = vec![String::new(); leaves.len()];
    if titled {
        let mut heads: Vec<(usize, f64, String)> = Vec::new();
        for (d, doc) in docs.iter().enumerate() {
            for h in doc.query_selector_all("h1").unwrap_or_default() {
                let Some(r) = crate::pdf::rect_of(doc, h) else { continue };
                // Near its foot: a heading's padding above may stay on the page before, its line
                // never does.
                let Some((p, _, y)) = place(d, r[0], r[1] + r[3] - (r[3] / 2.0).min(4.0)) else { continue };
                let text = doc.get_node(h).map(|n| n.text_content().split_whitespace().collect::<Vec<_>>().join(" ")).unwrap_or_default();
                heads.push((p, y, text));
            }
        }
        heads.sort_by(|a, b| (a.0, a.1).partial_cmp(&(b.0, b.1)).unwrap_or(std::cmp::Ordering::Equal));
        let mut it = heads.into_iter().peekable();
        let mut current = String::new();
        for (p, t) in titles.iter_mut().enumerate() {
            while let Some((_, _, text)) = it.next_if(|h| h.0 <= p) { current = text; }
            t.clone_from(&current);
        }
    }

    // Where each element with an id landed (what the tests read).
    let mut ids: HashMap<String, usize> = HashMap::new();
    if cfg!(test) && !layout.plain() {
        for (d, doc) in docs.iter().enumerate() {
            for e in doc.query_selector_all("[id]").unwrap_or_default() {
                let (Some(name), Some(r)) = (doc.get_node(e).and_then(|n| n.attr(blitz_dom::local_name!("id"))), crate::pdf::rect_of(doc, e)) else { continue };
                if let Some((p, _, _)) = place(d, r[0], r[1] + (r[3] / 2.0).min(4.0)) { ids.entry(name.to_string()).or_insert(p); }
            }
        }
    }

    // The faces of the page furniture: page numbers; the running text, the body's font at the
    // running size, in the running colour; line numbers and the rules above footnotes, the body's
    // font, smaller, in its colour.
    let folio_face = if book.numbers { Folio::of(&docs[0]) } else { None };
    let running_face = book.running.as_ref().and_then(|r| {
        let mut f = Folio::of(&docs[0])?;
        f.size = r.size;
        f.color = (krilla::color::rgb::Color::new(r.color[0], r.color[1], r.color[2]), 1.0);
        Some(f)
    });
    let small_face = if layout.plain() { None } else { Folio::of(&docs[0]).map(|mut f| { f.size *= 0.8; f }) };
    let nonumber: Vec<bool> = sections.iter().map(|&id| has_class(&docs[0], id, "nonumber")).collect();
    // The outline: each section's first heading, at its first page.
    let outline: Vec<(String, usize)> = if book.profile != Profile::Screen { Vec::new() } else {
        sections.iter().enumerate().filter_map(|(k, &id)| {
            let h1 = first_named(&docs[0], id, "h1")?;
            let p = leaves.iter().position(|l| l.section() == Some(k))?;
            Some((docs[0].get_node(h1).map(|n| n.text_content().split_whitespace().collect::<Vec<_>>().join(" ")).unwrap_or_default(), p))
        }).collect()
    };

    // The pages are written into the PDF on a thread of their own while the next are painted here:
    // painting and writing each take about a third of a book's time, and now overlap.
    // The layouts stay on this thread and Krilla's document on that one; what writing asks of the
    // layouts (the alternative texts, the block and tag of each run) travels with each page.
    let written = std::thread::scope(|scope| {
        let (pages, painted) = std::sync::mpsc::sync_channel::<Painted>(2);
        let writer = scope.spawn(|| {
            let faces = Faces { folio: folio_face, running: running_face, small: small_face };
            write(painted, &leaves, links, &titles, &nonumber, &outline, sections.len(), faces, book, page_size)
        });
        blitz_paint::set_run_text(true);
        let mut described: HashSet<(usize, NodeId)> = HashSet::new();
        for leaf in leaves.iter().filter(|l| !matches!(l, Leaf::Blank)) {
            let mut page = Painted { slices: Vec::new(), kinds: Vec::new() };
            for sl in slices_of(leaf) {
                let doc = &mut docs[sl.doc];
                doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: sl.top });
                let mut rec = Recorder::new();
                // The lines replay keeps (its cut): the paragraphs that run over onto the pages
                // before and after paint only their lines on this one.
                blitz_paint::set_text_band(Some((0.0, sl.bottom - sl.top)));
                blitz_paint::paint_scene(&mut rec, doc, 1.0, widths[sl.doc], (sl.bottom - sl.top).ceil() as u32 + 1, 0, 0);
                let doc = &docs[sl.doc];
                let alt: HashSet<NodeId> = rec.figures.iter().flatten().copied().filter(|&n| alt_of(doc, n).is_some()).collect();
                let blocks: HashMap<NodeId, NodeId> = rec.texts.iter().flatten().map(|t| (t.node, block_of(doc, t.node).0)).collect();
                for &key in blocks.values().chain(&alt) {
                    if !described.insert((sl.doc, key)) { continue; }
                    let tag: TagKind = if is_figure(doc, key) {
                        Tag::Figure(alt_of(doc, key)).into()
                    } else {
                        match block_of(doc, key).1 {
                            Some(l) => Tag::Hn(std::num::NonZeroU16::new(l).unwrap_or(std::num::NonZeroU16::MIN), heading_title(doc, key)).into(),
                            None => Tag::P.into(),
                        }
                    };
                    page.kinds.push(((sl.doc, key), tag));
                }
                page.slices.push(PaintedSlice { doc: sl.doc, rec, x: sl.x, y: sl.y, height: sl.bottom - sl.top, alt, blocks });
            }
            // The writer only stops early by panicking; joining it passes the panic on.
            if pages.send(page).is_err() { break; }
        }
        drop(pages);
        writer.join().unwrap_or_else(|e| std::panic::resume_unwind(e))
    });
    match written {
        Ok((bytes, untexted)) => BookOut { pages: leaves.len(), starts, unlinked, pdf: bytes, leaves, bands: columns, untexted, ids, titles, ..Default::default() },
        Err(e) => fail(e),
    }
}

/// A page as painted, with what writing it asks of the layouts.
struct Painted {
    slices: Vec<PaintedSlice>,
    /// The tag of each block and figure first painted on this page, by layout and node.
    kinds: Vec<((usize, NodeId), TagKind)>,
}

/// One slice of a page, painted: its layout, its recording, its place in the text block (CSS px)
/// and its height; the figures it paints that have an alternative text, and the block each run of
/// text it paints belongs to.
struct PaintedSlice { doc: usize, rec: Recorder, x: f64, y: f64, height: f64, alt: HashSet<NodeId>, blocks: HashMap<NodeId, NodeId> }

/// The faces of the page furniture (see `paginate_with`).
struct Faces { folio: Option<Folio>, running: Option<Folio>, small: Option<Folio> }

/// The PDF of a book's pages, painted elsewhere and received in order (every leaf but the blank
/// ones), and the number of glyph runs written without their text.
#[allow(clippy::too_many_arguments)]
fn write(painted: std::sync::mpsc::Receiver<Painted>, leaves: &[Leaf], mut links: HashMap<usize, Vec<PageLink>>, titles: &[String], nonumber: &[bool], outline: &[(String, usize)], sections: usize, faces: Faces, book: &Book, page_size: KSize) -> Result<(Vec<u8>, usize), String> {
    let m = book.margins;
    let Faces { folio: mut folio_face, running: mut running_face, small: mut small_face } = faces;
    // The screen PDF is validated as PDF/UA-1; the paperback is the printer's file, without the
    // outline UA asks for (KDP wants it plain).
    let mut pdf = Document::new_with(settings(book.profile == Profile::Screen));
    let mut shared = Shared::default();
    let total = leaves.len();
    // The tag tree: a section per top-level section, holding its blocks in reading order, a block
    // whose lines run over a page break one element.
    #[derive(Default)]
    struct Tags { blocks: Vec<TagGroup>, index: HashMap<(usize, NodeId), usize>, links: Vec<TagGroup> }
    let mut groups: Vec<Tags> = (0..sections).map(|_| Tags::default()).collect();
    let mut kinds: HashMap<(usize, NodeId), TagKind> = HashMap::new();
    let mut untexted = 0;
    for (p, leaf) in leaves.iter().enumerate() {
        let mut out = pdf.start_page_with(krilla::page::PageSettings::new(page_size));
        let (section, first) = match leaf { Leaf::Blank => { out.finish(); continue } Leaf::Cut { section, first, .. } => (*section, *first), Leaf::Laid(l) => (l.section, l.first) };
        // The painter only stops early by panicking, which its thread passes on.
        let Ok(page) = painted.recv() else { return Err("the book's pages stopped painting".into()) };
        kinds.extend(page.kinds);
        let mut s = out.surface();
        let left = margin_left(book, p);
        let mut marked = Vec::new();
        for sl in page.slices {
            s.push_transform(&KTransform::from_row(PT_PER_PX, 0.0, 0.0, PT_PER_PX, left + sl.x as f32 * PT_PER_PX, m.top + sl.y as f32 * PT_PER_PX));
            let replayed = replay(&mut s, sl.rec, &mut shared, &|node| sl.alt.contains(&node), Some((0.0, sl.height)));
            s.pop();
            untexted += replayed.untexted + replayed.misplaced;
            marked.extend(replayed.marked.into_iter().map(|k| match k {
                Marked::Text(node, id) => ((sl.doc, sl.blocks.get(&node).copied().unwrap_or(node)), id),
                Marked::Figure(node, id) => ((sl.doc, node), id),
            }));
        }
        if let (Leaf::Laid(l), Some(f)) = (leaf, small_face.as_mut()) { furniture(&mut s, f, &mut shared, l, left, m.top); }
        let numbered = !(first && nonumber[section]);
        if numbered && let Some(f) = folio_face.as_mut() { folio(&mut s, f, &mut shared, p + 1, book); }
        if let (Some(r), Some(f)) = (book.running.as_ref(), running_face.as_mut())
            && !(p == 0 && r.bare_first)
        {
            running(&mut s, f, &mut shared, p + 1, total, &titles[p], book, r);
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
        for (key, id) in marked {
            let at = *index.entry(key).or_insert_with(|| {
                blocks.push(TagGroup::new(kinds.get(&key).cloned().unwrap_or_else(|| Tag::P.into())));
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
        let mut o = krilla::outline::Outline::new();
        for (title, p) in outline {
            o.push_child(krilla::outline::OutlineNode::new(title.clone(), krilla::destination::XyzDestination::new(*p, KPoint::from_xy(0.0, 0.0))));
        }
        pdf.set_outline(o);
    }
    pdf.finish().map(|bytes| (bytes, untexted)).map_err(|e| failure(&e))
}

/// A laid-out page's furniture, as artifacts: the short rule above each column's footnotes, and
/// the line numbers, left of the column (right of the right-hand one). `left`, `top`: the text
/// block's corner in points.
fn furniture(s: &mut Surface, face: &mut Folio, shared: &mut Shared, l: &Laid, left: f32, top: f32) {
    let fill = KFill { paint: face.color.0.into(), opacity: krilla::num::NormalizedF32::ONE, rule: FillRule::NonZero };
    let pt = |v: f64| v as f32 * PT_PER_PX;
    for &[x, y, w] in &l.rules {
        let mut b = krilla::geom::PathBuilder::new();
        let Some(r) = KRect::from_xywh(left + pt(x), top + pt(y) - 0.25, pt(w), 0.5) else { continue };
        b.push_rect(r);
        let Some(path) = b.finish() else { continue };
        s.start_tagged(ContentTag::Artifact(Artifact::new(ArtifactType::Other, None)));
        s.set_fill(Some(fill.clone()));
        s.set_stroke(None);
        s.draw_path(&path);
        s.end_tagged();
    }
    for &(n, x, w, line_top, line_foot, right) in &l.numbers {
        let text = n.to_string();
        let Some((font, glyphs, width)) = face.shape(&text) else { continue };
        let Some(font) = shared.font(&font, &[]) else { continue };
        // Set 6 pt off the column, its digits' middle at the line's middle.
        let gx = if right { left + pt(x + w) + 6.0 } else { left + pt(x) - 6.0 - width };
        let gy = top + pt((line_top + line_foot) / 2.0) + face.size * 0.35;
        s.start_tagged(ContentTag::Artifact(Artifact::new(ArtifactType::LineNumber, None)));
        s.set_fill(Some(fill.clone()));
        s.set_stroke(None);
        s.draw_glyphs(KPoint::from_xy(gx, gy), &glyphs, font, &text, face.size, false);
        s.end_tagged();
    }
}

// The paper's paginator (spec/paper.md 5): pages assembled from several slices. A section's
// column is read as bands as above, without what leaves the flow (footnotes, floats, and in two
// columns the full-width `span` elements): those are holes, cut out of the column, which is then
// measured in "flow" heights that run on over the holes. Each column of a page is a frame, filled
// by `fill`: the floats waiting for it at its top, then the flow as far as it fits together with
// the notes its lines reference, then those notes at its foot.

/// Below a float, in CSS px.
const FLOAT_GAP: f64 = 12.0;
/// Above a column's footnotes, with the rule in its middle.
const NOTE_SEP: f64 = 14.0;
/// Between two footnotes.
const NOTE_GAP: f64 = 3.0;
const EPS: f64 = 0.01;

/// A float or a full-width element, as laid out in its document (`doc` 1 when `wide`).
#[derive(Clone, Copy, Debug)]
struct Fig { doc: usize, top: f64, bottom: f64, wide: bool }

/// A footnote in the column's layout: its top, its height and where its lines end (from its top),
/// where it may be continued on the next page.
#[derive(Clone, Debug)]
struct Note { top: f64, h: f64, cuts: Vec<f64> }

#[derive(Clone, Copy, Debug, PartialEq)]
enum Item { Note(usize), Fig(usize) }

/// Where an item is first referenced: the band holding the reference and its flow height.
#[derive(Clone, Copy, Debug)]
struct Anchor { band: usize, v: f64, item: Item }

/// A section of the column: its bands and anchors in flow heights, and the real stretches of the
/// column the flow is made of (each with the flow height it starts at).
struct Sec { bands: Vec<Band>, anchors: Vec<Anchor>, segs: Vec<(f64, f64, f64)>, top: f64, bottom: f64 }

impl Sec {
    /// A column height as a flow height: in a hole, where the hole was.
    fn flow_of(&self, y: f64) -> f64 {
        for &(v, r0, r1) in &self.segs {
            if y < r0 { return v; }
            if y < r1 { return v + (y - r0); }
        }
        self.bottom
    }
    /// The real stretches of the column between two flow heights.
    fn real(&self, a: f64, b: f64) -> Vec<(f64, f64)> {
        self.segs.iter().filter_map(|&(v, r0, r1)| {
            let (lo, hi) = (a.max(v), b.min(v + (r1 - r0)));
            (hi - lo > EPS).then_some((r0 + lo - v, r0 + hi - v))
        }).collect()
    }
}

/// Where the filling stands: the next band and the flow height the next frame starts at, the next
/// anchor not yet reached, the footnotes (and how much of each is set) still to set, and the floats
/// waiting for a column's top or a page's.
#[derive(Clone, Debug, Default, PartialEq)]
struct St { i: usize, t: f64, a: usize, carry: Vec<(usize, f64)>, col: std::collections::VecDeque<usize>, wide: std::collections::VecDeque<usize> }

impl St {
    fn done(&self, sec: &Sec) -> bool { self.i >= sec.bands.len() && self.a >= sec.anchors.len() && self.carry.is_empty() && self.col.is_empty() && self.wide.is_empty() }

    fn reach(&mut self, item: Item, figs: &[Fig]) {
        match item {
            Item::Note(n) => self.carry.push((n, 0.0)),
            Item::Fig(f) if figs[f].wide => self.wide.push_back(f),
            Item::Fig(f) => self.col.push_back(f),
        }
    }

    /// What stands before the next line (or, past the last one, anything left) is reached at once.
    fn reach_start(&mut self, sec: &Sec, figs: &[Fig]) {
        let top = sec.bands.get(self.i).map_or(f64::INFINITY, |b| b.top);
        while let Some(a) = sec.anchors.get(self.a).filter(|a| a.band == self.i && a.v <= top + 0.5) {
            self.reach(a.item, figs);
            self.a += 1;
        }
    }
}

/// One column's content: floats at its top, a stretch of flow, notes (each from and to a height of
/// its own) at its foot; `alone` when a float taller than the frame fills it.
#[derive(Clone, Debug, Default)]
struct Col { floats: Vec<usize>, flow: Option<(f64, f64)>, notes: Vec<(usize, f64, f64)> }

/// A frame `avail` px tall filled from `st`. `strict` (balancing): no float or line may be cut, or
/// there is no answer.
fn fill(sec: &Sec, figs: &[Fig], notes: &[Note], st: &St, avail: f64, strict: bool) -> Option<(Col, St)> {
    let mut st = st.clone();
    let mut fr = Col::default();
    let n = sec.bands.len();
    let fig_h = |f: usize| figs[f].bottom - figs[f].top;
    st.reach_start(sec, figs);
    let mut top = 0.0;
    while let Some(&f) = st.col.front() {
        let h = fig_h(f);
        if top + h <= avail + EPS {
            fr.floats.push(f);
            top += h + FLOAT_GAP;
            st.col.pop_front();
        } else if top == 0.0 {
            // Taller than the column: alone, cut at its foot.
            if strict { return None; }
            fr.floats.push(f);
            st.col.pop_front();
            return Some((fr, st));
        } else {
            break;
        }
    }
    let room = (avail - top).max(0.0);
    let carried: f64 = st.carry.iter().map(|&(k, off)| notes[k].h - off + NOTE_GAP).sum();
    let carry_need = if st.carry.is_empty() { 0.0 } else { NOTE_SEP + carried.min(room * 0.5) };
    // The first band that does not fit with the notes of the lines before it; a band whose note
    // fits only in part ends the frame, its note continued on the next.
    let (mut k, mut need, mut any, mut split) = (st.i, carry_need, !st.carry.is_empty(), false);
    let mut a = st.a;
    while k < n {
        let (mut nh, mut first, mut b) = (0.0, None, a);
        while let Some(an) = sec.anchors.get(b).filter(|an| an.band == k) {
            if let Item::Note(x) = an.item {
                nh += notes[x].h + NOTE_GAP;
                first.get_or_insert(notes[x].cuts.first().copied().unwrap_or(notes[x].h) + NOTE_GAP);
            }
            b += 1;
        }
        let sep = if !any && nh > 0.0 { NOTE_SEP } else { 0.0 };
        let flow = sec.bands[k].bottom - st.t;
        if flow + need + sep + nh <= room + EPS {
            need += sep + nh;
            any |= nh > 0.0;
            a = b;
            k += 1;
            continue;
        }
        if let Some(f1) = first && flow + need + sep + f1 <= room + EPS {
            k += 1;
            split = true;
        }
        break;
    }
    // The break: before band `b`, or inside a band taller than the frame.
    let end_of = |b: usize, need: f64| if b < n { sec.bands[b].top } else { sec.bottom.min(st.t + room - need).max(sec.bands.last().map_or(st.t, |l| l.bottom)).max(st.t) };
    let (b, end) = if st.i >= n {
        (n, None)
    } else if k == st.i {
        if top == 0.0 && st.carry.is_empty() {
            if sec.bands[k].bottom - st.t <= room + EPS {
                // The line fits alone; its notes go on.
                (k + 1, Some(end_of(k + 1, 0.0)))
            } else {
                if strict { return None; }
                (k, Some(st.t + room))
            }
        } else {
            (k, None)
        }
    } else {
        let b = if split || k == n { k } else { settle(&sec.bands, st.i, k) };
        (b, Some(end_of(b, need)))
    };
    let flow_h = end.map_or(0.0, |e| e - st.t);
    if let Some(e) = end { fr.flow = Some((st.t, e)); }
    // What the frame's lines reach, and past the last line everything left.
    let mut list = std::mem::take(&mut st.carry);
    let mut reached = Vec::new();
    while let Some(an) = sec.anchors.get(st.a).filter(|an| an.band < b || (b >= n && end.is_some())) {
        match an.item {
            Item::Note(x) => list.push((x, 0.0)),
            Item::Fig(f) => reached.push(f),
        }
        st.a += 1;
    }
    let note_need = if list.is_empty() { 0.0 } else { NOTE_SEP + list.iter().map(|&(x, off)| notes[x].h - off + NOTE_GAP).sum::<f64>() };
    for f in reached {
        // On this column's top when it still fits and none waits before it.
        if !figs[f].wide && st.col.is_empty() && top + fig_h(f) + FLOAT_GAP + flow_h + note_need.min(room - flow_h) <= avail + EPS {
            fr.floats.push(f);
            top += fig_h(f) + FLOAT_GAP;
        } else {
            st.reach(Item::Fig(f), figs);
        }
    }
    let mut space = avail - top - flow_h - NOTE_SEP;
    for (x, off) in list {
        if !st.carry.is_empty() { st.carry.push((x, off)); continue; }
        let rest = notes[x].h - off;
        if rest <= space + EPS {
            fr.notes.push((x, off, notes[x].h));
            space -= rest + NOTE_GAP;
        } else if let Some(c) = notes[x].cuts.iter().copied().rfind(|&c| c > off + EPS && c - off <= space + EPS) {
            fr.notes.push((x, off, c));
            st.carry.push((x, c));
        } else {
            st.carry.push((x, off));
        }
    }
    // A frame that holds nothing still sets the first note, whole: a note line taller than a page.
    if fr.floats.is_empty() && fr.flow.is_none() && fr.notes.is_empty() && !st.carry.is_empty() {
        if strict { return None; }
        let (x, off) = st.carry.remove(0);
        fr.notes.push((x, off, notes[x].h));
    }
    st.i = b;
    if let Some(e) = end { st.t = e; }
    Some((fr, st))
}

/// The pages of a book laid out with `layout`: each section's frames, page by page, and the
/// sections' bands in flow heights. `docs[0]` is the column's layout, `docs[1]` the full width's.
#[allow(clippy::too_many_arguments)]
fn lay_out(docs: &[&BaseDocument], sections: &[NodeId], page: f64, colw: f64, cw: f64, layout: Layout, profile: Profile) -> LaidOut {
    let doc = docs[0];
    let two = docs.len() > 1;
    let query = |d: &BaseDocument, sel: &str| -> Vec<NodeId> { d.query_selector_all(sel).unwrap_or_default().into_iter().collect() };
    let top_of = |d: &BaseDocument, id: NodeId| d.get_node(id).map_or(0.0, |n| n.absolute_position(0.0, 0.0).y as f64);
    let height_of = |d: &BaseDocument, id: NodeId| d.get_node(id).map_or(0.0, |n| n.final_layout().size.height as f64);
    let attr = |d: &BaseDocument, id: NodeId, name: &str| d.get_node(id).and_then(|n| n.attr(blitz_dom::LocalName::from(name))).map(str::to_string);
    let mut skip: HashSet<NodeId> = HashSet::new();
    // Notes, by id.
    let mut notes: Vec<Note> = Vec::new();
    let mut note_ids: HashMap<String, usize> = HashMap::new();
    let mut note_nodes: Vec<NodeId> = Vec::new();
    if layout.footnotes {
        for id in query(doc, "aside.footnote") {
            let top = top_of(doc, id);
            let mut lines = Vec::new();
            bands_of(doc, id, top, page, &HashSet::new(), &mut Vec::new(), &mut lines);
            let h = height_of(doc, id);
            let cuts = merged(lines).iter().map(|b| (b.bottom - top).min(h)).collect();
            if let Some(name) = attr(doc, id, "id") { note_ids.insert(name, notes.len()); }
            notes.push(Note { top, h, cuts });
            note_nodes.push(id);
            skip.insert(id);
        }
    }
    // Floats and full-width elements: each with where it stands in the column's layout (where its
    // fallback anchor is) and the id its data-ref names.
    let mut figs: Vec<Fig> = Vec::new();
    let mut fig_at: Vec<(f64, Option<String>)> = Vec::new();
    let mut span_holes: Vec<(f64, f64)> = Vec::new();
    if two {
        let wide = docs[1];
        for (here, there) in query(doc, ".span").into_iter().zip(query(wide, ".span")) {
            if skip.contains(&here) { continue; }
            let top = top_of(wide, there);
            figs.push(Fig { doc: 1, top, bottom: top + height_of(wide, there), wide: true });
            let at = top_of(doc, here);
            fig_at.push((at, attr(doc, here, "data-ref")));
            span_holes.push((at, at + height_of(doc, here)));
            skip.insert(here);
        }
    }
    if layout.floats {
        for id in query(doc, ".float") {
            if skip.contains(&id) { continue; }
            let top = top_of(doc, id);
            figs.push(Fig { doc: 0, top, bottom: top + height_of(doc, id), wide: false });
            fig_at.push((top, attr(doc, id, "data-ref")));
            skip.insert(id);
        }
    }
    // The sections: bands and holes, the flow's stretches, bands in flow heights.
    let mut secs: Vec<Sec> = Vec::new();
    let mut real_spans: Vec<(f64, f64)> = Vec::new();
    for &id in sections {
        let top = top_of(doc, id);
        let bottom = top + height_of(doc, id);
        real_spans.push((top, bottom));
        let (mut raw, mut holes) = (Vec::new(), Vec::new());
        bands_of(doc, id, top, page, &skip, &mut holes, &mut raw);
        // A hole takes its top margin with it, as far as the line above.
        let mut cut: Vec<(f64, f64)> = holes.iter().map(|&(t, b, mt)| {
            let above = raw.iter().filter(|x: &&Band| x.bottom <= t + 0.5).map(|x| x.bottom).fold(top, f64::max);
            ((t - mt.max(0.0)).max(above).min(t), b)
        }).collect();
        cut.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut segs = Vec::new();
        let (mut cur, mut v) = (top, top);
        for (h0, h1) in cut {
            let h0 = h0.clamp(top, bottom);
            if h0 > cur { segs.push((v, cur, h0)); v += h0 - cur; }
            cur = cur.max(h1.min(bottom));
        }
        if bottom > cur { segs.push((v, cur, bottom)); v += bottom - cur; }
        let mut sec = Sec { bands: Vec::new(), anchors: Vec::new(), segs, top, bottom: v };
        sec.bands = merged(raw).into_iter().map(|mut b| { b.top = sec.flow_of(b.top); b.bottom = sec.flow_of(b.bottom - EPS) + EPS; b }).collect();
        secs.push(sec);
    }
    if secs.is_empty() { return (Vec::new(), Vec::new(), Vec::new(), span_holes); }
    // Anchors: each item at its first reference, in the section holding it; an item never
    // referenced in a section, at the end of the last.
    let section_of = |y: f64| real_spans.iter().position(|&(t, b)| t <= y + 0.5 && y < b);
    let mut anchored: Vec<Option<(usize, f64)>> = vec![None; notes.len() + figs.len()];
    let put = |slot: usize, y: f64, anchored: &mut Vec<Option<(usize, f64)>>| {
        if anchored[slot].is_some_and(|(s, at)| (s, at) <= (section_of(y).unwrap_or(usize::MAX), y)) { return; }
        if let Some(s) = section_of(y) { anchored[slot] = Some((s, y)); }
    };
    if layout.footnotes {
        for a in query(doc, "a.fnref[href^='#']") {
            let Some(href) = attr(doc, a, "href") else { continue };
            let Some(&k) = note_ids.get(&href[1..]) else { continue };
            // A reference inside a note does not place it.
            if note_nodes.iter().any(|&n| is_inside(doc, a, n)) { continue; }
            // A point inside the reference: its inline box may stand a little above its line.
            if let Some(r) = crate::pdf::rect_of(doc, a) { put(k, r[1] + (r[3] / 2.0).min(4.0), &mut anchored); }
        }
    }
    for (f, (at, by)) in fig_at.iter().enumerate() {
        let target = by.as_deref().and_then(|r| doc.query_selector(&format!("[id=\"{}\"]", r.replace('\\', "\\\\").replace('"', "\\\""))).ok().flatten());
        let y = target.and_then(|t| crate::pdf::rect_of(doc, t)).map_or(*at, |r| r[1] + (r[3] / 2.0).min(4.0));
        put(notes.len() + f, y, &mut anchored);
    }
    let last = secs.len() - 1;
    for (slot, a) in anchored.into_iter().enumerate() {
        let item = if slot < notes.len() { Item::Note(slot) } else { Item::Fig(slot - notes.len()) };
        let (s, v) = match a { Some((s, y)) => (s, secs[s].flow_of(y)), None => (last, f64::INFINITY) };
        let sec = &mut secs[s];
        let band = sec.bands.partition_point(|b| b.bottom <= v + EPS);
        sec.anchors.push(Anchor { band, v, item });
    }
    for sec in &mut secs { sec.anchors.sort_by(|a, b| (a.band, a.v).partial_cmp(&(b.band, b.v)).unwrap_or(std::cmp::Ordering::Equal)); }

    // The pages.
    let ncols = if two { 2 } else { 1 };
    let col_x = [0.0, cw - colw];
    let mut leaves: Vec<Leaf> = Vec::new();
    let mut starts: Vec<(String, usize)> = Vec::new();
    let mut line_no = 0usize;
    for (k, sec) in secs.iter().enumerate() {
        let id = sections[k];
        // A section made only of what left the flow (the notes at the end) has no page of its own.
        if sec.bands.is_empty() && sec.anchors.is_empty() && sec.bottom - sec.top < 1.0 && sec.segs.len() < 2 && real_spans[k].1 - real_spans[k].0 >= 1.0 { continue; }
        if profile == Profile::Paperback && has_class(doc, id, "chapter") && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }
        if let Some(name) = attr(doc, id, "id") { starts.push((name, leaves.len() + 1)); }
        let mut st = St { t: sec.top, ..Default::default() };
        let mut first = true;
        while first || !st.done(sec) {
            let before = st.clone();
            let mut laid = Laid { section: k, first, ..Default::default() };
            // The page's top: full-width elements waiting for it.
            st.reach_start(sec, &figs);
            let mut wide_h = 0.0;
            while let Some(&f) = st.wide.front() {
                let h = figs[f].bottom - figs[f].top;
                let fits = wide_h + h <= page + EPS;
                if !fits && wide_h > 0.0 { break; }
                laid.slices.push(Slice { doc: figs[f].doc, kind: Kind::Span, top: figs[f].top, bottom: figs[f].top + h.min(page), x: 0.0, y: wide_h });
                wide_h += h + FLOAT_GAP;
                st.wide.pop_front();
                if !fits { break; }
            }
            let avail = page - wide_h;
            let mut frames: Vec<Col> = Vec::new();
            let mut height = avail;
            if avail > 1.0 {
                let mut s = st.clone();
                for _ in 0..ncols {
                    let Some((f, next)) = fill(sec, &figs, &notes, &s, avail, false) else { break };
                    frames.push(f);
                    s = next;
                }
                // The section's last page in two columns: the lowest height both columns hold
                // it all at, so they end level (the left one a line longer at most).
                if ncols == 2 && s.done(sec) {
                    let both = |x: f64| -> Option<(Vec<Col>, St)> {
                        let (f0, s0) = fill(sec, &figs, &notes, &st, x, true)?;
                        let (f1, s1) = fill(sec, &figs, &notes, &s0, x, true)?;
                        s1.done(sec).then(|| (vec![f0, f1], s1))
                    };
                    let (mut lo, mut hi, mut best) = (0.0, avail, None);
                    for _ in 0..20 {
                        let mid = (lo + hi) / 2.0;
                        match both(mid) { Some(r) => { hi = mid; best = Some((mid, r)) } None => lo = mid }
                    }
                    if let Some((x, (f, next))) = best { frames = f; s = next; height = x; }
                }
                st = s;
            }
            for (c, fr) in frames.iter().enumerate() {
                let x = col_x[c];
                let mut y = wide_h;
                for &f in &fr.floats {
                    let h = figs[f].bottom - figs[f].top;
                    laid.slices.push(Slice { doc: figs[f].doc, kind: Kind::Float, top: figs[f].top, bottom: figs[f].top + h.min(avail), x, y });
                    y += h + FLOAT_GAP;
                }
                if let Some((a, b)) = fr.flow {
                    let y0 = y;
                    for (r0, r1) in sec.real(a, b) {
                        laid.slices.push(Slice { doc: 0, kind: Kind::Flow, top: r0, bottom: r1, x, y });
                        y += r1 - r0;
                    }
                    if layout.line_numbers > 0 {
                        for band in sec.bands.iter().filter(|l| l.para.is_some() && l.top >= a - 0.5 && l.bottom <= b + 0.5) {
                            line_no += 1;
                            if line_no.is_multiple_of(layout.line_numbers as usize) {
                                laid.numbers.push((line_no, x, colw, y0 + band.top - a, y0 + band.bottom - a, c == 1));
                            }
                        }
                    }
                }
                if !fr.notes.is_empty() {
                    let total: f64 = fr.notes.iter().map(|&(_, a, b)| b - a).sum::<f64>() + NOTE_GAP * (fr.notes.len() - 1) as f64;
                    let mut ny = wide_h + height - total;
                    laid.rules.push([x, ny - NOTE_SEP / 2.0, colw / 3.0]);
                    for &(n, a, b) in &fr.notes {
                        laid.slices.push(Slice { doc: 0, kind: Kind::Note, top: notes[n].top + a, bottom: notes[n].top + b, x, y: ny });
                        ny += b - a + NOTE_GAP;
                    }
                }
            }
            leaves.push(Leaf::Laid(laid));
            first = false;
            // Nothing moved: what is left cannot be set (never seen; a guard against looping).
            if st == before { break; }
        }
    }
    if profile == Profile::Paperback && leaves.len() % 2 == 1 { leaves.push(Leaf::Blank); }
    let bands = secs.into_iter().map(|s| s.bands).collect();
    (leaves, starts, bands, span_holes)
}

/// Whether `id` is `outer` or inside it.
fn is_inside(doc: &BaseDocument, id: NodeId, outer: NodeId) -> bool {
    let mut at = Some(id);
    while let Some(n) = at {
        if n == outer { return true; }
        at = doc.get_node(n).and_then(|x| x.parent);
    }
    false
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
        size: b.size, margins: b.margins, profile: b.profile, numbers: b.numbers, running: b.running.clone(), layout: b.layout,
    };
    let files = Arc::new(crate::resource::Resources::new(req.resources, frame)?);
    let mut out = paginate_with(&book, files.clone());
    if let Some(need) = files.pending() { return crate::util::answer(&need); }
    let mut w = Writer::default();
    out.pdf_blob = w.place(out.pdf.len());
    w.finish(&out, std::iter::once(out.pdf.as_slice()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(top: f64, para: u64) -> Band { Band { top, bottom: top + 10.0, para: Some(NodeId::from_u64(para)), heading: false } }
    fn heading(top: f64) -> Band { Band { top, bottom: top + 10.0, para: Some(NodeId::from_u64(999)), heading: true } }

    /// Every box of a laid-out document, and every glyph of every line with its font: what a
    /// layout spread over helper threads must give exactly as one thread does.
    fn laid_out(html: &str, helpers: usize) -> Vec<String> {
        prefs();
        let _spread = blitz_dom::lfm_spread::spread(helpers);
        let net = Arc::new(FolderNet { root: std::env::temp_dir(), files: Arc::default() });
        let mut doc = HtmlDocument::from_html(html, DocumentConfig {
            net_provider: Some(net as Arc<dyn NetProvider>),
            font_ctx: Some(font_context()),
            viewport: Some(Viewport::new(500, 700, 1.0, ColorScheme::Light)),
            ..Default::default()
        });
        doc.handle_messages();
        doc.resolve(0.0);
        let mut out = Vec::new();
        for (id, node) in doc.tree().iter() {
            // Only elements, anonymous blocks and the document have boxes.
            if !matches!(node.data, blitz_dom::NodeData::Element(_) | blitz_dom::NodeData::AnonymousBlock(_) | blitz_dom::NodeData::Document(_)) { continue; }
            let l = node.final_layout();
            out.push(format!("{id} {:?} {:?}", l.location, l.size));
            let Some(text) = node.element_data().and_then(|e| e.inline_layout_data.as_ref()) else { continue };
            for line in text.layout.lines() {
                for item in line.items() {
                    let parley::PositionedLayoutItem::GlyphRun(run) = item else { continue };
                    let font = run.run().font().data.id();
                    let glyphs: Vec<(u32, f32, f32)> = run.positioned_glyphs().map(|g| (g.id, g.x, g.y)).collect();
                    out.push(format!("  {font} {glyphs:?}"));
                }
            }
        }
        out
    }

    /// Paragraphs in two @font-face families (one ranged to digits) and the fallback, many more
    /// than one thread is started for: shaped on helper threads, every glyph lands where one
    /// thread puts it, in the font one thread picks.
    #[test]
    fn helper_threads_lay_text_out_exactly_as_one_thread() {
        let url = |bytes: &[u8]| format!("data:font/ttf,{}", bytes.iter().map(|b| format!("%{b:02X}")).collect::<String>());
        let (serif, sans) = (crate::style::OWN[0][0], crate::style::OWN[1][0]);
        let paras: String = (0..240)
            .map(|k| {
                let words: String = (0..(20 + k % 37)).map(|w| ["quiet ", "river ", "Ünïcödé ", "1987 ", "→ ", "carried "][(k + w) % 6]).collect();
                let family = ["Body", "Digits", "nowhere"][k % 3];
                format!("<p style=\"font-family: {family}\">{words}</p>")
            })
            .collect();
        let html = format!(
            "<!doctype html><style>@font-face {{ font-family: Body; src: url({}) }} @font-face {{ font-family: Digits; src: url({}); unicode-range: U+30-39 }} @font-face {{ font-family: Digits; src: url({}) }} p {{ margin: 0 0 4px; text-align: justify }}</style><body>{paras}</body>",
            url(serif), url(sans), url(serif)
        );
        let one = laid_out(&html, 0);
        assert!(one.iter().filter(|l| l.starts_with("  ")).count() > 240, "every paragraph has its runs");
        let fonts: HashSet<&str> = one.iter().filter_map(|l| l.strip_prefix("  ")?.split(' ').next()).collect();
        assert!(fonts.len() >= 3, "both families' files and the fallback draw: {fonts:?}");
        assert!(one == laid_out(&html, 3), "three helpers lay the text out as one thread does");
        assert!(one == laid_out(&html, 1), "and so does one");
    }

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
        paginate(&Book { html, base: base.to_str().unwrap(), lang: "en", title: "A book", author: "Fox", size: [396.0, 612.0], margins: MARGINS, profile, numbers: true, running: None, layout: Layout::default() })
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
    /// column lies whole inside one page's share, but for the pixel rounding gives it.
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
                assert!(cuts.iter().any(|&(t, e)| t <= b.top + 0.01 && b.bottom <= e + ROUNDING), "line {b:?} is cut by {cuts:?}");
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
        let book = |running: Option<Running>| paginate(&Book { html: &html, base: base.to_str().unwrap(), lang: "en", title: "A book", author: "", size: [396.0, 612.0], margins: MARGINS, profile: Profile::Screen, numbers: false, running, layout: Layout::default() });
        let plain = book(None);
        let run = book(Some(Running { header: "Riverside Allotment Society".into(), footer: "{page} / {pages}".into(), size: 8.5, color: [91, 95, 102], distance: 31.2, bare_first: true, ..Default::default() }));
        assert_eq!(run.error, None);
        assert!(run.pages > 1);
        assert_eq!(run.untexted, 0);
        assert_eq!(plain.pages, run.pages);
        assert_ne!(plain.pdf, run.pdf);
    }

    fn paper(html: &str, layout: Layout, running: Option<Running>) -> BookOut {
        let base = std::env::temp_dir();
        let out = paginate(&Book { html, base: base.to_str().unwrap(), lang: "en", title: "A paper", author: "Fox", size: [396.0, 612.0], margins: MARGINS, profile: Profile::Screen, numbers: true, running, layout });
        assert_eq!(out.error, None);
        assert_eq!(out.untexted, 0);
        out
    }

    fn laid(out: &BookOut, p: usize) -> &Laid { match &out.leaves[p] { Leaf::Laid(l) => l, l => panic!("page {p} is {l:?}") } }

    fn paras(n: usize, seed: usize) -> String { (0..n).map(|k| format!("<p>{}.</p>", words(60 + k % 5 * 11, k + seed))).collect() }

    /// A footnote is set at the foot of the page that references it, under a rule, below the
    /// page's text; a note too long for the space left goes on at the next page's foot.
    #[test]
    fn a_footnote_lands_on_the_page_of_its_reference() {
        let layout = Layout { footnotes: true, ..Default::default() };
        let html = format!("{HEAD}<section>{}<p>Here<a class=fnref id=r1 href=\"#n1\">1</a> it is.</p>{}<p>Again<a class=fnref id=r2 href=\"#n2\">2</a>.</p>{}</section><section><aside class=footnote id=n1><p>1. A short note.</p></aside><aside class=footnote id=n2><p>2. {}</p></aside></section></body></html>", paras(14, 1), paras(10, 2), paras(3, 3), words(700, 5));
        let out = paper(&html, layout, None);
        let (r1, n1) = (out.ids["r1"], out.ids["n1"]);
        assert!(r1 > 0, "the reference is past the first page");
        assert_eq!(n1, r1);
        let page = laid(&out, r1);
        let note = page.slices.iter().find(|s| s.kind == Kind::Note).expect("a note slice");
        assert_eq!(page.rules.len(), 1);
        assert!(page.rules[0][1] < note.y);
        for s in page.slices.iter().filter(|s| s.kind == Kind::Flow) { assert!(s.y + s.bottom - s.top <= note.y + 0.01, "{s:?} runs into the note at {}", note.y); }
        // The long note starts on its reference's page and goes on at the next one's foot.
        let r2 = out.ids["r2"];
        assert_eq!(out.ids["n2"], r2);
        assert!(laid(&out, r2 + 1).slices.iter().any(|s| s.kind == Kind::Note), "the long note goes on");
        // Every note's slices together are the whole note, once.
        let set: f64 = out.leaves.iter().filter_map(|l| match l { Leaf::Laid(l) => Some(l), _ => None }).flat_map(|l| &l.slices).filter(|s| s.kind == Kind::Note).map(|s| s.bottom - s.top).sum();
        assert!(set > 300.0, "{set}");
        // The section holding only the notes has no page of its own.
        assert!(laid(&out, out.pages - 1).slices.iter().any(|s| s.kind != Kind::Flow || s.bottom - s.top > 20.0));
        if let Ok(dir) = std::env::var("LFM_PDF_OUT") { std::fs::write(format!("{dir}/footnotes.pdf"), &out.pdf).unwrap(); }
    }

    /// A float referenced near a full page's foot goes to the top of the next page, never before
    /// its reference; one without a reference stays where it stands in the source, or later.
    #[test]
    fn a_float_lands_at_the_top_of_the_next_page_when_it_does_not_fit() {
        let layout = Layout { floats: true, ..Default::default() };
        let html = format!("{HEAD}<section>{}<p>See <span id=r>the figure</span>.</p><div class=\"float tall\" id=f data-ref=r></div>{}<div class=\"float tall\" id=g></div>{}</section></body></html>", paras(6, 1), paras(8, 2), paras(2, 3));
        let out = paper(&html, layout, None);
        let (r, f) = (out.ids["r"], out.ids["f"]);
        assert_eq!(f, r + 1, "the float follows its reference's page");
        let page = laid(&out, f);
        let fl = page.slices.iter().find(|s| s.kind == Kind::Float).expect("a float slice");
        assert_eq!(fl.y, 0.0);
        assert!(page.slices.iter().filter(|s| s.kind == Kind::Flow).all(|s| s.y >= 300.0));
        assert!(out.ids["g"] >= f);
        // Left out of the flow: no flow slice shows the float's box.
        let floats: Vec<&Slice> = out.leaves.iter().filter_map(|l| match l { Leaf::Laid(l) => Some(l), _ => None }).flat_map(|l| &l.slices).filter(|s| s.kind == Kind::Float).collect();
        assert_eq!(floats.len(), 2);
        for l in out.leaves.iter().filter_map(|l| match l { Leaf::Laid(l) => Some(l), _ => None }) {
            for s in l.slices.iter().filter(|s| s.kind == Kind::Flow) {
                for fl in &floats { assert!(s.bottom <= fl.top + 0.5 || s.top >= fl.bottom - 0.5, "{s:?} shows {fl:?}"); }
            }
        }
    }

    /// Two columns: the title block across both at the first page's top, the text down the left
    /// column then the right one, and the last page's columns level.
    #[test]
    fn two_columns_fill_left_then_right_and_balance_at_the_end() {
        let layout = Layout { columns: 2, column_gap: 18.0, ..Default::default() };
        let html = format!("{HEAD}<section><header class=span id=title><h1>A paper across both columns</h1><p>{}</p></header>{}</section></body></html>", words(40, 9), paras(13, 1));
        let out = paper(&html, layout, None);
        assert!(out.pages >= 2, "{} pages", out.pages);
        let first = laid(&out, 0);
        let title = first.slices.iter().find(|s| s.kind == Kind::Span).expect("the title block");
        assert_eq!((title.doc, title.y), (1, 0.0));
        for p in 0..out.pages {
            let l = laid(&out, p);
            let col = |right: bool| l.slices.iter().filter(|s| s.kind == Kind::Flow && (s.x > 0.0) == right).copied().collect::<Vec<_>>();
            let (left, right) = (col(false), col(true));
            assert!(!left.is_empty() && !right.is_empty(), "page {p} fills both columns");
            assert!(left.last().unwrap().bottom <= right[0].top + 0.01, "page {p}: the left column comes first");
            if p == 0 { assert!(left.iter().all(|s| s.y > title.bottom - title.top)); }
            let height = |c: &[Slice]| c.iter().map(|s| s.bottom - s.top).sum::<f64>();
            if p + 1 == out.pages {
                let (hl, hr) = (height(&left), height(&right));
                assert!(hl >= hr - 0.5 && hl - hr < 40.0, "the last page is balanced: {hl} and {hr}");
                assert!(hl < 600.0, "the last page is not full: {hl}");
            }
        }
        if let Ok(dir) = std::env::var("LFM_PDF_OUT") { std::fs::write(format!("{dir}/columns.pdf"), &out.pdf).unwrap(); }
    }

    /// `{section}` names the last section begun on the page or before it.
    #[test]
    fn running_heads_name_sections() {
        let layout = Layout { footnotes: true, ..Default::default() };
        let html = format!("{HEAD}<section><h1>Alpha</h1>{}<h1>Beta</h1>{}</section><section><h1>Gamma</h1><p>End.</p></section></body></html>", paras(16, 1), paras(16, 2));
        let running = Running { header: "{section}".into(), header_even: Some("A paper".into()), footer: String::new(), size: 8.0, color: [0, 0, 0], distance: 30.0, mirror: true, ..Default::default() };
        let out = paper(&html, layout, Some(running));
        let t = &out.titles;
        assert_eq!(t[0], "Alpha");
        assert_eq!(t.last().unwrap(), "Gamma");
        let beta = t.iter().position(|x| x == "Beta").expect("a page in Beta");
        assert!(t[..beta].iter().all(|x| x == "Alpha") && beta > 1);
    }

    /// Every fifth line numbered, in order, beside its line.
    #[test]
    fn line_numbers_appear() {
        let layout = Layout { line_numbers: 5, ..Default::default() };
        let html = format!("{HEAD}<section>{}</section></body></html>", paras(12, 1));
        let out = paper(&html, layout, None);
        let numbers: Vec<usize> = out.leaves.iter().filter_map(|l| match l { Leaf::Laid(l) => Some(l), _ => None }).flat_map(|l| l.numbers.iter().map(|n| n.0)).collect();
        assert!(numbers.len() > 10, "{numbers:?}");
        assert!(numbers.iter().enumerate().all(|(k, &n)| n == 5 * (k + 1)), "{numbers:?}");
        let plain = print(&format!("{HEAD}<section>{}</section></body></html>", paras(12, 1)), Profile::Screen);
        assert_eq!(plain.pages, out.pages, "numbers change no break");
    }

    /// The paginator's speed on the OCaml bench's book (lib/native/print.ml): twenty chapters of
    /// 3 000 words. Run with `--ignored --nocapture` to read pages a second.
    #[test]
    #[ignore]
    fn bench_a_60_000_word_book() {
        let chapters: String = (0..20).map(|k| chapter(&k.to_string(), "chapter", 34)).collect();
        let html = format!("{HEAD}{chapters}</body></html>");
        let _ = print(&html, Profile::Screen);
        let mut times = Vec::new();
        let mut pages = 0;
        for _ in 0..5 {
            let t = std::time::Instant::now();
            let out = print(&html, Profile::Screen);
            times.push(t.elapsed().as_secs_f64());
            pages = out.pages;
        }
        times.sort_by(f64::total_cmp);
        eprintln!("{pages} pages in {:.0} ms: {:.0} pages a second", times[2] * 1000.0, pages as f64 / times[2]);
    }
}


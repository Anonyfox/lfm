//! PDFs from laid-out documents (design 6.6): a printable's edition is laid out by Blitz in the
//! print media type at its paper's size, exactly as the checks saw it; each page (a top-level
//! `<section>`) is painted into a recorded scene and replayed into Krilla. The PDF is tagged (text
//! in reading order, grouped by block, headings as headings; the rest artifacts) and validated as
//! PDF/UA-1 ([`settings`]: what it misses is the document's error, never written), carries its
//! title, language, author and outline, turns every link to `#id` into a link to the page that
//! holds it, and every link to an outside address (`http:`, `https:`, `mailto:`) into one that
//! opens it. Fonts are subset and embedded by Krilla.
//!
//! Then the proof: hayro renders the written bytes and each page is compared with Blitz's own
//! painting of it, so what ships is what was checked. The answer gives, per page, the share of
//! pixels that differ visibly.
//!
//! A document's answer: `pdf_blob`, `pages`, `proof` (one share per page, 0 to 1),
//! `preview_blobs` (a JPEG of each page asked for, in page order), or `error`.
use crate::style::{font_context, prefs, MemNet};
use crate::util::{par_map, Blob, Frame, Writer};
use anyrender::recording::RenderCommand;
use anyrender::{ImageRenderer, PaintScene, Scene};
use blitz_dom::{BaseDocument, DocumentConfig, NodeId};
use blitz_html::HtmlDocument;
use blitz_traits::net::NetProvider;
use blitz_traits::shell::{ColorScheme, Viewport};
use krilla::geom::{Path as KPath, PathBuilder, Point as KPoint, Rect as KRect, Size as KSize, Transform as KTransform};
use krilla::paint::{Fill as KFill, FillRule, LinearGradient, RadialGradient, SpreadMethod, Stop, Stroke as KStroke, StrokeDash, SweepGradient};
use krilla::surface::Surface;
use krilla::tagging::{Artifact, ArtifactType, ContentTag, Identifier, SpanTag, Tag, TagGroup, TagTree};
use krilla::text::{Font, GlyphId, KrillaGlyph};
use krilla::Document;
use kurbo::{Affine, BezPath, PathEl, Shape};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Deserialize)]
struct FileIn { url: String, data_blob: Blob }

#[derive(Deserialize)]
struct DocIn {
    html_blob: Blob,
    base: String,
    title: String,
    lang: String,
    #[serde(default)]
    author: String,
    #[serde(default)]
    subject: String,
    /// Bookmarks: each title with the page it opens (from 0).
    #[serde(default)]
    outline: Vec<(String, usize)>,
    /// The pages (from 0) to answer as JPEGs too, at the request's `preview_scale`.
    #[serde(default)]
    preview_pages: Vec<usize>,
}

#[derive(Deserialize)]
struct Request {
    files: Vec<FileIn>,
    /// The paper in CSS pixels (the viewport the edition was laid out at) and in points.
    paper_px: [u32; 2],
    paper_pt: [f32; 2],
    /// Device pixels per CSS pixel of the page images documents ask for: what listing images show.
    #[serde(default)]
    preview_scale: f64,
    docs: Vec<DocIn>,
}

#[derive(Serialize, Default)]
struct DocOut {
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    pdf_blob: Blob,
    pages: usize,
    proof: Vec<f32>,
    preview_blobs: Vec<Blob>,
    #[serde(skip)]
    pdf: Vec<u8>,
    #[serde(skip)]
    previews: Vec<Vec<u8>>,
    /// Links to #id the PDF could not place, by id: lfm reports them.
    unlinked: Vec<String>,
    /// Glyph runs written without their text (none but text shadows): what the tests hold to zero.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    untexted: usize,
    /// Glyph runs whose text ranges did not fit their text, written as artifacts: Krilla panics on
    /// them, and its surface's drop then aborts the process. The tests hold it to zero.
    #[serde(skip)]
    #[cfg_attr(not(test), allow(dead_code))]
    misplaced: usize,
}

#[derive(Serialize)]
struct Response { docs: Vec<DocOut> }

/// One document to print, its text read from the request.
struct Doc { html: String, base: String, title: String, lang: String, author: String, subject: String, outline: Vec<(String, usize)>, previews: Vec<usize> }

pub(crate) const PT_PER_PX: f32 = 0.75;

/// Image pixels per CSS pixel of what print paints as an image (a filtered layer, a plane seen
/// through a perspective): 288 dpi.
pub(crate) const PRINT_DENSITY: f64 = 3.0;

/// A recorded scene with the text of each glyph run, in order: what Krilla needs to write text.
pub(crate) struct Recorder {
    pub(crate) scene: Scene,
    pub(crate) texts: Vec<Option<blitz_paint::RunText>>,
    /// Each fill and stroke in order: the element whose image or drawing it paints, if any.
    pub(crate) figures: Vec<Option<NodeId>>,
}

impl Recorder {
    pub(crate) fn new() -> Recorder { Recorder { scene: Scene::new(), texts: Vec::new(), figures: Vec::new() } }
}

impl anyrender::RenderContext for Recorder {}

impl PaintScene for Recorder {
    fn reset(&mut self) { self.scene.reset(); self.texts.clear(); self.figures.clear(); }
    fn push_layer(&mut self, fill: peniko::Fill, blend: impl Into<peniko::BlendMode>, alpha: f32, transform: Affine, clip: &impl Shape, filter: Option<Arc<anyrender::Filter>>, backdrop_filter: Option<Arc<anyrender::Filter>>) {
        self.scene.push_layer(fill, blend, alpha, transform, clip, filter, backdrop_filter);
    }
    fn push_clip_layer(&mut self, fill: peniko::Fill, transform: Affine, clip: &impl Shape) { self.scene.push_clip_layer(fill, transform, clip); }
    fn push_mask_layer(&mut self, fill: peniko::Fill, mode: anyrender::MaskMode, transform: Affine, clip: &impl Shape) { self.scene.push_mask_layer(fill, mode, transform, clip); }
    fn pop_layer(&mut self) { self.scene.pop_layer(); }
    fn stroke<'a>(&mut self, style: &kurbo::Stroke, transform: Affine, brush: impl Into<anyrender::PaintRef<'a>>, brush_transform: Option<Affine>, shape: &impl Shape, aa: anyrender::AntiAliasing) {
        self.figures.push(blitz_paint::current_figure());
        self.scene.stroke(style, transform, brush, brush_transform, shape, aa);
    }
    fn fill<'a>(&mut self, style: peniko::Fill, transform: Affine, brush: impl Into<anyrender::PaintRef<'a>>, brush_transform: Option<Affine>, shape: &impl Shape, aa: anyrender::AntiAliasing) {
        self.figures.push(blitz_paint::current_figure());
        self.scene.fill(style, transform, brush, brush_transform, shape, aa);
    }
    fn draw_glyphs<'a, 's: 'a>(&'s mut self, font: &'a peniko::FontData, font_size: f32, hint: bool, normalized_coords: &'a [anyrender::NormalizedCoord], embolden: kurbo::Vec2, style: impl Into<peniko::StyleRef<'a>>, brush: impl Into<anyrender::PaintRef<'a>>, brush_alpha: f32, transform: Affine, glyph_transform: Option<Affine>, glyphs: impl Iterator<Item = anyrender::Glyph> + Clone, aa: anyrender::AntiAliasing) {
        self.texts.push(blitz_paint::take_run_text());
        self.scene.draw_glyphs(font, font_size, hint, normalized_coords, embolden, style, brush, brush_alpha, transform, glyph_transform, glyphs, aa);
    }
    fn draw_box_shadow(&mut self, transform: Affine, box_shape: &anyrender::NonUniformRoundedRect, offset: kurbo::Vec2, spread: f64, std_dev: f64, color: peniko::Color, kind: anyrender::BoxShadowKind) {
        self.scene.draw_box_shadow(transform, box_shape, offset, spread, std_dev, color, kind);
    }
}

fn ktransform(a: Affine) -> KTransform {
    let [a, b, c, d, e, f] = a.as_coeffs();
    KTransform::from_row(a as f32, b as f32, c as f32, d as f32, e as f32, f as f32)
}

/// A kurbo path as Krilla's, in the coordinates it is given.
fn kpath(p: &BezPath) -> Option<KPath> {
    let mut b = PathBuilder::new();
    for el in p.elements() {
        match *el {
            PathEl::MoveTo(p) => b.move_to(p.x as f32, p.y as f32),
            PathEl::LineTo(p) => b.line_to(p.x as f32, p.y as f32),
            PathEl::QuadTo(p1, p) => b.quad_to(p1.x as f32, p1.y as f32, p.x as f32, p.y as f32),
            PathEl::CurveTo(p1, p2, p) => b.cubic_to(p1.x as f32, p1.y as f32, p2.x as f32, p2.y as f32, p.x as f32, p.y as f32),
            PathEl::ClosePath => b.close(),
        }
    }
    b.finish()
}

fn rule(f: peniko::Fill) -> FillRule {
    match f { peniko::Fill::NonZero => FillRule::NonZero, peniko::Fill::EvenOdd => FillRule::EvenOdd }
}

fn rgb(c: peniko::Color) -> (krilla::color::rgb::Color, f32) {
    let [r, g, b, a] = c.to_rgba8().to_u8_array();
    (krilla::color::rgb::Color::new(r, g, b), a as f32 / 255.0)
}

fn norm(v: f32) -> krilla::num::NormalizedF32 { krilla::num::NormalizedF32::new(v.clamp(0.0, 1.0)).unwrap() }

fn spread(e: peniko::Extend) -> SpreadMethod {
    match e { peniko::Extend::Pad => SpreadMethod::Pad, peniko::Extend::Repeat => SpreadMethod::Repeat, peniko::Extend::Reflect => SpreadMethod::Reflect }
}

/// A brush as Krilla's paint and opacity; `None` for what PDF cannot paint here (an image brush is
/// drawn as an image instead).
fn paint(brush: &anyrender::Paint, brush_transform: Option<Affine>, alpha: f32) -> Option<(krilla::paint::Paint, f32)> {
    match brush {
        anyrender::Paint::Solid(c) => { let (c, a) = rgb(*c); Some((c.into(), a * alpha)) }
        anyrender::Paint::Gradient(g) => {
            let stops: Vec<Stop> = g.stops.iter().map(|s| {
                let (c, a) = rgb(s.color.to_alpha_color::<peniko::color::Srgb>());
                Stop { offset: norm(s.offset), color: c.into(), opacity: norm(a) }
            }).collect();
            let transform = brush_transform.map(ktransform).unwrap_or_else(KTransform::identity);
            let spread_method = spread(g.extend);
            let p: krilla::paint::Paint = match &g.kind {
                peniko::GradientKind::Linear(l) => LinearGradient { x1: l.start.x as f32, y1: l.start.y as f32, x2: l.end.x as f32, y2: l.end.y as f32, transform, spread_method, stops, anti_alias: true }.into(),
                peniko::GradientKind::Radial(r) => RadialGradient { fx: r.start_center.x as f32, fy: r.start_center.y as f32, fr: r.start_radius, cx: r.end_center.x as f32, cy: r.end_center.y as f32, cr: r.end_radius, transform, spread_method, stops, anti_alias: true }.into(),
                peniko::GradientKind::Sweep(s) => SweepGradient { cx: s.center.x as f32, cy: s.center.y as f32, start_angle: s.start_angle.to_degrees(), end_angle: s.end_angle.to_degrees(), transform, spread_method, stops, anti_alias: true }.into(),
            };
            Some((p, alpha))
        }
        _ => None,
    }
}

/// A premultiplied RGBA pixel made straight.
pub(crate) fn unpremultiply(p: &mut [u8]) {
    let a = p[3] as u32;
    if a > 0 && a < 255 {
        for c in &mut p[..3] { *c = ((*c as u32 * 255 + a / 2) / a).min(255) as u8; }
    }
}

/// Straight-alpha RGBA of a decoded image.
fn straight_rgba(img: &peniko::ImageData) -> Vec<u8> {
    let mut px = img.data.data().to_vec();
    for p in px.chunks_exact_mut(4) {
        if img.format == peniko::ImageFormat::Bgra8 { p.swap(0, 2); }
        if img.alpha_type == peniko::ImageAlphaType::AlphaPremultiplied { unpremultiply(p); }
    }
    px
}

type Written = Vec<(peniko::ImageData, Arc<OnceLock<krilla::image::Image>>)>;
static WRITTEN: Mutex<Written> = Mutex::new(Vec::new());

pub(crate) fn forget_images() {
    crate::util::lock(&WRITTEN).clear();
}

/// A picture as PDFs hold it, split and deflated once per process: a deck shows the same ones on its
/// slides and in its notes on every paper, each a document. The same picture is the one with the
/// same pixels. Kept up to 128 MB of pixels, then started over.
fn written(img: &peniko::ImageData) -> krilla::image::Image {
    let same = |o: &peniko::ImageData| {
        (o.width, o.height, o.format, o.alpha_type) == (img.width, img.height, img.format, img.alpha_type)
            && o.data.data() == img.data.data()
    };
    let slot = {
        let mut memo = crate::util::lock(&WRITTEN);
        match memo.iter().find(|(o, _)| same(o)) {
            Some((_, slot)) => slot.clone(),
            None => {
                if memo.iter().map(|(o, _)| o.data.data().len()).sum::<usize>() > 128 << 20 { memo.clear(); }
                let slot = Arc::default();
                memo.push((img.clone(), Arc::clone(&slot)));
                slot
            }
        }
    };
    slot.get_or_init(|| krilla::image::Image::from_rgba8(straight_rgba(img), img.width, img.height)).clone()
}

struct BlobData(peniko::Blob<u8>);
impl AsRef<[u8]> for BlobData { fn as_ref(&self) -> &[u8] { self.0.data() } }

/// What one document's pages share: fonts and images, each embedded once.
#[derive(Default)]
pub(crate) struct Shared {
    fonts: HashMap<(u64, u32, Vec<i16>), Option<Font>>,
    images: HashMap<(u64, u32, u32), krilla::image::Image>,
}

impl Shared {
    pub(crate) fn font(&mut self, f: &peniko::FontData, coords: &[i16]) -> Option<Font> {
        self.fonts.entry((f.data.id(), f.index, coords.to_vec())).or_insert_with(|| {
            let data = krilla::Data::from(Arc::new(BlobData(f.data.clone())) as Arc<dyn AsRef<[u8]> + Send + Sync>);
            if coords.iter().any(|&c| c != 0) {
                let axes = blitz_dom::lfm_fonts::user_axes(f.data.data(), f.index, coords);
                let axes: Vec<(krilla::text::Tag, f32)> = axes.iter().map(|(t, v)| (krilla::text::Tag::new(t), *v)).collect();
                Font::new_variable(data, f.index, &axes)
            } else {
                Font::new(data, f.index)
            }
        }).clone()
    }

    fn image(&mut self, img: &peniko::ImageData) -> krilla::image::Image {
        self.images.entry((img.data.id(), img.width, img.height))
            .or_insert_with(|| written(img)).clone()
    }
}

/// What the page's content is, for its tags, in the order it was painted: text by the node it
/// belongs to, figures by their element, as Krilla's identifiers.
pub(crate) enum Marked { Text(NodeId, Identifier), Figure(NodeId, Identifier) }

/// One page's marked content, and the glyph runs written without their text or with text that did
/// not fit them (both held to zero by the tests).
pub(crate) struct Replayed { pub(crate) marked: Vec<Marked>, pub(crate) untexted: usize, pub(crate) misplaced: usize }

/// A glyph run without the soft hyphens that `hyphens: auto` put between syllables: they are places
/// a line may break, not text, and left in they reach every copy, search and screen reader of the
/// PDF. A glyph drawn for nothing but a soft hyphen (the shaper's invisible one) is left out, which
/// moves no other glyph, as each is placed by its own position; a soft hyphen folded into a letter's
/// cluster leaves that letter's text. Returns which glyphs to draw and the text of those. The run of
/// one soft hyphen is the hyphen drawn where a line did break: it keeps U+00AD, the character PDF
/// prescribes for it, so viewers rejoin the word.
pub(crate) fn without_soft_hyphens(t: blitz_paint::RunText) -> (blitz_paint::RunText, Vec<bool>) {
    const SHY: char = '\u{AD}';
    if t.text == "\u{AD}" || !t.text.contains(SHY) {
        let keep = vec![true; t.ranges.len()];
        return (t, keep);
    }
    let mut text = String::with_capacity(t.text.len());
    let mut at = vec![0; t.text.len() + 1];
    for (i, c) in t.text.char_indices() {
        at[i..i + c.len_utf8()].fill(text.len());
        if c != SHY {
            text.push(c);
        }
    }
    at[t.text.len()] = text.len();
    let keep: Vec<bool> = t.ranges.iter().map(|r| r.is_empty() || at[r.start] != at[r.end]).collect();
    let ranges = t.ranges.iter().zip(&keep).filter(|(_, k)| **k).map(|(r, _)| at[r.start]..at[r.end]).collect();
    (blitz_paint::RunText { text, ranges, node: t.node }, keep)
}

/// The recorded page into the surface: every command in order, layers balanced.
///
/// `cut`: the page is the span of heights from top to bottom of a longer column (a book's). Its
/// painter paints whole paragraphs, so a glyph run whose baseline lies outside the span is left
/// out: lines on other pages must not be written here too, hidden, where text extraction and screen
/// readers would still find them. Everything else is clipped to the span (a background that runs on
/// over the next page); text is not, so a descender or an accent that reaches past its line box is
/// never shaved off.
pub(crate) fn replay(s: &mut Surface, rec: Recorder, shared: &mut Shared, alt: &dyn Fn(NodeId) -> bool, cut: Option<(f64, f64)>) -> Replayed {
    let rec = filters_painted(rec, alt);
    let mut marked = Vec::new();
    let mut figures = rec.figures.into_iter();
    let mut untexted = 0;
    let mut misplaced = 0;
    let mut layers: Vec<usize> = Vec::new();
    let mut texts = rec.texts.into_iter();
    let strip = cut.and_then(|(top, bottom)| {
        let mut b = PathBuilder::new();
        b.push_rect(KRect::from_ltrb(-1e5, top as f32, 1e5, bottom as f32)?);
        b.finish()
    });
    let clip = |s: &mut Surface| if let Some(p) = &strip { s.push_clip_path(p, &FillRule::NonZero) };
    let unclip = |s: &mut Surface| if strip.is_some() { s.pop() };
    let artifact = |s: &mut Surface| { s.start_tagged(ContentTag::Artifact(Artifact::new(ArtifactType::Other, None))); };
    // A fill or stroke of an image or a drawing that has alternative text is part of its figure;
    // anything else painted is decoration.
    let graphic = |s: &mut Surface, marked: &mut Vec<Marked>, figure: Option<NodeId>| match figure {
        Some(node) if alt(node) => marked.push(Marked::Figure(node, s.start_tagged(ContentTag::Other))),
        _ => artifact(s),
    };
    for cmd in rec.scene.commands {
        match cmd {
            RenderCommand::PushLayer(l) => {
                let mut n = 0;
                if let Some(p) = kpath(&(l.transform * l.clip.clone())) { s.push_clip_path(&p, &rule(l.fill)); n += 1; }
                let blend = match l.blend.mix {
                    peniko::Mix::Multiply => Some(krilla::blend::BlendMode::Multiply),
                    peniko::Mix::Screen => Some(krilla::blend::BlendMode::Screen),
                    peniko::Mix::Overlay => Some(krilla::blend::BlendMode::Overlay),
                    peniko::Mix::Darken => Some(krilla::blend::BlendMode::Darken),
                    peniko::Mix::Lighten => Some(krilla::blend::BlendMode::Lighten),
                    peniko::Mix::ColorDodge => Some(krilla::blend::BlendMode::ColorDodge),
                    peniko::Mix::ColorBurn => Some(krilla::blend::BlendMode::ColorBurn),
                    peniko::Mix::HardLight => Some(krilla::blend::BlendMode::HardLight),
                    peniko::Mix::SoftLight => Some(krilla::blend::BlendMode::SoftLight),
                    peniko::Mix::Difference => Some(krilla::blend::BlendMode::Difference),
                    peniko::Mix::Exclusion => Some(krilla::blend::BlendMode::Exclusion),
                    peniko::Mix::Hue => Some(krilla::blend::BlendMode::Hue),
                    peniko::Mix::Saturation => Some(krilla::blend::BlendMode::Saturation),
                    peniko::Mix::Color => Some(krilla::blend::BlendMode::Color),
                    peniko::Mix::Luminosity => Some(krilla::blend::BlendMode::Luminosity),
                    _ => None,
                };
                if let Some(b) = blend { s.push_blend_mode(b); n += 1; }
                if l.alpha < 1.0 { s.push_opacity(norm(l.alpha)); n += 1; }
                layers.push(n);
            }
            RenderCommand::PushClipLayer(c) => {
                let mut n = 0;
                if let Some(p) = kpath(&(c.transform * c.clip.clone())) { s.push_clip_path(&p, &rule(c.fill)); n += 1; }
                layers.push(n);
            }
            RenderCommand::PushMaskLayer(m) => {
                // Masks are left to their clip; the proof shows what that changes.
                let mut n = 0;
                if let Some(p) = kpath(&(m.transform * m.clip.clone())) { s.push_clip_path(&p, &rule(m.fill)); n += 1; }
                layers.push(n);
            }
            RenderCommand::PopLayer => {
                for _ in 0..layers.pop().unwrap_or(0) { s.pop(); }
            }
            RenderCommand::Fill(f) => {
                let figure = figures.next().flatten();
                let Some(path) = kpath(&f.shape) else { continue };
                graphic(s, &mut marked, figure);
                clip(s);
                s.push_transform(&ktransform(f.transform));
                if let anyrender::Paint::Image(img) = &f.brush {
                    let image = shared.image(&img.image);
                    s.push_clip_path(&path, &rule(f.fill));
                    s.push_transform(&ktransform(f.brush_transform.unwrap_or(Affine::IDENTITY)));
                    let alpha = img.sampler.alpha;
                    if alpha < 1.0 { s.push_opacity(norm(alpha)); }
                    if let Some(size) = KSize::from_wh(img.image.width as f32, img.image.height as f32) { s.draw_image(image, size); }
                    if alpha < 1.0 { s.pop(); }
                    s.pop();
                    s.pop();
                } else if let Some((p, a)) = paint(&f.brush, f.brush_transform, 1.0) {
                    s.set_fill(Some(KFill { paint: p, opacity: norm(a), rule: rule(f.fill) }));
                    s.set_stroke(None);
                    s.draw_path(&path);
                }
                s.pop();
                unclip(s);
                s.end_tagged();
            }
            RenderCommand::Stroke(st) => {
                let figure = figures.next().flatten();
                let Some(path) = kpath(&st.shape) else { continue };
                let Some((p, a)) = paint(&st.brush, st.brush_transform, 1.0) else { continue };
                graphic(s, &mut marked, figure);
                clip(s);
                s.push_transform(&ktransform(st.transform));
                let k = &st.style;
                s.set_fill(None);
                s.set_stroke(Some(KStroke {
                    paint: p,
                    width: k.width as f32,
                    miter_limit: k.miter_limit as f32,
                    line_cap: match k.start_cap { kurbo::Cap::Butt => krilla::paint::LineCap::Butt, kurbo::Cap::Round => krilla::paint::LineCap::Round, kurbo::Cap::Square => krilla::paint::LineCap::Square },
                    line_join: match k.join { kurbo::Join::Bevel => krilla::paint::LineJoin::Bevel, kurbo::Join::Miter => krilla::paint::LineJoin::Miter, kurbo::Join::Round => krilla::paint::LineJoin::Round },
                    opacity: norm(a),
                    dash: (!k.dash_pattern.is_empty()).then(|| StrokeDash { array: k.dash_pattern.iter().map(|d| *d as f32).collect(), offset: k.dash_offset as f32 }),
                }));
                s.draw_path(&path);
                s.set_stroke(None);
                s.pop();
                unclip(s);
                s.end_tagged();
            }
            RenderCommand::GlyphRun(g) => {
                let text = texts.next().flatten();
                if g.glyphs.is_empty() { continue; }
                if let Some((top, bottom)) = cut {
                    let y = (g.transform * kurbo::Point::new(g.glyphs[0].x as f64, g.glyphs[0].y as f64)).y;
                    if y < top || y >= bottom { continue; }
                }
                let Some(font) = shared.font(&g.font_data, &g.normalized_coords) else { continue };
                let Some((p, a)) = paint(&g.brush, None, g.brush_alpha) else { continue };
                let size = g.font_size;
                let text = text.filter(|t| t.ranges.len() == g.glyphs.len());
                // Krilla's contract: each range whole characters of the text.
                let fits = |t: &blitz_paint::RunText| t.ranges.iter().all(|r| r.start <= r.end && r.end <= t.text.len() && t.text.is_char_boundary(r.start) && t.text.is_char_boundary(r.end));
                let (text, keep) = match text {
                    Some(t) if !fits(&t) => { misplaced += 1; (None, None) }
                    Some(t) => { let (t, keep) = without_soft_hyphens(t); (Some(t), Some(keep)) }
                    None => (None, None),
                };
                let drawn: Vec<&_> = g.glyphs.iter().enumerate().filter(|(i, _)| keep.as_ref().is_none_or(|k| k[*i])).map(|(_, gl)| gl).collect();
                if drawn.is_empty() { continue; }
                let (x0, y0) = (drawn[0].x, drawn[0].y);
                let glyphs: Vec<KrillaGlyph> = drawn.iter().enumerate().map(|(i, gl)| {
                    let adv = drawn.get(i + 1).map(|n| (n.x - gl.x) / size).unwrap_or(0.0);
                    let range = text.as_ref().map(|t| t.ranges[i].clone()).unwrap_or(0..0);
                    KrillaGlyph::new(GlyphId::new(gl.id), adv, 0.0, -(gl.y - y0) / size, 0.0, range, None)
                }).collect();
                match &text {
                    Some(t) => marked.push(Marked::Text(t.node, s.start_tagged(ContentTag::Span(SpanTag::empty())))),
                    None => { untexted += 1; artifact(s) }
                }
                // A slanted face drawn upright: the run's glyphs sheared about its baseline.
                let at = match g.glyph_transform {
                    Some(gt) => g.transform * Affine::translate((x0 as f64, y0 as f64)) * gt * Affine::translate((-x0 as f64, -y0 as f64)),
                    None => g.transform,
                };
                s.push_transform(&ktransform(at));
                s.set_fill(Some(KFill { paint: p.clone(), opacity: norm(a), rule: FillRule::NonZero }));
                // Synthetic bold: the outline stroked as wide as the painter widens it.
                if g.embolden.x > 0.0 {
                    s.set_stroke(Some(KStroke { paint: p, width: (2.0 * g.embolden.x) as f32, opacity: norm(a), ..Default::default() }));
                } else {
                    s.set_stroke(None);
                }
                let t = text.as_ref().map(|t| t.text.as_str()).unwrap_or("");
                s.draw_glyphs(KPoint::from_xy(x0, y0), &glyphs, font, t, size, false);
                s.set_stroke(None);
                s.pop();
                s.end_tagged();
            }
            RenderCommand::BoxShadow(b) => {
                // Krilla has no blur: the shadow is painted by the same rasteriser as the screen,
                // at three device pixels per CSS pixel, and placed as an image.
                let r = b.box_shape.rect;
                let pad = b.spread.abs() + 3.0 * b.std_dev + 1.0;
                let area = kurbo::Rect::new(r.x0 + b.offset.x.min(0.0) - pad, r.y0 + b.offset.y.min(0.0) - pad, r.x1 + b.offset.x.max(0.0) + pad, r.y1 + b.offset.y.max(0.0) + pad);
                let scale = 3.0;
                let (w, h) = ((area.width() * scale).ceil() as u32, (area.height() * scale).ceil() as u32);
                if w == 0 || h == 0 || w > 8000 || h > 8000 { continue; }
                let mut renderer = anyrender_vello_cpu::VelloCpuImageRenderer::new(w, h);
                let mut rgba = vec![0u8; (w * h * 4) as usize];
                let local = Affine::scale(scale) * Affine::translate((-area.x0, -area.y0));
                renderer.render(|sc| sc.draw_box_shadow(local, &b.box_shape, b.offset, b.spread, b.std_dev, b.color, b.kind), &mut rgba);
                rgba.chunks_exact_mut(4).for_each(unpremultiply);
                let image = krilla::image::Image::from_rgba8(rgba, w, h);
                artifact(s);
                clip(s);
                s.push_transform(&ktransform(b.transform * Affine::translate((area.x0, area.y0))));
                if let Some(size) = KSize::from_wh(area.width() as f32, area.height() as f32) { s.draw_image(image, size); }
                s.pop();
                unclip(s);
                s.end_tagged();
            }
        }
    }
    for n in layers.into_iter().rev() { for _ in 0..n { s.pop(); } }
    Replayed { marked, untexted, misplaced }
}

/// The recording with each filtered layer painted as images, as the screen paints them (see
/// [`crate::effects`]), at three device pixels per CSS pixel, as Krilla has no filters. The text
/// such a layer held stays, drawn invisibly over its image, so it is still found, copied and read
/// aloud; the image is the figure of the first image or drawing in it that has alternative text.
fn filters_painted(rec: Recorder, alt: &dyn Fn(NodeId) -> bool) -> Recorder {
    if !rec.scene.commands.iter().any(|c| matches!(c, RenderCommand::PushLayer(l) if crate::effects::filters(l))) { return rec; }
    fn walk(cmds: &[RenderCommand], all: &[RenderCommand], base: usize, figures: &mut std::vec::IntoIter<Option<NodeId>>, alt: &dyn Fn(NodeId) -> bool, out: &mut Vec<RenderCommand>, figs: &mut Vec<Option<NodeId>>) {
        const DENSITY: f64 = PRINT_DENSITY;
        let view = kurbo::Rect::new(-1e4, -1e4, 1e5, 1e6);
        let mut i = 0;
        while i < cmds.len() {
            match &cmds[i] {
                RenderCommand::PushLayer(l) if crate::effects::filters(l) => {
                    let end = crate::effects::closing(cmds, i);
                    let inner = &cmds[i + 1..end.min(cmds.len())];
                    out.push(RenderCommand::PushLayer(anyrender::recording::LayerCommand { filter: None, backdrop_filter: None, ..l.clone() }));
                    if let Some(img) = l.backdrop_filter.as_deref().and_then(|f| crate::effects::under(&all[..base + i], l, f, view, DENSITY)) {
                        out.push(img);
                        figs.push(None);
                    }
                    match l.filter.as_deref() {
                        Some(f) => {
                            let drawn = inner.iter().filter(|c| matches!(c, RenderCommand::Fill(_) | RenderCommand::Stroke(_))).count();
                            let figure = figures.by_ref().take(drawn).flatten().find(|&n| alt(n));
                            let flat = crate::effects::flatten(inner, view, DENSITY);
                            if let Some(img) = crate::effects::filtered(&flat, l.transform, f, view, DENSITY) {
                                out.push(img);
                                figs.push(figure);
                            }
                            let runs: Vec<RenderCommand> = inner.iter().filter(|c| matches!(c, RenderCommand::GlyphRun(_))).cloned().collect();
                            if !runs.is_empty() {
                                out.push(RenderCommand::PushLayer(anyrender::recording::LayerCommand {
                                    fill: peniko::Fill::NonZero, blend: peniko::BlendMode::default(), alpha: 0.0, transform: Affine::IDENTITY,
                                    clip: view.to_path(0.1), filter: None, backdrop_filter: None,
                                }));
                                out.extend(runs);
                                out.push(RenderCommand::PopLayer);
                            }
                        }
                        None => walk(inner, all, base + i + 1, figures, alt, out, figs),
                    }
                    out.push(RenderCommand::PopLayer);
                    i = end + 1;
                }
                c => {
                    if matches!(c, RenderCommand::Fill(_) | RenderCommand::Stroke(_)) { figs.push(figures.next().flatten()); }
                    out.push(c.clone());
                    i += 1;
                }
            }
        }
    }
    let mut figures = rec.figures.into_iter();
    let (mut out, mut figs) = (Vec::with_capacity(rec.scene.commands.len()), Vec::new());
    walk(&rec.scene.commands, &rec.scene.commands, 0, &mut figures, alt, &mut out, &mut figs);
    Recorder { scene: Scene { tolerance: rec.scene.tolerance, commands: out }, texts: rec.texts, figures: figs }
}

/// What Krilla writes a PDF with: tagged, and for a document a reader reads on screen (a
/// printable, the screen book), validated as PDF/UA-1, so a PDF that misses what assistive
/// technology needs (a title, a heading's text, a figure's or a link's alternative text, a glyph's
/// text, the outline) is not written. PDF/A is not claimed: PDF/A-2 needs a document date, which
/// the same document would then not write as the same bytes, and forbids the PostScript functions
/// that repeating and conic CSS gradients become.
pub(crate) fn settings(accessible: bool) -> krilla::SerializeSettings {
    let mut s = krilla::SerializeSettings { enable_tagging: true, ..Default::default() };
    if accessible {
        // PDF/UA-1 alone always builds (PDF 1.7); the default is never reached.
        s.configuration = krilla::configure::ConfigurationBuilder::new()
            .with_accessibility_validator(krilla::configure::Accessibility::UA1)
            .finish()
            .unwrap_or_default();
    }
    s
}

/// Why Krilla would not write a PDF, in words lfm reports: each kind of validation failure once,
/// with the text it concerns where Krilla names it.
pub(crate) fn failure(e: &krilla::error::KrillaError) -> String {
    use krilla::configure::ValidationError as V;
    let krilla::error::KrillaError::Validation(errors) = e else { return format!("the PDF could not be written: {e:?}") };
    let mut said: Vec<String> = Vec::new();
    for (v, _) in errors {
        let line = match v {
            V::ContainsNotDefGlyph(_, _, text) => format!("a font has no glyph for {:?}: set it in a font that has one", text.trim()),
            V::NoCodepointMapping(..) | V::InvalidCodepointMapping(..) | V::UnicodePrivateArea(..) => "a glyph has no text a reader can extract (an icon font or a private-use character): give it text, or mark it aria-hidden".into(),
            V::RestrictedLicense(_) => "a font's licence forbids embedding it: use a font that may be embedded".into(),
            V::NoDocumentTitle => "the document has no title".into(),
            V::NoDocumentLanguage => "the document has no language".into(),
            V::MissingAltText(_) => "a figure has no alternative text".into(),
            V::MissingAnnotationAltText(_) => "a link has no text: give it words, or an image inside it alt text".into(),
            V::MissingHeadingTitle => "a heading has no text".into(),
            V::MissingDocumentOutline => "the document has no outline".into(),
            V::MissingTagging => "the document is not tagged".into(),
            other => format!("{other:?}"),
        };
        if !said.contains(&line) { said.push(line); }
    }
    let n = said.len();
    let shown: Vec<String> = said.into_iter().take(5).collect();
    format!("the PDF is not accessible as PDF/UA-1 requires: {}{}", shown.join("; "), if n > 5 { format!("; and {} more", n - 5) } else { String::new() })
}

/// A heading's text, as its tag's title: what PDF/UA-1 asks of every heading.
pub(crate) fn heading_title(doc: &BaseDocument, id: NodeId) -> Option<String> {
    doc.get_node(id).map(|n| n.text_content().split_whitespace().collect::<Vec<_>>().join(" ")).filter(|t| !t.is_empty())
}

/// The element a text node's run belongs to for reading: its inline root (a paragraph, a heading,
/// a cell), and what that is as a tag.
pub(crate) fn block_of(doc: &BaseDocument, node: NodeId) -> (NodeId, Option<u16>) {
    let mut id = Some(node);
    while let Some(n) = id.and_then(|i| doc.get_node(i)) {
        if let Some(el) = n.element_data().filter(|e| e.inline_layout_data.is_some()) {
            let level = match &*el.name.local { "h1" => Some(1), "h2" => Some(2), "h3" => Some(3), "h4" => Some(4), "h5" => Some(5), "h6" => Some(6), _ => None };
            return (n.id, level);
        }
        id = n.parent;
    }
    (node, None)
}

/// An image or a drawing: what is tagged as a figure.
pub(crate) fn is_figure(doc: &BaseDocument, id: NodeId) -> bool {
    doc.get_node(id).and_then(|n| n.element_data()).is_some_and(|e| matches!(&*e.name.local, "img" | "svg"))
}

/// A figure's alternative text: an image's alt, a drawing's aria-label or <title>. None for an
/// image marked decorative (alt="", aria-hidden, role presentation or none): it stays decoration.
pub(crate) fn alt_of(doc: &BaseDocument, id: NodeId) -> Option<String> {
    let node = doc.get_node(id)?;
    let el = node.element_data()?;
    let attr = |name: &str| el.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.trim().to_string());
    if attr("aria-hidden").as_deref() == Some("true") || matches!(attr("role").as_deref(), Some("presentation" | "none")) { return None; }
    let text = match &*el.name.local {
        "img" => attr("alt"),
        "svg" => attr("aria-label").or_else(|| {
            node.children.iter().filter_map(|&c| doc.get_node(c)).find(|c| c.element_data().is_some_and(|e| &*e.name.local == "title")).map(|t| t.text_content().trim().to_string())
        }),
        _ => None,
    };
    text.filter(|t| !t.is_empty())
}

/// Where a link to an element opens: its own box, else (an empty marker such as `<span id>`) where
/// its content continues: its first descendant with a box, the next content after it, its parent.
fn position_of(doc: &BaseDocument, id: NodeId) -> Option<[f64; 4]> {
    fn first_in(doc: &BaseDocument, id: NodeId) -> Option<[f64; 4]> {
        rect_of(doc, id).or_else(|| doc.get_node(id)?.children.iter().find_map(|&c| first_in(doc, c)))
    }
    if let Some(r) = first_in(doc, id) { return Some(r); }
    let mut cur = id;
    while let Some(parent) = doc.get_node(cur)?.parent {
        let sibs = &doc.get_node(parent)?.children;
        let at = sibs.iter().position(|&c| c == cur)?;
        if let Some(r) = sibs[at + 1..].iter().find_map(|&c| first_in(doc, c)) { return Some(r); }
        if let Some(r) = rect_of(doc, parent) { return Some(r); }
        cur = parent;
    }
    None
}

/// A link on its page: the page, its box on it, the page and height its target opens at, its text
/// and its URL when it leaves the document.
type PageLink = (usize, [f64; 4], usize, f64, String, Option<String>);

/// A link in document coordinates: to `#id` (or a page reference), with the id, its own box, where
/// its target opens, and its text; or to an address outside the document (`http:`, `https:`,
/// `mailto:`), with `uri` set and its own box as the target, which opens in the reader's browser or
/// mail app.
pub(crate) struct Link { pub(crate) id: String, pub(crate) rect: [f64; 4], pub(crate) target: [f64; 4], pub(crate) text: String, pub(crate) uri: Option<String> }

impl Link {
    /// The annotation's target: the address, or the place `dest` names.
    pub(crate) fn target_of(uri: &Option<String>, dest: krilla::destination::XyzDestination) -> krilla::annotation::Target {
        match uri {
            Some(u) => krilla::annotation::Target::Action(krilla::action::Action::Link(krilla::action::LinkAction::new(u.clone()))),
            None => krilla::annotation::Target::Destination(krilla::destination::Destination::Xyz(dest)),
        }
    }
}

/// Every link to `#id`, and every page reference, with the box its target opens at; and the ids of
/// those whose target cannot be found or placed: named, never dropped silently. A page reference
/// links to its page as a link to its id does: buyers tap page numbers. Links to addresses outside
/// the document come after them, each with its own box: a buyer taps a printed button. Read before
/// the viewport scrolls: the boxes are the document's.
pub(crate) fn links_of(doc: &BaseDocument) -> (Vec<Link>, Vec<String>) {
    let mut unlinked: Vec<String> = Vec::new();
    let outside = doc.query_selector_all("a[href^='http://'], a[href^='https://'], a[href^='mailto:']").unwrap_or_default().into_iter().filter_map(|a| {
        let node = doc.get_node(a)?;
        let uri = node.attr(blitz_dom::local_name!("href"))?.trim().to_string();
        let rect = rect_of(doc, a)?;
        Some(Link { id: uri.clone(), rect, target: rect, text: node.text_content(), uri: Some(uri) })
    }).collect::<Vec<_>>();
    let mut links: Vec<Link> = doc.query_selector_all("a[href^='#'], .page-ref[data-ref]").unwrap_or_default().into_iter().filter_map(|a| {
        let node = doc.get_node(a)?;
        let id = match (node.attr(blitz_dom::local_name!("href")), node.attr(blitz_dom::LocalName::from("data-ref"))) {
            (Some(h), _) if h.starts_with('#') => h[1..].to_string(),
            (_, Some(r)) => r.to_string(),
            _ => return None,
        };
        let id = id.as_str();
        // As browsers do: the fragment as written, then percent-decoded (#caf%C3%A9 finds id="café").
        let find = |id: &str| doc.query_selector(&format!("[id=\"{}\"]", id.replace('\\', "\\\\").replace('"', "\\\""))).ok().flatten();
        let Some(target) = find(id).or_else(|| percent_decode(id).and_then(|d| find(&d))) else { unlinked.push(id.to_string()); return None };
        let rect = rect_of(doc, a)?;
        let Some(target) = position_of(doc, target) else { unlinked.push(id.to_string()); return None };
        Some(Link { id: id.to_string(), rect, target, text: node.text_content(), uri: None })
    }).collect();
    links.extend(outside);
    (links, unlinked)
}

/// The rect of an element in document coordinates (CSS px).
pub(crate) fn rect_of(doc: &BaseDocument, id: NodeId) -> Option<[f64; 4]> { crate::style::client_rect(doc, id) }

/// One edition: laid out, every page painted and replayed, the PDF written and proven.
fn one(d: &Doc, net: &Arc<MemNet>, req: &Request) -> DocOut {
    let Doc { html, base, title, lang, author, subject, outline, previews: wanted } = d;
    // A PDF keeps the geometry as laid out: no snapping to a screen's pixels, in the recorded
    // vectors or in the proof's reference painting.
    blitz_paint::set_pixel_snap(false);
    struct Snap;
    impl Drop for Snap { fn drop(&mut self) { blitz_paint::set_pixel_snap(true); } }
    let _snap = Snap;
    let [w, h] = req.paper_px;
    let mut doc = HtmlDocument::from_html(html, DocumentConfig {
        base_url: Some(base.clone()),
        net_provider: Some(net.clone() as Arc<dyn NetProvider>),
        font_ctx: Some(font_context()),
        viewport: Some(Viewport::new(w, h, 1.0, ColorScheme::Light)),
        media_type: Some(style::media_queries::MediaType::print()),
        ..Default::default()
    });
    doc.handle_messages();
    doc.resolve(0.0);
    // Pages: the body's sections, top to bottom.
    let sections: Vec<NodeId> = doc.query_selector_all("body > section").unwrap_or_default().into_iter().collect();
    let tops: Vec<f64> = sections.iter().map(|&s| rect_of(&doc, s).map(|r| r[1]).unwrap_or(0.0)).collect();
    if sections.is_empty() { return DocOut { error: Some("the document has no pages".into()), ..Default::default() }; }
    let page_of = |y: f64| tops.iter().rposition(|&t| t <= y + 0.5).unwrap_or(0);
    let [pw, ph] = req.paper_pt;
    let mut pdf = Document::new_with(settings(true));
    let mut shared = Shared::default();
    let mut tree = TagTree::new().with_lang(Some(lang.clone()));
    let mut proof_pixels: Vec<Vec<u8>> = Vec::new();
    let mut untexted = 0;
    let mut misplaced = 0;
    // Links to #id: where each link is, and the page and height its target opens at.
    let (found, unlinked) = links_of(&doc);
    let links: Vec<PageLink> = found.into_iter().map(|l| {
        let (k, tk) = (page_of(l.rect[1]), page_of(l.target[1]));
        (k, [l.rect[0], l.rect[1] - tops[k], l.rect[2], l.rect[3]], tk, l.target[1] - tops[tk], l.text, l.uri)
    }).collect();
    for (k, &top) in tops.iter().enumerate() {
        // The page as the screen painter paints it, recorded with its text.
        blitz_paint::set_run_text(true);
        doc.set_viewport_scroll(blitz_dom::Point { x: 0.0, y: top });
        let mut rec = Recorder::new();
        blitz_paint::paint_scene(&mut rec, &mut doc, 1.0, w, h, 0, 0);
        blitz_paint::set_run_text(false);
        let Some(size) = KSize::from_wh(pw, ph) else { return DocOut { error: Some("the paper has no size".into()), ..Default::default() } };
        let mut page = pdf.start_page_with(krilla::page::PageSettings::new(size));
        let mut surface = page.surface();
        surface.push_transform(&KTransform::from_scale(PT_PER_PX, PT_PER_PX));
        let replayed = replay(&mut surface, rec, &mut shared, &|node| alt_of(&doc, node).is_some(), None);
        untexted += replayed.untexted;
        misplaced += replayed.misplaced;
        surface.pop();
        surface.finish();
        // Links on this page, each tagged as a link.
        let mut link_ids = Vec::new();
        for (lk, r, tk, ty, text, uri) in links.iter().filter(|l| l.0 == k) {
            let _ = lk;
            let Some(rect) = KRect::from_xywh(r[0] as f32 * PT_PER_PX, r[1] as f32 * PT_PER_PX, r[2] as f32 * PT_PER_PX, r[3] as f32 * PT_PER_PX) else { continue };
            let dest = krilla::destination::XyzDestination::new(*tk, KPoint::from_xy(0.0, *ty as f32 * PT_PER_PX));
            let link = krilla::annotation::LinkAnnotation::new(rect, Link::target_of(uri, dest));
            link_ids.push(page.add_tagged_annotation(krilla::annotation::Annotation::new_link(link, Some(text.trim().to_string()).filter(|t| !t.is_empty()))));
        }
        page.finish();
        // The page's reading order: its blocks and figures in the order they were painted, each
        // figure with its alternative text.
        let mut blocks: Vec<(NodeId, TagGroup)> = Vec::new();
        for m in replayed.marked {
            let (key, id) = match m { Marked::Text(node, id) => (block_of(&doc, node).0, id), Marked::Figure(node, id) => (node, id) };
            match blocks.iter_mut().find(|b| b.0 == key) {
                Some(b) => b.1.push(id),
                None => {
                    let tag: krilla::tagging::TagKind = if is_figure(&doc, key) {
                        Tag::Figure(alt_of(&doc, key)).into()
                    } else {
                        match block_of(&doc, key).1 {
                            Some(l) => Tag::Hn(std::num::NonZeroU16::new(l).unwrap(), heading_title(&doc, key)).into(),
                            None => Tag::P.into(),
                        }
                    };
                    let mut g = TagGroup::new(tag);
                    g.push(id);
                    blocks.push((key, g));
                }
            }
        }
        let mut sect = TagGroup::new(Tag::Section);
        for (_, g) in blocks { sect.push(g); }
        for id in link_ids { let mut l = TagGroup::new(Tag::Link); l.push(id); sect.push(l); }
        if !sect.children.is_empty() { tree.push(sect); }
        // Blitz's own painting of the page: the proof's reference, and the preview.
        let (_, _, rgb) = crate::frames::pixels(&mut doc, w, h, 1.0, top);
        proof_pixels.push(rgb);
    }
    let mut meta = krilla::metadata::Metadata::new().title(title.clone()).language(lang.clone()).creator("lfm".into());
    if !author.is_empty() { meta = meta.authors(vec![author.clone()]); }
    if !subject.is_empty() { meta = meta.description(subject.clone()); }
    pdf.set_metadata(meta);
    pdf.set_tag_tree(tree);
    // Always an outline, empty without bookmarks: PDF/UA-1 wants one to be there.
    let mut o = krilla::outline::Outline::new();
    for (t, p) in outline {
        if *p < tops.len() { o.push_child(krilla::outline::OutlineNode::new(t.clone(), krilla::destination::XyzDestination::new(*p, KPoint::from_xy(0.0, 0.0)))); }
    }
    pdf.set_outline(o);
    let bytes = match pdf.finish() { Ok(b) => b, Err(e) => return DocOut { error: Some(failure(&e)), ..Default::default() } };
    let proof = match prove(&bytes, &proof_pixels, w, h) { Ok(p) => p, Err(e) => return DocOut { error: Some(e), ..Default::default() } };
    // The pages asked for as images, from the written PDF: what the buyer gets, on every core.
    let previews = if req.preview_scale > 0.0 && !wanted.is_empty() {
        match raster(&bytes, Some(wanted), req.preview_scale as f32, "jpeg", 82) {
            Ok(images) => images.into_iter().map(|(_, _, j)| j).collect(),
            Err(e) => return DocOut { error: Some(e), ..Default::default() },
        }
    } else { Vec::new() };
    DocOut { pages: tops.len(), proof, pdf: bytes, previews, untexted, misplaced, unlinked, ..Default::default() }
}

/// Summed-area table of an RGB(A) image, per channel: any window's sum in constant time.
/// The channel sums of each `B`-pixel square along the row of blocks at `y0`, `out.len()` of them,
/// of an image `w` pixels wide with `S` bytes a pixel: a block's row of pixels is one slice of
/// fixed length, so the sums unroll.
fn block_sums<const B: usize, const S: usize>(px: &[u8], w: usize, y0: usize, out: &mut [[i64; 3]]) {
    out.fill([0; 3]);
    for y in y0..y0 + B {
        let row = &px[y * w * S..];
        for (k, s) in out.iter_mut().enumerate() {
            let at = k * B * S;
            let t = match row.get(at..at + B * S) {
                Some(run) => {
                    let mut t = [0u32; 3];
                    for p in run.chunks_exact(S) {
                        t = [t[0] + p[0] as u32, t[1] + p[1] as u32, t[2] + p[2] as u32];
                    }
                    t
                }
                // The image's last pixel without its alpha byte: a pixel at a time.
                None => row[at..].chunks(S).take(B).fold([0u32; 3], |t, p| [t[0] + p[0] as u32, t[1] + p[1] as u32, t[2] + p[2] as u32]),
            };
            *s = [s[0] + t[0] as i64, s[1] + t[1] as i64, s[2] + t[2] as i64];
        }
    }
}

/// The channel sums of the `B`-pixel square at `x`, `y`.
fn square_sum<const B: usize>(px: &[u8], w: usize, stride: usize, x: usize, y: usize) -> [i64; 3] {
    let mut s = [0i64; 3];
    for r in y..y + B {
        for p in px[(r * w + x) * stride..].chunks(stride).take(B) {
            s = [s[0] + p[0] as i64, s[1] + p[1] as i64, s[2] + p[2] as i64];
        }
    }
    s
}

/// hayro renders the written bytes; each page is compared with Blitz's painting of it in blocks of
/// 8×8 CSS pixels (about 2 mm): the share of blocks whose average colour differs by more than an
/// eighth in any channel from the painting's, at its place and at every place a pixel away. Glyph
/// edges, which two rasterisers place a fraction of a pixel apart (the screen painter hints text to
/// its pixel grid), average out or match a pixel away; a missing line of text, background or image
/// does neither.
fn prove(pdf: &[u8], reference: &[Vec<u8>], w: u32, h: u32) -> Result<Vec<f32>, String> {
    use hayro::hayro_syntax::Pdf;
    let data = Arc::new(pdf.to_vec());
    let open = || Pdf::new(hayro::hayro_syntax::PdfData::from(data.clone())).map_err(|e| format!("the written PDF does not read back: {e:?}"));
    let n = open()?.pages().len();
    if n != reference.len() { return Err(format!("the written PDF has {n} pages, not {}", reference.len())); }
    // Pages render on every core, in runs: each run reads the PDF once (hayro's caches are its own).
    let cores = std::thread::available_parallelism().map(|c| c.get()).unwrap_or(4);
    let size = n.div_ceil(cores * 2).max(1);
    let runs: Vec<std::ops::Range<usize>> = (0..n).step_by(size).map(|s| s..(s + size).min(n)).collect();
    let parts = par_map(&runs, |run| -> Result<Vec<f32>, String> {
        let doc = open()?;
        let cache = hayro::RenderCache::new();
        let settings = hayro::hayro_interpret::InterpreterSettings::default();
        let scale = 1.0 / PT_PER_PX;
        let px = hayro::PixmapSettings { x_scale: scale, y_scale: scale, bg_color: hayro::vello_cpu::color::palette::css::WHITE };
        Ok(doc.pages().iter().skip(run.start).take(run.len()).zip(&reference[run.clone()]).map(|(page, want)| {
            let got = hayro::render(page, &cache, &settings, &hayro::RenderSettings::default(), &px);
            differing(got.data_as_u8_slice(), got.width() as usize, got.height() as usize, want, w as usize, h as usize)
        }).collect())
    }, |_, m| Err(format!("the proof failed: {m}")));
    let mut out = Vec::with_capacity(n);
    for p in parts { out.extend(p?); }
    Ok(out)
}

/// The share of 8×8 blocks of the PDF's rendering (RGBA) that match no block of the reference
/// (RGB) at its place or a pixel away.
fn differing(g: &[u8], gw: usize, gh: usize, want: &[u8], w: usize, h: usize) -> f32 {
    const B: usize = 8;
    let (cw, ch) = (gw.min(w), gh.min(h));
    let (bw, bh) = (cw / B, ch / B);
    let (mut got, mut aligned) = (vec![[0i64; 3]; bw], vec![[0i64; 3]; bw]);
    let mut differ = 0usize;
    for by in 0..bh {
        let y0 = by * B;
        block_sums::<B, 4>(g, gw, y0, &mut got);
        block_sums::<B, 3>(want, w, y0, &mut aligned);
        for bx in 0..bw {
            let (x0, got) = (bx * B, got[bx]);
            let close = |r: [i64; 3]| (0..3).all(|c| ((got[c] - r[c]) / (B * B) as i64).abs() <= 32);
            // The painting's square at the block's place, else at any place a pixel away (summed
            // only for a block that does not match where it is).
            let near = close(aligned[bx]) || (-1i64..=1).flat_map(|dy| (-1i64..=1).map(move |dx| (dx, dy))).any(|(dx, dy)| {
                let (x, y) = (x0 as i64 + dx, y0 as i64 + dy);
                if (dx, dy) == (0, 0) || x < 0 || y < 0 || x as usize + B > cw || y as usize + B > ch { return false; }
                close(square_sum::<B>(want, w, 3, x as usize, y as usize))
            });
            if !near { differ += 1; }
        }
    }
    if bw * bh == 0 { 1.0 } else { differ as f32 / (bw * bh) as f32 }
}

/// Pages of a PDF as images, as hayro renders them - what a reader's viewer shows - on every core:
/// `which` the pages (from 0; all when `None`), `scale` device pixels per CSS pixel (96 per inch).
fn raster(pdf: &[u8], which: Option<&[usize]>, scale: f32, format: &str, quality: u8) -> Result<Vec<(u32, u32, Vec<u8>)>, String> {
    raster_rgb(pdf, which, scale)?
        .into_iter()
        .map(|(w, h, rgb)| Ok((w, h, crate::frames::encode(format, quality, w, h, &rgb)?)))
        .collect()
}

/// The pages as RGB pixels (see [`raster`]).
fn raster_rgb(pdf: &[u8], which: Option<&[usize]>, scale: f32) -> Result<Vec<(u32, u32, Vec<u8>)>, String> {
    use hayro::hayro_syntax::Pdf;
    let data = Arc::new(pdf.to_vec());
    let open = || Pdf::new(hayro::hayro_syntax::PdfData::from(data.clone())).map_err(|e| format!("this is no PDF lfm can read: {e:?}"));
    let n = open()?.pages().len();
    let wanted: Vec<usize> = match which { Some(w) => w.iter().copied().filter(|&k| k < n).collect(), None => (0..n).collect() };
    let cores = std::thread::available_parallelism().map(|c| c.get()).unwrap_or(4);
    let size = wanted.len().div_ceil(cores * 2).max(1);
    let runs: Vec<&[usize]> = wanted.chunks(size).collect();
    let scale = scale / PT_PER_PX;
    let parts = par_map(&runs, |run| -> Result<Vec<(u32, u32, Vec<u8>)>, String> {
        let doc = open()?;
        let pages = doc.pages();
        let cache = hayro::RenderCache::new();
        let settings = hayro::hayro_interpret::InterpreterSettings::default();
        let px = hayro::PixmapSettings { x_scale: scale, y_scale: scale, bg_color: hayro::vello_cpu::color::palette::css::WHITE };
        run.iter().map(|&k| {
            let got = hayro::render(&pages[k], &cache, &settings, &hayro::RenderSettings::default(), &px);
            let (w, h) = (got.width() as u32, got.height() as u32);
            let rgb: Vec<u8> = got.data_as_u8_slice().chunks_exact(4).flat_map(|p| [p[0], p[1], p[2]]).collect();
            Ok((w, h, rgb))
        }).collect()
    }, |_, m| Err(format!("rendering failed: {m}")));
    let mut out = Vec::with_capacity(wanted.len());
    for p in parts { out.extend(p?); }
    Ok(out)
}

#[derive(Deserialize)]
struct PagesRequest { pdf_blob: Blob, scale: f32, format: String, quality: u8, #[serde(default)] sheets: bool }

#[derive(Serialize)]
struct PagesResponse { pages: Vec<PageOut>, sheets: Vec<PageOut> }

/// Pages on a contact sheet: four across, three down, on a grey ground so white pages show.
const SHEET_COLUMNS: usize = 4;
const SHEET_ROWS: usize = 3;
/// Half the CSS pixel size: an A4 page about 400 px wide, a sheet about 1700 px.
const SHEET_SCALE: f32 = 0.5;

/// Contact sheets of the pages, twelve to a sheet, in page order, each encoded.
fn sheets(pdf: &[u8], format: &str, quality: u8) -> Result<Vec<(u32, u32, Vec<u8>)>, String> {
    let thumbs = raster_rgb(pdf, None, SHEET_SCALE)?;
    let gap = 16usize;
    thumbs
        .chunks(SHEET_COLUMNS * SHEET_ROWS)
        .map(|group| {
            let cw = group.iter().map(|t| t.0 as usize).max().unwrap_or(1);
            let ch = group.iter().map(|t| t.1 as usize).max().unwrap_or(1);
            let cols = group.len().min(SHEET_COLUMNS);
            let rows = group.len().div_ceil(SHEET_COLUMNS);
            let (w, h) = (gap + cols * (cw + gap), gap + rows * (ch + gap));
            let mut rgb = vec![0xd4u8; w * h * 3];
            for (k, (tw, th, px)) in group.iter().enumerate() {
                let (x0, y0) = (gap + (k % SHEET_COLUMNS) * (cw + gap), gap + (k / SHEET_COLUMNS) * (ch + gap));
                for y in 0..*th as usize {
                    let src = &px[y * *tw as usize * 3..(y + 1) * *tw as usize * 3];
                    let at = ((y0 + y) * w + x0) * 3;
                    rgb[at..at + src.len()].copy_from_slice(src);
                }
            }
            Ok((w as u32, h as u32, crate::frames::encode(format, quality, w as u32, h as u32, &rgb)?))
        })
        .collect()
}

#[derive(Serialize)]
struct PageOut { width: u32, height: u32, image_blob: Blob }

/// Any PDF's pages as images, as hayro renders them: what a reader's viewer shows. `scale` is
/// device pixels per CSS pixel (96 per inch).
pub fn pages(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: PagesRequest = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let pdf = frame.blob(req.pdf_blob)?;
    let images = raster(pdf, None, req.scale, &req.format, req.quality)?;
    let sheets = if req.sheets { sheets(pdf, &req.format, req.quality)? } else { Vec::new() };
    let mut w = Writer::default();
    let mut out = |list: &[(u32, u32, Vec<u8>)]| list.iter().map(|(pw, ph, b)| PageOut { width: *pw, height: *ph, image_blob: w.place(b.len()) }).collect();
    let response = PagesResponse { pages: out(&images), sheets: out(&sheets) };
    w.finish(&response, images.iter().chain(sheets.iter()).map(|(_, _, b)| b.as_slice()))
}

/// The engine's entry: a request with a `book` is a book to paginate (see `book.rs`), sharing this
/// writer's replay, tags and links; any other is documents of fixed pages.
pub fn print(frame: &Frame) -> Result<Vec<u8>, String> {
    #[derive(Deserialize)]
    struct Kind { book: Option<serde::de::IgnoredAny> }
    if serde_json::from_slice::<Kind>(frame.header).is_ok_and(|k| k.book.is_some()) { return crate::book::print(frame); }
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    prefs();
    let files = req.files.iter().map(|f| Ok((f.url.clone(), bytes::Bytes::copy_from_slice(frame.blob(f.data_blob)?))))
        .collect::<Result<crate::util::FastMap<_, _>, String>>()?;
    let net = Arc::new(MemNet { whole: true, files, ..Default::default() });
    let docs = req.docs.iter().map(|d| Ok(Doc {
        html: frame.text(d.html_blob)?.to_string(), base: d.base.clone(), title: d.title.clone(), lang: d.lang.clone(),
        author: d.author.clone(), subject: d.subject.clone(), outline: d.outline.clone(), previews: d.preview_pages.clone(),
    })).collect::<Result<Vec<_>, String>>()?;
    let mut out = par_map(&docs, |d| one(d, &net, &req),
        |_, m| DocOut { error: Some(format!("printing failed: {m}")), ..Default::default() });
    let mut w = Writer::default();
    for d in &mut out {
        d.pdf_blob = w.place(d.pdf.len());
        d.preview_blobs = d.previews.iter().map(|p| w.place(p.len())).collect();
    }
    let response = Response { docs: out };
    w.finish(&response, response.docs.iter().flat_map(|d| std::iter::once(d.pdf.as_slice()).chain(d.previews.iter().map(|p| p.as_slice()))))
}

/// A fragment with its %XX escapes decoded, when it has any and the result is UTF-8.
fn percent_decode(s: &str) -> Option<String> {
    if !s.contains('%') {
        return None;
    }
    let b = s.as_bytes();
    let hex = |c: u8| (c as char).to_digit(16);
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%'
            && i + 2 < b.len()
            && let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2]))
        {
            out.push((h * 16 + l) as u8);
            i += 3;
            continue;
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8(out).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The summed-area table of a whole page, as [`differing`] read its squares before it summed
    /// them directly.
    fn integral_by_pixel(px: &[u8], w: usize, h: usize, stride: usize) -> Vec<[u32; 3]> {
        let mut sums = vec![[0u32; 3]; (w + 1) * (h + 1)];
        for y in 0..h {
            let mut row = [0u32; 3];
            for x in 0..w {
                let i = (y * w + x) * stride;
                for c in 0..3 { row[c] += px[i + c] as u32; }
                let above = sums[y * (w + 1) + x + 1];
                sums[(y + 1) * (w + 1) + x + 1] = [above[0] + row[0], above[1] + row[1], above[2] + row[2]];
            }
        }
        sums
    }

    /// [`differing`] as it was computed over whole-page tables.
    fn differing_by_page(g: &[u8], gw: usize, gh: usize, want: &[u8], w: usize, h: usize) -> f32 {
        const B: usize = 8;
        let (cw, ch) = (gw.min(w), gh.min(h));
        let (pdf, reference) = (integral_by_pixel(g, gw, gh, 4), integral_by_pixel(want, w, h, 3));
        let window = |t: &[[u32; 3]], tw: usize, x0: usize, y0: usize| {
            let at = |x: usize, y: usize| t[y * (tw + 1) + x];
            let (a, b, c, d) = (at(x0 + B, y0 + B), at(x0, y0 + B), at(x0 + B, y0), at(x0, y0));
            [0, 1, 2].map(|k| a[k] as i64 - b[k] as i64 - c[k] as i64 + d[k] as i64)
        };
        let (bw, bh) = (cw / B, ch / B);
        let mut differ = 0usize;
        for by in 0..bh {
            for bx in 0..bw {
                let (x0, y0) = (bx * B, by * B);
                let got = window(&pdf, gw, x0, y0);
                let near = (-1i64..=1).flat_map(|dy| (-1i64..=1).map(move |dx| (dx, dy))).any(|(dx, dy)| {
                    let (x, y) = (x0 as i64 + dx, y0 as i64 + dy);
                    if x < 0 || y < 0 || x as usize + B > cw || y as usize + B > ch { return false; }
                    let r = window(&reference, w, x as usize, y as usize);
                    (0..3).all(|c| ((got[c] - r[c]) / (B * B) as i64).abs() <= 32)
                });
                if !near { differ += 1; }
            }
        }
        if bw * bh == 0 { 1.0 } else { differ as f32 / (bw * bh) as f32 }
    }

    /// Pages and paintings that agree, differ in places, are shifted a pixel or two, or are of
    /// other sizes: the share of differing blocks is the one whole-page tables gave.
    #[test]
    fn differing_blocks_are_counted_as_over_the_whole_page() {
        let mut seed = 0x9e3779b97f4a7c15u64;
        let mut next = move || { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; seed };
        let mut seen = (false, false);
        for case in 0..60 {
            let (w, h) = (1 + (next() % 90) as usize, 1 + (next() % 90) as usize);
            let (gw, gh) = (w + (next() % 3) as usize, (h as i64 + (next() % 5) as i64 - 2).max(1) as usize);
            // Flat rectangles of colour with noise: blocks that match, and some that do not.
            let mut want = vec![0u8; w * h * 3];
            for _ in 0..6 {
                let (x0, y0, rw, rh) = ((next() % w as u64) as usize, (next() % h as u64) as usize, 1 + (next() % 40) as usize, 1 + (next() % 40) as usize);
                let c = [next() as u8, next() as u8, next() as u8];
                for y in y0..(y0 + rh).min(h) { for x in x0..(x0 + rw).min(w) { want[(y * w + x) * 3..][..3].copy_from_slice(&c); } }
            }
            let (sx, sy) = ((next() % 3) as usize, (next() % 3) as usize);
            let mut g = vec![0u8; gw * gh * 4];
            for y in 0..gh {
                for x in 0..gw {
                    let (ox, oy) = ((x + sx).min(w - 1), (y + sy).min(h - 1));
                    for c in 0..3 { g[(y * gw + x) * 4 + c] = want[(oy * w + ox) * 3 + c].wrapping_add((next() % 24) as u8); }
                    g[(y * gw + x) * 4 + 3] = 255;
                }
            }
            if case % 4 == 0 { for v in g.iter_mut().step_by(7) { *v = next() as u8; } }
            let (a, b) = (differing(&g, gw, gh, &want, w, h), differing_by_page(&g, gw, gh, &want, w, h));
            assert_eq!(a.to_bits(), b.to_bits(), "case {case}: {gw}x{gh} against {w}x{h}");
            seen = (seen.0 || (a > 0.0 && a < 1.0), seen.1 || a == 0.0);
        }
        assert!(seen.0 && seen.1, "the cases include pages that differ in places and pages that agree: {seen:?}");
        // A painting whose last pixel has no alpha byte, a size a whole number of blocks.
        let (w, h) = (16, 16);
        let want: Vec<u8> = (0..w * h * 3).map(|_| next() as u8).collect();
        let g: Vec<u8> = (0..w * h * 4 - 1).map(|_| next() as u8).collect();
        assert_eq!(differing(&g, w, h, &want, w, h).to_bits(), differing_by_page(&g, w, h, &want, w, h).to_bits());
        // A page's size, white against white.
        let (w, h) = (1200, 1700);
        let (g, want) = (vec![255u8; w * h * 4], vec![255u8; w * h * 3]);
        assert_eq!(differing(&g, w, h, &want, w, h).to_bits(), differing_by_page(&g, w, h, &want, w, h).to_bits());
    }

    /// "Stim­me" as Parley clusters it: one glyph per letter, the soft hyphen folded into the "m"
    /// before it or shaped as its own glyph.
    #[test]
    fn a_pdf_carries_the_words_without_their_soft_hyphens() {
        let run = |text: &str, ranges: Vec<std::ops::Range<usize>>| blitz_paint::RunText { text: text.into(), ranges, node: NodeId::from_u64(1) };
        let strip = |text: &str, ranges| { let (t, keep) = without_soft_hyphens(run(text, ranges)); (t.text, t.ranges, keep) };
        // Folded into a letter's cluster: the letter keeps its glyph, the text loses the hyphen.
        assert_eq!(strip("Stim\u{AD}me", vec![0..1, 1..2, 2..3, 3..6, 6..7, 7..8]), ("Stimme".into(), vec![0..1, 1..2, 2..3, 3..4, 4..5, 5..6], vec![true; 6]));
        // A glyph of its own: not drawn, so no two glyphs share a letter and the words read whole.
        assert_eq!(strip("ab\u{AD}cd", vec![0..1, 1..2, 2..4, 4..5, 5..6]), ("abcd".into(), vec![0..1, 1..2, 2..3, 3..4], vec![true, true, false, true, true]));
        // Multi-byte letters keep their boundaries; a glyph with no text of its own stays.
        assert_eq!(strip("K\u{FC}hl\u{AD}", vec![0..1, 1..3, 3..3, 3..4, 4..5, 5..7]), ("K\u{FC}hl".into(), vec![0..1, 1..3, 3..3, 3..4, 4..5], vec![true, true, true, true, true, false]));
        // The hyphen drawn at a break keeps U+00AD.
        let hyphen: Vec<std::ops::Range<usize>> = std::iter::once(0..2).collect();
        assert_eq!(strip("\u{AD}", hyphen.clone()), ("\u{AD}".into(), hyphen, vec![true]));
    }

    fn print_one(html: &str) -> DocOut {
        prefs();
        let net = Arc::new(MemNet::default());
        let req = Request { files: Vec::new(), paper_px: [794, 1123], paper_pt: [595.28, 841.89], preview_scale: 0.0, docs: Vec::new() };
        let doc = Doc { html: html.into(), base: "https://x.dev/".into(), title: "Binder".into(), lang: "en".into(), author: "Fox".into(), subject: "Version 2".into(), outline: vec![("Start".into(), 0), ("Temps".into(), 1)], previews: Vec::new() };
        one(&doc, &net, &req)
    }

    const DOC: &str = r##"<!doctype html><html lang="en"><head><style>@page{size:210mm 297mm;margin:0} *{box-sizing:border-box} body{margin:0;font:14px/1.4 sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm;overflow:hidden;position:relative} .band{background:linear-gradient(90deg,#c00,#00c);height:20mm;border-radius:4mm} table{border-collapse:collapse;width:100%} td{border:1px solid #888;padding:2mm}</style></head><body><section><h1>Kitchen binder</h1><div class="band"></div><p>See the <a href="#temps">temperature log</a> on page two.</p><table><tr><td>Fridge</td><td>7 °C</td></tr></table></section><section id="temps"><h2>Temperatures</h2><p style="box-shadow:0 2mm 4mm #0004;padding:4mm">Write each reading.</p></section></body></html>"##;

    #[test]
    fn fragments_decode_as_browsers_try_them() {
        assert_eq!(percent_decode("caf%C3%A9").as_deref(), Some("café"));
        assert_eq!(percent_decode("plain"), None);
        assert_eq!(percent_decode("50%"), Some("50%".to_string()));
        assert_eq!(percent_decode("%FF"), None);
    }

    /// Every link goes somewhere: to an empty marker (`<span id>`) where it stands, from a page
    /// reference written as a span as from a link; one with nowhere to go is named.
    #[test]
    fn links_reach_empty_markers_and_page_refs_link_too() {
        let out = print_one(r##"<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm}</style></head><body><section><p><a href="#cards">Cards</a> on page <span class="page-ref" data-ref="cards">2</span>; <a href="#gone">gone</a></p></section><section><span id="cards"></span><h2>Recipe cards</h2></section></body></html>"##);
        assert_eq!(out.error, None);
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert_eq!(pdf.matches("/Subtype /Link").count() + pdf.matches("/Subtype/Link").count(), 2, "two links to the marker");
        assert_eq!(out.unlinked, vec!["gone".to_string()]);
    }

    /// A printed button to an outside address opens it: a start guide's copy link is tapped, not
    /// typed.
    #[test]
    fn links_to_outside_addresses_open_them() {
        let out = print_one(r##"<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm}</style></head><body><section><h1>Start</h1><p><a href="https://docs.google.com/spreadsheets/d/abc/copy">Make my copy</a></p></section></body></html>"##);
        assert_eq!(out.error, None);
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert_eq!(pdf.matches("/Subtype /Link").count() + pdf.matches("/Subtype/Link").count(), 1, "one link");
        assert!(pdf.contains("/URI") && pdf.contains("docs.google.com/spreadsheets/d/abc/copy"), "the link opens its address");
        assert!(out.unlinked.is_empty());
    }

    /// A drawing styled by the document's CSS prints in its colours, as browsers paint it; the
    /// drawing once printed as black silhouettes, the proof agreeing since both read it alike.
    #[test]
    fn inline_svg_takes_its_paint_from_the_document_css() {
        let out = print_one(r##"<!doctype html><html lang="en"><head><style>body{margin:0} body>section{width:210mm;height:297mm;padding:0} .leaf{fill:#116451;stroke:#c0392b;stroke-width:4}</style></head><body><section><svg viewBox="0 0 100 100" style="display:block;width:100mm;height:100mm"><rect class="leaf" x="10" y="10" width="80" height="80"/></svg></section></body></html>"##);
        assert_eq!(out.error, None);
        let pages = raster_rgb(&out.pdf, Some(&[0]), 1.0).unwrap();
        let (w, _, rgb) = &pages[0];
        // The middle of the square (50 mm in): CSS's green, not black.
        let px = (50.0 * 96.0 / 25.4) as usize;
        let at = (px * *w as usize + px) * 3;
        let (r, g, b) = (rgb[at], rgb[at + 1], rgb[at + 2]);
        assert!(r < 40 && (90..120).contains(&g) && (65..95).contains(&b), "the fill printed as rgb({r}, {g}, {b})");
        for (k, p) in out.proof.iter().enumerate() { assert!(*p < 0.01, "page {k} differs on {:.2} % of its area", p * 100.0); }
    }

    /// Pictures are read: an image with alt text and a drawing with a title are figures carrying it;
    /// a decorative image (alt="") stays decoration.
    #[test]
    fn images_and_drawings_with_alternative_text_are_tagged_figures() {
        let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
        let html = format!(r##"<!doctype html><html lang="en"><head><style>body{{margin:0;font:14px sans-serif}} body>section{{width:210mm;height:297mm;padding:6.35mm}}</style></head><body><section><h1>Pantry</h1><img src="{png}" alt="A jar of oats on a shelf" style="width:30mm;height:30mm"><svg viewBox="0 0 10 10" style="width:30mm;height:30mm"><title>A wooden spoon</title><circle cx="5" cy="5" r="4"/></svg><img src="{png}" alt="" style="width:10mm;height:10mm"><p>Stock list.</p></section></body></html>"##);
        let out = print_one(&html);
        assert_eq!(out.error, None);
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert_eq!(pdf.matches("/Figure").count(), 2, "two figures, the decorative image none");
        for alt in ["A jar of oats on a shelf", "A wooden spoon"] {
            assert!(pdf.contains(alt), "the PDF lacks the alt text {alt}");
        }
        for (k, p) in out.proof.iter().enumerate() { assert!(*p < 0.01, "page {k} differs on {:.2} % of its area", p * 100.0); }
    }

    /// A filtered element prints as the screen paints it (the proof compares the two): its
    /// filter's result as an image, the image its figure when it shows one with alternative text,
    /// and its words kept as text over it.
    #[test]
    fn filtered_elements_print_as_painted_and_keep_their_text_and_figures() {
        let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
        let html = format!(r##"<!doctype html><html lang="en"><head><style>body{{margin:0;font:14px sans-serif}} body>section{{width:210mm;height:297mm;padding:0}}</style></head><body><section><h1 style="margin:0;height:40mm;background:#00f;color:#ff0;filter:grayscale(1)">Daily log</h1><div style="filter:blur(1px)"><img src="{png}" alt="A jar of oats" style="width:20mm;height:20mm"></div></section></body></html>"##);
        let out = print_one(&html);
        assert_eq!(out.error, None);
        assert_eq!(out.untexted, 0);
        assert_eq!(out.misplaced, 0);
        let pages = raster_rgb(&out.pdf, Some(&[0]), 1.0).unwrap();
        let (w, _, rgb) = &pages[0];
        let at = (20 * *w as usize + 400) * 3;
        let (r, g, b) = (rgb[at], rgb[at + 1], rgb[at + 2]);
        assert!(r == g && g == b && r < 40, "the grey band printed as rgb({r}, {g}, {b})");
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert_eq!(pdf.matches("/Figure").count(), 1);
        assert!(pdf.contains("A jar of oats"));
        for (k, p) in out.proof.iter().enumerate() { assert!(*p < 0.01, "page {k} differs on {:.2} % of its area", p * 100.0); }
    }

    #[test]
    fn planes_under_a_perspective_print_as_painted_and_keep_their_text() {
        crate::planes::install();
        let html = r##"<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:0}</style></head><body><section><div style="perspective:400px;padding:20mm"><h1 style="margin:0;height:40mm;background:#00f;color:#ff0;transform:rotateY(30deg)">Turned title</h1></div><p>Flat text</p></section></body></html>"##;
        let out = print_one(html);
        assert_eq!(out.error, None);
        assert_eq!(out.untexted, 0);
        assert_eq!(out.misplaced, 0);
        let pages = raster_rgb(&out.pdf, Some(&[0]), 1.0).unwrap();
        let (w, _, rgb) = &pages[0];
        // The band's near (left) edge prints taller than its far one.
        let tall = |x: usize| (0..300).filter(|&y| { let i = (y * *w as usize + x) * 3; rgb[i + 2] > 200 && rgb[i] < 80 }).count();
        let blue: Vec<usize> = (0..*w as usize).filter(|&x| tall(x) > 0).collect();
        let (l, r) = (blue[0], blue[blue.len() - 1]);
        assert!(tall(l + 3) > tall(r - 3) + 10, "{} vs {}", tall(l + 3), tall(r - 3));
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert!(!pdf.is_empty());
        for (k, p) in out.proof.iter().enumerate() { assert!(*p < 0.01, "page {k} differs on {:.2} % of its area", p * 100.0); }
    }

    /// A list's outside markers are laid out from their own text ("1. "), not their item's: their
    /// glyphs once took the item's text, cut "Für" inside its "ü", and Krilla's panic aborted lfm.
    /// Bullets print in Blitz's Bullet face, as Firefox draws them, not in whichever text font
    /// has a "•".
    #[test]
    fn list_markers_print_with_their_own_text() {
        let out = print_one(r##"<!doctype html><html lang="de"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm}</style></head><body><section><ol><li>Füll alles aus</li><li>Häng es auf</li></ol><ul><li>Über uns</li></ul></section></body></html>"##);
        assert_eq!(out.error, None);
        assert_eq!(out.untexted, 0);
        assert_eq!(out.misplaced, 0);
        assert!(out.proof[0] < 0.01);
        let pdf = String::from_utf8_lossy(&out.pdf);
        let fonts: Vec<&str> = pdf.split("/BaseFont").skip(1).filter_map(|t| t.trim_start().strip_prefix('/')?.split(|c: char| c.is_whitespace() || c == '/' || c == '>').next()).collect();
        assert!(fonts.iter().all(|f| f.contains("LiberationSans") || f.contains("Mozilla_Bullet")) && fonts.iter().any(|f| f.contains("Bullet")), "{fonts:?}");
    }

    #[test]
    fn an_edition_prints_as_a_tagged_pdf_whose_pages_match_what_was_laid_out() {
        let out = print_one(DOC);
        assert_eq!(out.error, None);
        assert_eq!(out.pages, 2);
        // Every glyph run carries its text: the paragraph split by a link included.
        assert_eq!(out.untexted, 0);
        assert_eq!(out.misplaced, 0);
        let pdf = String::from_utf8_lossy(&out.pdf);
        for needle in ["/StructTreeRoot", "/Outlines", "/Link", "/Lang", "Binder"] {
            assert!(pdf.contains(needle), "the PDF lacks {needle}");
        }
        if let Ok(dir) = std::env::var("LFM_PDF_OUT") { std::fs::write(format!("{dir}/test.pdf"), &out.pdf).unwrap(); }
        for (k, p) in out.proof.iter().enumerate() { assert!(*p < 0.01, "page {k} differs on {:.2} % of its area", p * 100.0); }
    }

    /// An edition is written as PDF/UA-1, headings carrying their text; what assistive technology
    /// would miss (here a link with no words) is the document's error, in words, and no PDF.
    #[test]
    fn an_edition_is_pdf_ua_1_and_what_it_misses_is_named() {
        let out = print_one(DOC);
        assert_eq!(out.error, None);
        let pdf = String::from_utf8_lossy(&out.pdf);
        assert!(pdf.contains("pdfuaid"), "the PDF does not claim PDF/UA-1");
        assert!(pdf.contains("Kitchen binder"), "the heading's tag lacks its title");
        let out = print_one(r##"<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm}</style></head><body><section><p>Go <a href="#b" style="display:inline-block;width:10mm;height:10mm"></a></p></section><section id="b"><p>Here.</p></section></body></html>"##);
        let e = out.error.unwrap_or_default();
        assert!(e.starts_with("the PDF is not accessible") && e.contains("a link has no text"), "{e}");
        assert!(out.pdf.is_empty());
    }

    #[test]
    fn what_the_pdf_cannot_show_is_found_by_the_proof() {
        // A mask fades a black square out on screen; the PDF writer leaves masks to their clip.
        let html = r##"<!doctype html><html><head><style>body{margin:0} body>section{width:210mm;height:297mm}</style></head><body><section><div style="width:80mm;height:80mm;background:#000;mask-image:linear-gradient(transparent,transparent)"></div></section></body></html>"##;
        let out = print_one(html);
        assert_eq!(out.error, None);
        assert!(out.proof[0] > 0.05, "the proof missed it: {:?}", out.proof);
    }
}

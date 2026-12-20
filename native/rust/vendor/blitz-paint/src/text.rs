use anyrender::{AntiAliasing, PaintScene};
use blitz_dom::{BaseDocument, NodeId, node::TextBrush};
use kurbo::{Affine, Rect};
use parley::{Affinity, Cursor, GlyphRun, Layout, Line, PositionedLayoutItem, Selection};
use peniko::Fill;
use std::sync::Arc;

use crate::color::Color;
use crate::text_decorations::{
    DecorationRunGeometry, DecorationStackEntry, LineDecoration, ResolvedDecoration,
    ResolvedTextShadow, WinAscentCache, draw_line_text_shadows, flush_line_decorations,
    resolve_decoration_entry,
};
use crate::{FONT_EMBOLDEN_ENABLED, SELECTION_COLOR};

/// Per glyph run values recorded while walking a line, so the line can be painted in
/// passes (shadows beneath, then glyphs) without re-resolving styles.
pub(crate) struct RunRecord {
    pub(crate) fill_color: Color,
    pub(crate) shadows: Option<Arc<[ResolvedTextShadow]>>,
}

/// Reusable scratch storage for drawing text across all inline formatting contexts in a
/// document. The vectors are cleared between uses without releasing their allocations.
#[derive(Default)]
pub(crate) struct DrawTextContext {
    stack: Vec<DecorationStackEntry>,
    path_scratch: Vec<NodeId>,
    deco_boxes: Vec<LineDecoration>,
    run_records: Vec<RunRecord>,
    win_ascent_ratios: WinAscentCache,
}

#[derive(Clone, Copy)]
pub(crate) struct TextPaintOptions {
    pub scale: f64,
    pub brush_override: Option<Color>,
}

std::thread_local! {
    /// lfm: whether text is painted on this thread; off, a scene shows the ground text stands on.
    static PAINT_TEXT: std::cell::Cell<bool> = const { std::cell::Cell::new(true) };
}

/// lfm: paint text (the default) or leave it out, on this thread: with it out, a scene shows what
/// text stands on, so its contrast can be measured against the real ground (to be offered upstream).
pub fn set_paint_text(on: bool) {
    PAINT_TEXT.with(|p| p.set(on));
}

/// lfm: the text behind the glyphs of one run, for a scene that writes text (a PDF's ToUnicode map
/// and tags): the run's text, each glyph's byte range in it (glyphs of one cluster or ligature
/// share it), and the node the text belongs to.
pub struct RunText {
    pub text: String,
    pub ranges: Vec<std::ops::Range<usize>>,
    pub node: NodeId,
}

std::thread_local! {
    static WANT_RUN_TEXT: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static RUN_TEXT: std::cell::RefCell<Option<RunText>> = const { std::cell::RefCell::new(None) };
}

/// lfm: on this thread, leave each glyph run's text for the scene's next `draw_glyphs` (off by
/// default: a painter of pixels has no use for it). To be offered upstream.
pub fn set_run_text(on: bool) {
    WANT_RUN_TEXT.with(|w| w.set(on));
    RUN_TEXT.with(|r| *r.borrow_mut() = None);
}

std::thread_local! {
    static TEXT_BAND: std::cell::Cell<Option<(f64, f64)>> = const { std::cell::Cell::new(None) };
}

/// lfm: on this thread, the heights of the scene a painter shows text in: a line none of whose glyph
/// runs (nor its soft hyphen) has its first glyph's baseline in `[top, bottom)` is not painted. A
/// painter of one span of a longer column (a book's page) paints whole paragraphs, and their lines on
/// other pages would only be dropped again. Decorations and shadows are painted as before.
pub fn set_text_band(band: Option<(f64, f64)>) {
    TEXT_BAND.with(|b| b.set(band));
}

/// Whether a line has a glyph run, or the soft hyphen after its last, to show in the text band.
fn in_text_band(line: &Line<'_, TextBrush>, transform: Affine) -> bool {
    let Some((top, bottom)) = TEXT_BAND.with(|b| b.get()) else { return true };
    let inside = |x: f32, y: f32| (top..bottom).contains(&(transform * kurbo::Point::new(x as f64, y as f64)).y);
    let mut last = None;
    for glyph_run in glyph_runs(line) {
        if glyph_run.positioned_glyphs().next().is_some_and(|g| inside(g.x, g.y)) {
            return true;
        }
        last = Some((glyph_run.offset() + glyph_run.advance(), glyph_run.baseline()));
    }
    last.is_some_and(|(x, y)| inside(x, y))
}

std::thread_local! {
    static FIGURE: std::cell::Cell<Option<NodeId>> = const { std::cell::Cell::new(None) };
}

/// lfm: while a scene that writes text paints an image or a drawing, the element it belongs to, so
/// a PDF can tag it as a figure with its alternative text. To be offered upstream.
pub fn current_figure() -> Option<NodeId> {
    FIGURE.with(|f| f.get())
}

/// lfm: marks the element whose image or drawing is painted until the mark is cleared; only when
/// run text is wanted (see `set_run_text`).
pub(crate) fn mark_figure(node: Option<NodeId>) {
    if WANT_RUN_TEXT.with(|w| w.get()) {
        FIGURE.with(|f| f.set(node));
    }
}

/// lfm: whether run text is wanted on this thread: a scene that writes text is being painted.
pub fn run_text_wanted() -> bool {
    WANT_RUN_TEXT.with(|w| w.get())
}

/// lfm: leaves a recorded run's text for the next `draw_glyphs`, as painting it did.
pub(crate) fn put_run_text(t: Option<RunText>) {
    RUN_TEXT.with(|r| *r.borrow_mut() = t);
}

/// lfm: marks a recorded fill's or stroke's figure again, as painting it did.
pub(crate) fn put_figure(node: Option<NodeId>) {
    mark_figure(node);
}

/// lfm: the text of the glyphs the scene is drawing now, taken once.
pub fn take_run_text() -> Option<RunText> {
    RUN_TEXT.with(|r| r.borrow_mut().take())
}

/// A shaping run's clusters in visual order (style, bytes, glyph count), and how far the glyph runs
/// of a line have read them: one shaping run can be split into several glyph runs by style.
type RunClusters = (Vec<(u16, std::ops::Range<usize>, usize)>, usize);

fn leave_run_text(
    glyph_run: &GlyphRun<'_, TextBrush>,
    text: &str,
    cursors: &mut std::collections::HashMap<usize, RunClusters>,
) {
    let run = glyph_run.run();
    let (clusters, cursor) = cursors.entry(run.index()).or_insert_with(|| {
        // At most a cluster per byte.
        let mut c = Vec::with_capacity(run.text_range().len());
        c.extend(run.visual_clusters().map(|c| (c.style_index(), c.text_range(), c.glyphs().count())));
        (c, 0)
    });
    // This glyph run's clusters: the next ones that carry its style.
    let mut groups: Vec<(usize, std::ops::Range<usize>)> = Vec::new();
    while *cursor < clusters.len() && clusters[*cursor].0 == glyph_run.style_index() {
        let (_, r, n) = clusters[*cursor].clone();
        *cursor += 1;
        // A ligature's continuations add their text to the cluster that drew them.
        match (n, groups.last_mut()) {
            (0, Some(last)) => last.1 = last.1.start.min(r.start)..last.1.end.max(r.end),
            (0, None) => {}
            (n, _) => groups.push((n, r)),
        }
    }
    let (Some(start), Some(end)) = (groups.iter().map(|g| g.1.start).min(), groups.iter().map(|g| g.1.end).max()) else { return };
    let Some(own) = text.get(start..end) else { return };
    let mut ranges = Vec::with_capacity(groups.iter().map(|g| g.0).sum());
    ranges.extend(groups.into_iter().flat_map(|(n, r)| std::iter::repeat_n(r.start - start..r.end - start, n)));
    let node = glyph_run.style().brush.id;
    RUN_TEXT.with(|t| *t.borrow_mut() = Some(RunText { text: own.to_string(), ranges, node }));
}

pub(crate) fn stroke_text<'a>(
    scene: &mut impl PaintScene,
    lines: impl Iterator<Item = Line<'a, TextBrush>>,
    doc: &BaseDocument,
    transform: Affine,
    options: TextPaintOptions,
    inline_root_id: NodeId,
    text: Option<&str>,
    context: &mut DrawTextContext,
) {
    if !PAINT_TEXT.with(|p| p.get()) {
        return;
    }
    let TextPaintOptions {
        scale,
        brush_override,
    } = options;
    let DrawTextContext {
        stack,
        path_scratch,
        deco_boxes,
        run_records,
        win_ascent_ratios,
    } = context;
    stack.clear();
    path_scratch.clear();
    deco_boxes.clear();
    run_records.clear();
    // lfm: the text the layout was built from (`text`: the inline root's, a list marker's, an
    // input's), for scenes that write it with the glyphs (`set_run_text`). Each caller passes its own:
    // a marker's clusters index the marker's text, not its list item's.
    let root_text = if WANT_RUN_TEXT.with(|w| w.get()) { text } else { None };

    // Persistent stack mirroring the ancestor path (inline root -> current run's
    // node) as we walk the runs. The `text-decoration-*` properties are *not*
    // inherited; instead a decoration set on an ancestor is propagated to the
    // descendant text it wraps. Rather than re-resolving styles for the whole
    // ancestor chain on every run, we cache each node's resolved values here and,
    // for each run, only resolve styles for the nodes newly descended into (popping
    // as we ascend). `path_scratch` is a reusable buffer for the run's node path.
    for line in lines {
        // Decorations accumulated for this line, keyed by decorating box, so each box is
        // painted once (spanning all its runs) using its own font — matching Firefox, which
        // draws one decoration per box rather than one stepped segment per differently-sized
        // run. Clearing preserves the allocation for the next line and inline context.
        deco_boxes.clear();
        run_records.clear();
        let mut line_has_shadows = false;
        // The underline of the text an input method is composing on this line, spanning its runs.
        let mut composing: Option<LineDecoration> = None;

        // Pass 1: resolve styles for every glyph run on the line (recording the values
        // needed to paint it) and accumulate decorations. Painting is deferred so text
        // shadows can be drawn beneath *all* of the line's text and decorations.
        for item in line.items() {
            let PositionedLayoutItem::GlyphRun(glyph_run) = item else {
                continue;
            };
            let run = glyph_run.run();
            let font = run.font();
            let font_size = run.font_size();
            let metrics = run.font_metrics();
            let style = glyph_run.style();

            let css_font_size = font_size as f64 / scale;

            // Reconcile the stack with this run's ancestor path. Build the path
            // (inline root -> run node), keep the shared prefix already on the stack,
            // pop the rest, and resolve styles only for the newly-descended nodes.
            path_scratch.clear();
            let mut walk_id = Some(style.brush.id);
            while let Some(node_id) = walk_id {
                path_scratch.push(node_id);
                if node_id == inline_root_id {
                    break;
                }
                walk_id = doc.get_node(node_id).and_then(|node| node.parent);
            }
            path_scratch.reverse();

            let shared = stack
                .iter()
                .zip(path_scratch.iter())
                .take_while(|(entry, node_id)| entry.node_id == **node_id)
                .count();
            stack.truncate(shared);
            for &node_id in &path_scratch[shared..] {
                let entry = resolve_decoration_entry(doc, node_id, stack.last(), scale);
                stack.push(entry);
            }

            // The glyph colour and `text-shadow` come from the run's own node (the stack
            // top): both inherit, so the innermost inline element already carries the
            // right values. Shadows are not part of a `background-clip: text` mask, so
            // they are dropped when the brush is overridden.
            let (fill_color, shadows) = stack
                .last()
                .map(|e| (e.fill_color, e.text_shadows.clone()))
                .unwrap_or((Color::BLACK, None));
            let fill_color = brush_override.unwrap_or(fill_color);
            let shadows = shadows.filter(|_| brush_override.is_none());
            line_has_shadows |= shadows.is_some();
            run_records.push(RunRecord {
                fill_color,
                shadows,
            });

            // Accumulate this run's contribution to each decorating box on its ancestor
            // path. The decoration is drawn once per box after the whole line has been
            // walked (see `flush_line_decorations`), so mixed font sizes within a box
            // produce a single straight line rather than one stepped segment per run.
            let geometry = DecorationRunGeometry {
                baseline: glyph_run.baseline(),
                ascent: metrics.ascent,
                descent: metrics.descent,
                underline_offset: metrics.underline_offset,
                underline_size: metrics.underline_size,
                strikethrough_size: metrics.strikethrough_size,
                font: font.clone(),
                font_size,
                css_font_size,
            };
            let run_node_id = style.brush.id;
            let run_x0 = glyph_run.offset() as f64;
            let run_x1 = run_x0 + glyph_run.advance() as f64;

            for entry in stack.iter() {
                if entry.decoration.is_none() {
                    continue;
                }
                let idx = match deco_boxes.iter().position(|d| d.node_id == entry.node_id) {
                    Some(idx) => idx,
                    None => {
                        deco_boxes.push(LineDecoration {
                            node_id: entry.node_id,
                            deco: entry.decoration.clone().unwrap(),
                            min_x: f64::INFINITY,
                            max_x: f64::NEG_INFINITY,
                            own: None,
                            first: None,
                        });
                        deco_boxes.len() - 1
                    }
                };
                let acc = &mut deco_boxes[idx];
                acc.min_x = acc.min_x.min(run_x0);
                acc.max_x = acc.max_x.max(run_x1);
                if acc.first.is_none() {
                    acc.first = Some(geometry.clone());
                }
                // A run whose innermost node is the box itself is the box's own text, so
                // its font is the one Firefox positions and sizes the decoration with.
                if entry.node_id == run_node_id {
                    acc.own = Some(geometry.clone());
                }
            }

            // A text input's editor underlines the text an input method is composing.
            if style.underline.is_some() {
                let acc = composing.get_or_insert_with(|| LineDecoration {
                    node_id: run_node_id,
                    deco: ResolvedDecoration::composition_underline(fill_color),
                    min_x: f64::INFINITY,
                    max_x: f64::NEG_INFINITY,
                    own: None,
                    first: None,
                });
                acc.min_x = acc.min_x.min(run_x0);
                acc.max_x = acc.max_x.max(run_x1);
                acc.first.get_or_insert(geometry);
            }
        }

        // Pass 2: text shadows, beneath all of the line's text and decorations.
        if line_has_shadows {
            draw_line_text_shadows(
                scene,
                &line,
                run_records,
                deco_boxes,
                win_ascent_ratios,
                transform,
                options,
                inline_root_id,
            );
        }

        // Pass 3: the glyphs themselves, unless the line is outside the text band.
        if in_text_band(&line, transform) {
            let mut cursors = std::collections::HashMap::new();
            for (glyph_run, record) in glyph_runs(&line).zip(run_records.iter()) {
                if WANT_RUN_TEXT.with(|w| w.get()) {
                    if let Some(text) = root_text {
                        leave_run_text(&glyph_run, text, &mut cursors);
                    }
                }
                draw_glyph_run(scene, &glyph_run, record.fill_color, transform);
            }
            // lfm: a line that ends at a soft hyphen shows the hyphen, as browsers draw it.
            if let Some(text) = text {
                let end = line.text_range().end.min(text.len());
                if text.get(..end).is_some_and(|t| t.trim_end().ends_with('\u{AD}')) {
                    if let (Some(glyph_run), Some(record)) = (glyph_runs(&line).last(), run_records.get(glyph_runs(&line).count().saturating_sub(1))) {
                        draw_soft_hyphen(scene, &glyph_run, record.fill_color, transform);
                    }
                }
            }
        }

        // Pass 4: decorations, on top of the glyphs.
        flush_line_decorations(
            scene,
            transform,
            options,
            deco_boxes,
            win_ascent_ratios,
            inline_root_id,
            line.metrics().baseline,
            None,
        );
        if let Some(composing) = composing {
            flush_line_decorations(
                scene,
                transform,
                options,
                std::slice::from_ref(&composing),
                win_ascent_ratios,
                inline_root_id,
                line.metrics().baseline,
                None,
            );
        }
    }
}

/// lfm: the hyphen a line broken at a soft hyphen shows, after the line's last glyph run, in its
/// font, size and colour: U+2010 where the font has it, else the hyphen-minus. A scene that writes
/// text gets the soft hyphen as its text, so copied text has no hyphen in the middle of a word.
fn draw_soft_hyphen(scene: &mut impl PaintScene, glyph_run: &GlyphRun<'_, TextBrush>, color: Color, transform: Affine) {
    use skrifa::MetadataProvider as _;
    let run = glyph_run.run();
    let font = run.font();
    let Ok(face) = skrifa::FontRef::from_index(font.data.as_ref(), font.index) else { return };
    let charmap = face.charmap();
    let Some(id) = charmap.map('\u{2010}').or_else(|| charmap.map('-')) else { return };
    if run.font_size() <= 0.0 || color.components[3] <= 0.0 {
        return;
    }
    if WANT_RUN_TEXT.with(|w| w.get()) {
        RUN_TEXT.with(|t| *t.borrow_mut() = Some(RunText { text: "\u{AD}".to_string(), ranges: vec![0..2], node: glyph_run.style().brush.id }));
    }
    let normalized_coords: &[i16] = bytemuck::cast_slice(run.normalized_coords());
    scene.draw_glyphs(
        font,
        run.font_size(),
        !FONT_EMBOLDEN_ENABLED,
        normalized_coords,
        kurbo::Vec2::default(),
        Fill::NonZero,
        &anyrender::Paint::from(color),
        1.0,
        transform,
        None,
        std::iter::once(anyrender::Glyph { id: id.to_u32(), x: glyph_run.offset() + glyph_run.advance(), y: glyph_run.baseline() }),
        AntiAliasing::Enabled,
    );
}

/// The glyph runs of a line, in order (matching the order of the recorded `RunRecord`s).
pub(crate) fn glyph_runs<'a, 'b>(
    line: &'b Line<'a, TextBrush>,
) -> impl Iterator<Item = GlyphRun<'a, TextBrush>> + 'b {
    line.items().filter_map(|item| match item {
        PositionedLayoutItem::GlyphRun(glyph_run) => Some(glyph_run),
        PositionedLayoutItem::InlineBox(_) => None,
    })
}

/// Draw a glyph run's glyphs in a single colour.
pub(crate) fn draw_glyph_run(
    scene: &mut impl PaintScene,
    glyph_run: &GlyphRun<'_, TextBrush>,
    color: Color,
    transform: Affine,
) {
    let run = glyph_run.run();
    let font_size = run.font_size();
    // Zero-size text is invisible, but hinting can give its glyphs ink. Fully
    // transparent text is skipped too: backends draw color (emoji) glyphs opaque.
    if font_size <= 0.0 || color.components[3] <= 0.0 {
        return;
    }
    let glyph_xform = run
        .synthesis()
        .skew()
        .map(|angle| Affine::skew(-angle.to_radians().tan() as f64, 0.0));

    let embolden = if FONT_EMBOLDEN_ENABLED {
        font_embolden(font_size as f64, color, transform)
    } else {
        kurbo::Vec2::default()
    };

    let normalized_coords: &[i16] = bytemuck::cast_slice(run.normalized_coords());
    scene.draw_glyphs(
        run.font(),
        font_size,
        !FONT_EMBOLDEN_ENABLED,
        normalized_coords,
        embolden,
        Fill::NonZero,
        &anyrender::Paint::from(color),
        1.0,
        transform,
        glyph_xform,
        glyph_run.positioned_glyphs().map(|glyph| anyrender::Glyph {
            id: glyph.id as _,
            x: glyph.x,
            y: glyph.y,
        }),
        AntiAliasing::Enabled,
    );
}

/// The layout-space box covered by a glyph run: its advance horizontally and the font's
/// ascent/descent vertically.
pub(crate) fn glyph_run_rect(glyph_run: &GlyphRun<'_, TextBrush>) -> Rect {
    let metrics = glyph_run.run().font_metrics();
    let x0 = glyph_run.offset() as f64;
    let x1 = x0 + glyph_run.advance() as f64;
    let baseline = glyph_run.baseline() as f64;
    let y0 = baseline - metrics.ascent as f64;
    let y1 = baseline + metrics.descent as f64;
    Rect::new(x0.min(x1), y0.min(y1), x0.max(x1), y0.max(y1))
}

/// Draw selection highlight rectangles for the given byte range in a layout.
/// Uses Parley's Selection type for accurate geometry calculation.
pub(crate) fn draw_text_selection(
    scene: &mut impl PaintScene,
    layout: &Layout<TextBrush>,
    transform: Affine,
    selection_start: usize,
    selection_end: usize,
) {
    let anchor = Cursor::from_byte_index(layout, selection_start, Affinity::Downstream);
    let focus = Cursor::from_byte_index(layout, selection_end, Affinity::Downstream);
    let selection = Selection::new(anchor, focus);

    selection.geometry_with(layout, |rect, _line_idx| {
        let rect = kurbo::Rect::new(rect.x0, rect.y0, rect.x1, rect.y1);
        scene.fill(
            Fill::NonZero,
            transform,
            SELECTION_COLOR,
            None,
            &rect,
            AntiAliasing::Enabled,
        );
    });
}

/// Approximates macOS font smoothing (stem dilation). CoreGraphics dilates each side by an amount
/// in device pixels that grows with the device ppem up to 0.3px (fitted to Safari's ink at 9-72px
/// and 1x-3x scale), and keeps dilating at large sizes, so there is no ppem cutoff. glifo applies
/// the embolden in user units, so the device amounts are divided by the transform's scale.
fn font_embolden(font_size: f64, color: Color, transform: Affine) -> kurbo::Vec2 {
    const MAX_DEVICE_EMBOLDEN: f64 = 0.3;
    let [a, b, c, d, _, _] = transform.as_coeffs();
    let (scale_x, scale_y) = (a.hypot(b), c.hypot(d));
    let device_ppem = font_size * (a * d - b * c).abs().sqrt();
    if scale_x == 0.0 || scale_y == 0.0 || !device_ppem.is_finite() {
        return kurbo::Vec2::default();
    }
    let fs = device_ppem * embolden_scale(color);
    kurbo::Vec2::new(
        (0.0121 * fs).min(MAX_DEVICE_EMBOLDEN) / scale_x,
        (0.015125 * fs).min(MAX_DEVICE_EMBOLDEN) / scale_y,
    )
}

/// Scales Pathfinder's stem-darkening factors by the text's relative luminance. CoreText
/// dilates light text more than dark text; the points are fitted to Safari's ink for text
/// colours from black to white on black and white backgrounds.
fn embolden_scale(color: Color) -> f64 {
    const POINTS: [(f64, f64); 4] = [(0.1, 0.5), (0.125, 0.72), (0.35, 0.72), (1.0, 1.3)];
    let lum = color.discard_alpha().relative_luminance() as f64;
    let mut prev = POINTS[0];
    if lum <= prev.0 {
        return prev.1;
    }
    for point in &POINTS[1..] {
        if lum <= point.0 {
            return prev.1 + (point.1 - prev.1) * (lum - prev.0) / (point.0 - prev.0);
        }
        prev = *point;
    }
    prev.1
}

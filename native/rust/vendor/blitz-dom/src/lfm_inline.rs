//! lfm: an inline element's horizontal margin, border and padding, laid out as browsers lay them
//! out. Parley has no box edges for inline spans, so each edge that has any is a zero-height,
//! in-flow inline box as wide as that side's margin, border and padding: the text around the
//! element moves over, and the painter has the room its background and border take. The boxes'
//! ids carry the element's id with a flag no node id reaches.

use style::properties::ComputedValues;
use style::values::computed::{Length, LengthPercentage};
use style::values::generics::length::GenericMargin;
use style::Zero;

const SPACER: u64 = 1 << 62;

/// No line break beside a word joiner, inline objects included: parley breaks around every inline
/// box, and the joiner keeps an edge with the text it belongs to (UAX 14 LB11 for the text).
pub static GLUE: &parley::LineBreakOverrideFn = &(glue as fn(parley::LineBreakContext) -> Option<bool>);

fn glue(cx: parley::LineBreakContext) -> Option<bool> {
    (cx.before == '\u{2060}' || cx.after == '\u{2060}').then_some(false)
}
const END: u64 = 1 << 61;

/// The id of the spacer at the start (`end` false) or end of an inline element.
pub fn id(node: u64, end: bool) -> u64 {
    SPACER | if end { END } else { 0 } | node
}

/// The element a spacer belongs to, and whether it is the end edge; `None` for any other box.
pub fn owner(id: u64) -> Option<(u64, bool)> {
    (id & SPACER != 0).then_some((id & !(SPACER | END), id & END != 0))
}

/// A side of a box.
#[derive(Clone, Copy)]
pub enum Side { Top, Right, Bottom, Left }

/// The width a side's border takes, in CSS pixels: none when its style is `none` or `hidden`,
/// whatever `border-*-width` computes to (Stylo keeps `medium`, 3px, there).
pub fn border(style: &ComputedValues, side: Side) -> f32 {
    let b = style.get_border();
    let (w, s) = match side {
        Side::Top => (&b.border_top_width, b.border_top_style),
        Side::Right => (&b.border_right_width, b.border_right_style),
        Side::Bottom => (&b.border_bottom_width, b.border_bottom_style),
        Side::Left => (&b.border_left_width, b.border_left_style),
    };
    if s.none_or_hidden() { 0.0 } else { w.0.to_f32_px() }
}

/// One side's margin, padding and border width: left for the start, right for the end
/// (left-to-right text).
fn parts(style: &ComputedValues, end: bool) -> (&GenericMargin<LengthPercentage>, &LengthPercentage, f32) {
    let (m, p) = (style.get_margin(), style.get_padding());
    if end {
        (&m.margin_right, &p.padding_right.0, border(style, Side::Right))
    } else {
        (&m.margin_left, &p.padding_left.0, border(style, Side::Left))
    }
}

/// One side's margin, border and padding in CSS pixels, percentages of the containing block's
/// width `cb`. An anchor-sized margin (anchor positioning) counts as none: it has no anchor here.
pub fn side(style: &ComputedValues, end: bool, cb: f32) -> (f32, f32, f32) {
    let (m, p, b) = parts(style, end);
    let cb = Length::new(cb);
    let margin = match m {
        GenericMargin::LengthPercentage(lp) => lp.resolve(cb).px(),
        _ => 0.0,
    };
    (margin, b, p.resolve(cb).px())
}

/// Whether the side takes any room, before percentages are known.
pub fn has_side(style: &ComputedValues, end: bool) -> bool {
    let (m, p, b) = parts(style, end);
    matches!(m, GenericMargin::LengthPercentage(lp) if !lp.is_zero()) || !p.is_zero() || b != 0.0
}

/// The width percentages of an inline element's margin, border and padding resolve against: its
/// inline root's content box, in CSS pixels (0 while that is unknown, as CSS treats a cyclic
/// percentage during intrinsic sizing).
pub fn containing_width(doc: &crate::BaseDocument, root: crate::NodeId) -> f32 {
    doc.get_node(root).map_or(0.0, |n| {
        let l = n.final_layout();
        (l.size.width - l.padding.left - l.padding.right - l.border.left - l.border.right).max(0.0)
    })
}

/// One line's piece of an inline element (a link, a span): its border box there, in the text
/// layout's units, and whether it holds the element's start and end edges.
#[derive(Clone, Copy, Debug)]
pub struct Fragment {
    pub node: crate::NodeId,
    /// Left, top, right, bottom.
    pub rect: [f64; 4],
    pub start: bool,
    pub end: bool,
}

/// The fragments of every inline element of `root` on one line, ancestors first: the content area
/// of its text (the font's ascent and descent around the baseline), as wide as the atomic boxes in
/// it too (an icon does not make a link taller, as in browsers), its edges (see [`id`]) where the line holds them, and its own padding and border above and below,
/// as browsers paint an inline box and `getBoundingClientRect` measures it. An element with nothing
/// but edges on the line takes the line's height. `scale` is layout units per CSS pixel, `cb` the
/// width percentages resolve against ([`containing_width`]).
pub fn fragments(
    doc: &crate::BaseDocument,
    root: crate::NodeId,
    line: &parley::Line<'_, crate::node::TextBrush>,
    scale: f64,
    cb: f32,
) -> Vec<Fragment> {
    use parley::PositionedLayoutItem;
    let mut frags: Vec<Fragment> = Vec::new();
    // `id` and every inline element around it up to the root.
    let inlines = |mut id: crate::NodeId| {
        std::iter::from_fn(move || {
            while id != root {
                let n = doc.get_node(id)?;
                let here = id;
                id = n.parent?;
                if n.is_non_atomic_inline() {
                    return Some(here);
                }
            }
            None
        })
    };
    let grow = |frags: &mut Vec<Fragment>, node, r: [f64; 4], start: bool, end: bool| match frags.iter_mut().find(|f| f.node == node) {
        Some(f) => {
            f.rect = [f.rect[0].min(r[0]), f.rect[1].min(r[1]), f.rect[2].max(r[2]), f.rect[3].max(r[3])];
            f.start |= start;
            f.end |= end;
        }
        None => frags.push(Fragment { node, rect: r, start, end }),
    };
    let none = [f64::MAX, f64::MAX, f64::MIN, f64::MIN];
    // Text and atomic boxes first; then the edges, which only widen.
    let mut edges = Vec::new();
    for item in line.items() {
        match item {
            PositionedLayoutItem::GlyphRun(run) => {
                let m = run.run().font_metrics();
                let base = run.baseline() as f64;
                let x0 = run.offset() as f64;
                let r = [x0, base - m.ascent as f64, x0 + run.advance() as f64, base + m.descent as f64];
                for n in inlines(run.style().brush.id) {
                    grow(&mut frags, n, r, false, false);
                }
            }
            PositionedLayoutItem::InlineBox(ib) => match owner(ib.id) {
                Some(edge) => edges.push((edge, ib.x as f64, ib.width as f64)),
                None => {
                    let x = ib.x as f64;
                    for n in inlines(crate::NodeId::from_u64(ib.id)) {
                        grow(&mut frags, n, [x, none[1], x + ib.width as f64, none[3]], false, false);
                    }
                }
            },
        }
    }
    let lm = line.metrics();
    for ((el, end), x, w) in edges {
        let el = crate::NodeId::from_u64(el);
        let margin = doc.get_node(el).and_then(|n| n.primary_styles()).map_or(0.0, |s| side(&s, end, cb).0 as f64 * scale);
        let (l, r) = if end { (x, x + w - margin) } else { (x + margin, x + w) };
        grow(&mut frags, el, [l, none[1], r, none[3]], !end, end);
        for n in inlines(el).skip(1) {
            grow(&mut frags, n, [x, none[1], x + w, none[3]], false, false);
        }
    }
    let cbl = Length::new(cb);
    for f in &mut frags {
        if f.rect[1] == f64::MAX {
            f.rect[1] = lm.block_min_coord as f64;
            f.rect[3] = lm.block_max_coord as f64;
        }
        if let Some(s) = doc.get_node(f.node).and_then(|n| n.primary_styles()) {
            let p = s.get_padding();
            f.rect[1] -= (p.padding_top.0.resolve(cbl).px() + border(&s, Side::Top)) as f64 * scale;
            f.rect[3] += (p.padding_bottom.0.resolve(cbl).px() + border(&s, Side::Bottom)) as f64 * scale;
        }
    }
    let depth = |mut id: crate::NodeId| {
        let mut d = 0;
        while let Some(p) = doc.get_node(id).and_then(|n| n.parent) {
            d += 1;
            id = p;
        }
        d
    };
    frags.sort_by_cached_key(|f| depth(f.node));
    frags
}

/// lfm: how an inline root's text, laid out in its own axes (the inline axis along x, its lines
/// stacking down y), shows in a content box `w`×`h` on the page. Vertical writing turns it a quarter
/// clockwise: `vertical-rl` and `sideways-rl` stack lines from the right edge, `vertical-lr` from the
/// left, each line about its own middle `line_mid` (so the turn is per line there); `sideways-lr`
/// turns it a quarter counter-clockwise, reading upwards. Horizontal text is as laid out. What paint
/// draws and what lfm measures of text both go through here (to be offered upstream with the
/// painting).
pub fn text_axes(wm: style::logical_geometry::WritingMode, w: f64, h: f64, line_mid: f64) -> kurbo::Affine {
    if !wm.is_vertical() {
        kurbo::Affine::IDENTITY
    } else if !wm.is_inline_tb() {
        kurbo::Affine::new([0.0, -1.0, 1.0, 0.0, 0.0, h])
    } else if wm.is_vertical_lr() {
        kurbo::Affine::new([0.0, 1.0, -1.0, 0.0, 2.0 * line_mid, 0.0])
    } else {
        kurbo::Affine::new([0.0, 1.0, -1.0, 0.0, w, 0.0])
    }
}

/// lfm: whether `text_axes` turns each line about its own middle (`vertical-lr`), so text is drawn
/// line by line.
pub fn turns_per_line(wm: style::logical_geometry::WritingMode) -> bool {
    wm.is_vertical() && wm.is_inline_tb() && wm.is_vertical_lr()
}

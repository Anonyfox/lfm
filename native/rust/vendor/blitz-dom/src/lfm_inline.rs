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

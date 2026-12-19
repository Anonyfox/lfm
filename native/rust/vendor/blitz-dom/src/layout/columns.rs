//! lfm: multi-column layout (css-multicol-1), to be offered upstream.
//!
//! A multi-column container lays its content out once, as one column at the column width: the
//! flow. The flow is cut into columns between lines and unbreakable boxes. The rules:
//! - two orphans and two widows, as browsers default them;
//! - `break-inside: avoid` keeps a box whole;
//! - `break-before` / `break-after: column`, `page` or `always` force a cut.
//!
//! The columns are balanced to the shortest height that holds the flow in the column count. With
//! `column-fill: auto` and a definite height, they fill to that height instead. Columns the count
//! cannot hold overflow to the inline end. A `column-span: all` child ends a row of columns, is
//! laid out at the container's width, and starts the next row.
//!
//! Then every box in the flow moves to where its top shows: the column, and the row, it starts in.
//! So positions, hit tests and painting need nothing else for a box within one column. A box that
//! a cut crosses records its fragments ([`Fragment`]): the band of its content each column shows,
//! how far each moves, and the piece of its box each shows. A fragment the box goes on from reaches
//! the bottom of its column, so the box's pieces laid end to end are taller than the box: its
//! background and borders paint as that strip, cut into the pieces (`box-decoration-break:
//! slice`), and its client rect unites the pieces. The container's own text is fragmented the same
//! way.
//!
//! What is not done (Chrome does these):
//! - a spanner deeper than a child of the container lays out in its column;
//! - flex, grid and table boxes, boxes that clip their overflow, replaced elements and nested
//!   multi-column containers are not cut: each shows whole in the column it starts in.

use super::{LayoutPassState, resolve_calc_value};
use crate::node::{Node, NodeData};
use crate::{NodeId as DomId, dom_node_id, taffy_node_id};
use std::sync::Arc;
use style::values::computed::length::{NonNegativeLengthOrAuto, NonNegativeLengthPercentageOrNormal};
use style::values::generics::column::ColumnCount;
use style::values::specified::box_::{BreakBetween, BreakWithin};
use style::values::specified::column::{ColumnFill, ColumnSpan};
use taffy::prelude::*;
use taffy::{
    CoreStyle, LayoutInput, LayoutOutput, LayoutPartialTree, MaybeResolve, Point, ResolveOrZero,
    RunMode, SizingMode,
};

/// A multi-column container's columns and rules, in its own coordinates (CSS px, unrounded).
#[derive(Debug, Clone, Default)]
pub struct Columns {
    /// Each column, row by row: the band of the flow it shows and how far that band moves, and
    /// (as `height`) how tall the column shows.
    boxes: Vec<Fragment>,
    /// The column rules: x, and the top and bottom they run between.
    pub rules: Vec<[f32; 3]>,
}

/// A fragment of a box (or of the flow) that columns cut, in the box's own coordinates.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Fragment {
    /// The band of the box's content it shows: from `top` to `bottom`. The first band's top and
    /// the last band's bottom are infinite, so ink beyond the box shows with its edge fragments.
    pub top: f32,
    pub bottom: f32,
    /// How far the band moves from where the box is placed.
    pub dx: f32,
    pub dy: f32,
    /// The piece of the box it shows: from `strip` to `strip + height` of the strip the pieces
    /// make laid end to end. The piece shows at the band's top, moved.
    pub strip: f32,
    pub height: f32,
}

impl Fragment {
    /// Where the piece of the box shows, from where the box is placed: x, y.
    pub fn at(&self) -> (f32, f32) {
        (self.dx, if self.top.is_finite() { self.top } else { 0.0 } + self.dy)
    }
}

/// How tall the strip of a fragmented box's pieces is.
pub fn strip_height(fragments: &[Fragment]) -> f32 {
    fragments.last().map_or(0.0, |f| f.strip + f.height)
}

impl Columns {
    /// How far the flow's point at height `y` moves: its column's offset.
    fn shift_at(&self, y: f32) -> (f32, f32) {
        fragment_at(&self.boxes, y).map_or((0.0, 0.0), |b| (b.dx, b.dy))
    }

    /// The fragments of a box whose border box spans the flow from `y` to `y + h`, placed where
    /// its top shows (moved by `at`); `None` when one column holds it.
    fn fragments(&self, y: f32, h: f32, at: (f32, f32)) -> Option<Arc<[Fragment]>> {
        let hit: Vec<&Fragment> = self.boxes.iter().filter(|b| b.bottom > y && b.top < y + h).collect();
        if hit.len() < 2 {
            return None;
        }
        let last = hit.len() - 1;
        let mut strip = 0.0;
        Some(
            hit.iter()
                .enumerate()
                .map(|(k, b)| {
                    // Each piece runs from the box's top, or its column's, to the column's bottom,
                    // or the box's.
                    let from = if k == 0 { y } else { b.top };
                    let to = if k == last { y + h } else { b.top + b.height };
                    let height = (to - from).max(0.0);
                    let f = Fragment {
                        top: if k == 0 { f32::NEG_INFINITY } else { b.top - y },
                        bottom: if k == last { f32::INFINITY } else { b.bottom - y },
                        dx: b.dx - at.0,
                        dy: b.dy - at.1,
                        strip,
                        height,
                    };
                    strip += height;
                    f
                })
                .collect(),
        )
    }
}

/// The fragment of a fragmented box showing its point at height `y` (its own coordinates).
pub fn fragment_at(fragments: &[Fragment], y: f32) -> Option<&Fragment> {
    fragments.iter().rev().find(|f| f.top <= y).or(fragments.first())
}

/// Whether a node lays its content out in columns: `column-count` or `column-width` set on a
/// block container.
pub(crate) fn is_multicol(node: &Node) -> bool {
    let Some(styles) = node.primary_styles() else { return false };
    stylo_taffy::convert::is_multicol(&styles)
        && matches!(node.taffy_display(), Display::Block | Display::FlowRoot)
        && !node.flags.is_table_root()
}

/// Where a box's layout put it, before columns moved it: a later layout pass that reused the
/// box's parent's cached layout left the moved position in place.
fn flow_location(node: &Node) -> Point<f32> {
    let data = node.layout_data();
    let at = data.unrounded_layout.location;
    match data.lfm_moved {
        Some((flow, moved)) if moved == at => flow,
        _ => at,
    }
}

/// Whether a box is laid out and painted whole: it is not cut, and nothing inside it moves.
fn monolithic(node: &Node) -> bool {
    use style::values::computed::Overflow;
    let clips = node.primary_styles().is_some_and(|s| {
        let b = s.get_box();
        b.overflow_x != Overflow::Visible || b.overflow_y != Overflow::Visible
    });
    clips
        || !matches!(node.taffy_display(), Display::Block | Display::FlowRoot)
        || node.flags.is_table_root()
        || node.layout_data().lfm_columns.is_some()
        || node
            .element_data()
            .is_some_and(|e| super::replaced::is_replaced_element(&e.name.local))
}

fn is_box(node: &Node) -> bool {
    matches!(node.data, NodeData::Element(_) | NodeData::AnonymousBlock(_))
}

/// A piece of the flow no column may cut: its top and bottom, and whether a column may start at
/// its top (`breakable`) or must (`forced`).
#[derive(Clone, Copy)]
struct Atom {
    top: f32,
    bottom: f32,
    breakable: bool,
    forced: bool,
}

impl LayoutPassState<'_> {
    /// Lays out the multi-column container `node_id` (see the module's comment).
    pub(crate) fn compute_columns(&mut self, node_id: taffy::NodeId, inputs: LayoutInput) -> LayoutOutput {
        let id = dom_node_id(node_id);
        let (count, width, fill_auto, gap_style, font_size) = {
            let styles = self.nodes[id].primary_styles().expect("a multi-column container has a style");
            let col = styles.get_column();
            (
                match col.column_count {
                    ColumnCount::Integer(n) => Some(n.0.max(1) as f32),
                    ColumnCount::Auto => None,
                },
                match col.column_width {
                    NonNegativeLengthOrAuto::LengthPercentage(w) => Some(w.0.px()),
                    NonNegativeLengthOrAuto::Auto => None,
                },
                col.column_fill == ColumnFill::Auto,
                styles.get_position().column_gap.clone(),
                styles.get_font().font_size.computed_size().px(),
            )
        };
        let (pb, height_style, min_h, max_h, border_box) = {
            let s = self.child_layout_style(&self.nodes[id]);
            let pw = inputs.parent_size.width;
            let ph = inputs.parent_size.height;
            (
                s.padding().resolve_or_zero(pw, resolve_calc_value) + s.border().resolve_or_zero(pw, resolve_calc_value),
                s.size().height.maybe_resolve(ph, resolve_calc_value),
                s.min_size().height.maybe_resolve(ph, resolve_calc_value),
                s.max_size().height.maybe_resolve(ph, resolve_calc_value),
                s.box_sizing() == taffy::BoxSizing::BorderBox,
            )
        };
        let gap_at = |basis: f32| match &gap_style {
            NonNegativeLengthPercentageOrNormal::Normal => font_size,
            NonNegativeLengthPercentageOrNormal::LengthPercentage(lp) => {
                lp.0.resolve(style::values::computed::CSSPixelLength::new(basis)).px()
            }
        };

        // The box's width: its parent's answer, or what the block's own algorithm gives it.
        let box_width = match inputs.known_dimensions.width {
            Some(w) => w,
            None => {
                let out = self.lay_out_flow(node_id, LayoutInput { run_mode: RunMode::ComputeSize, ..inputs });
                if !matches!(inputs.available_space.width, AvailableSpace::Definite(_)) {
                    // Intrinsic widths: the content's, as many times as the column count asks.
                    let content = out.size.width - pb.horizontal_axis_sum();
                    let w = match (inputs.available_space.width, count) {
                        (AvailableSpace::MaxContent, Some(n)) => {
                            n * width.map_or(content, |w| w.max(content)) + (n - 1.0) * gap_at(0.0)
                        }
                        _ => width.map_or(content, |w| w.min(content).max(0.0)),
                    };
                    return LayoutOutput {
                        size: Size { width: w + pb.horizontal_axis_sum(), height: out.size.height },
                        ..out
                    };
                }
                out.size.width
            }
        };
        if inputs.run_mode == RunMode::ComputeSize && inputs.axis == taffy::RequestedAxis::Horizontal {
            return LayoutOutput::from_outer_size(Size { width: box_width, height: 0.0 });
        }
        let used = (box_width - pb.horizontal_axis_sum()).max(0.0);
        let gap = gap_at(used);
        // css-multicol-1 § 3.4: the used column count and width.
        let n = match (count, width) {
            (Some(c), None) => c,
            (c, Some(w)) => {
                let fit = ((used + gap) / (w + gap)).floor().max(1.0);
                c.map_or(fit, |c| c.min(fit))
            }
            (None, None) => 1.0,
        };
        let w = ((used + gap) / n - gap).max(0.0);

        // The flow: the content laid out as one column, at the column width.
        let flow = self.lay_out_flow(node_id, LayoutInput {
            known_dimensions: Size { width: Some(w + pb.horizontal_axis_sum()), height: inputs.known_dimensions.height },
            available_space: Size {
                width: AvailableSpace::Definite(w + pb.horizontal_axis_sum()),
                height: inputs.available_space.height,
            },
            run_mode: RunMode::PerformLayout,
            ..inputs
        });
        let definite = inputs.known_dimensions.height.or_else(|| {
            height_style.map(|h| if border_box { h } else { h + pb.vertical_axis_sum() })
        });
        let avail = definite.map(|h| (h - pb.vertical_axis_sum()).max(0.0));

        // The pieces of the flow, and the spanners between its rows.
        let mut atoms = Vec::new();
        let mut spanners = Vec::new();
        self.atoms_of(id, 0.0, pb.top, true, true, &mut atoms, Some(&mut spanners));
        atoms.sort_by(|a, b| a.top.total_cmp(&b.top));

        let mut cols = Columns::default();
        let mut row_top = pb.top;
        let mut from = pb.top;
        let mut placed_spanners = Vec::new();
        let rows = spanners.len() + 1;
        for r in 0..rows {
            let last_row = r + 1 == rows;
            let to = spanners.get(r).map_or(f32::INFINITY, |s| s.1);
            let row: Vec<Atom> = atoms.iter().copied().filter(|a| a.top >= from && a.top < to).collect();
            let end = row.iter().map(|a| a.bottom).fold(from, f32::max);
            let fill = if last_row { avail.filter(|_| fill_auto) } else { None };
            let h = fill.unwrap_or_else(|| {
                let b = balance(&row, from, end, n as usize);
                match avail {
                    Some(a) if last_row => b.min(a),
                    _ => b,
                }
            });
            let cuts = pack(&row, from, end, h);
            for (k, &Cut { start: s, end: e, .. }) in cuts.iter().enumerate() {
                let last = last_row && k + 1 == cuts.len();
                cols.boxes.push(Fragment {
                    top: s,
                    bottom: if last { f32::INFINITY } else { e },
                    dx: k as f32 * (w + gap),
                    dy: row_top - s,
                    strip: 0.0,
                    height: 0.0,
                });
            }
            // The columns are as tall as the row's height, whatever each holds.
            let row_h = if row.is_empty() { 0.0 } else { h };
            let n_cuts = cuts.len();
            for b in cols.boxes.iter_mut().rev().take(n_cuts) {
                b.height = row_h;
            }
            for k in 1..cuts.len() {
                let x = pb.left + k as f32 * (w + gap) - gap / 2.0;
                cols.rules.push([x, row_top, row_top + row_h]);
            }
            row_top += row_h;
            if let Some(&(sp, _, flow_bottom)) = spanners.get(r) {
                let (h, mt, mb) = self.lay_out_spanner(sp, used, pb.left, row_top);
                placed_spanners.push(sp);
                row_top += mt + h + mb;
                from = flow_bottom;
            }
        }

        let height = definite.unwrap_or_else(|| {
            let auto = (row_top - pb.top).max(0.0) + pb.vertical_axis_sum();
            auto.min(max_h.unwrap_or(f32::INFINITY)).max(min_h.unwrap_or(0.0))
        });
        let widest = cols.boxes.iter().map(|b| b.dx).fold(0.0, f32::max) + w + pb.horizontal_axis_sum();
        if inputs.run_mode == RunMode::PerformLayout {
            self.relocate(id, 0.0, (0.0, 0.0), &cols, &placed_spanners);
            let own = self.nodes[id].element_data().is_some_and(|e| e.inline_layout_data.is_some());
            let data = self.nodes[id].layout_data_mut();
            data.lfm_fragments = (own && cols.boxes.len() > 1).then(|| {
                let mut own = cols.boxes.clone();
                own[0].top = f32::NEG_INFINITY;
                own.into()
            });
            data.lfm_columns = Some(Arc::new(cols));
        } else {
            // Measuring laid the flow out; the layout that follows must lay it out again.
            self.nodes[id].layout_data_mut().cache.clear();
        }
        LayoutOutput {
            size: Size { width: box_width, height },
            scrollable_overflow_rect: taffy::ScrollableOverflow::new(
                taffy::Rect { left: 0.0, top: 0.0, right: widest.max(box_width), bottom: row_top.max(height) },
                Point { x: false, y: false },
            ),
            baselines: taffy::Baselines::from_first(flow.baselines.first),
            margins_can_collapse_through: false,
            ..flow
        }
    }

    /// The container's own algorithm, run on it without columns (it establishes a block
    /// formatting context).
    fn lay_out_flow(&mut self, node_id: taffy::NodeId, inputs: LayoutInput) -> LayoutOutput {
        let was = self.columns_inner.replace(dom_node_id(node_id));
        let out = self.dispatch_child_layout(node_id, inputs, None);
        self.columns_inner = was;
        out
    }

    /// Lays out a `column-span: all` child across the container's content width `width`, with its
    /// margin box's top at `top`: its height and block margins.
    fn lay_out_spanner(&mut self, sp: DomId, width: f32, left: f32, top: f32) -> (f32, f32, f32) {
        let margin = self
            .child_layout_style(&self.nodes[sp])
            .margin()
            .resolve_or_zero(Some(width), resolve_calc_value);
        let inner = (width - margin.horizontal_axis_sum()).max(0.0);
        let out = self.compute_child_layout(taffy_node_id(sp), LayoutInput {
            known_dimensions: Size { width: Some(inner), height: None },
            parent_size: Size { width: Some(width), height: None },
            known_dimensions_are_definite: Size { width: true, height: true },
            available_space: Size { width: AvailableSpace::Definite(width), height: AvailableSpace::MaxContent },
            run_mode: RunMode::PerformLayout,
            sizing_mode: SizingMode::InherentSize,
            axis: taffy::RequestedAxis::Both,
            vertical_margins_are_collapsible: Line::FALSE,
        });
        let data = self.nodes[sp].layout_data_mut();
        data.lfm_moved = None;
        data.lfm_fragments = None;
        let layout = &mut data.unrounded_layout;
        layout.size = out.size;
        layout.scrollable_overflow_rect = out.scrollable_overflow_rect;
        layout.location = Point { x: left + margin.left, y: top + margin.top };
        (out.size.height, margin.top, margin.bottom)
    }

    /// The pieces of node `id`'s subtree no column may cut into `out`, its border box's top at
    /// `y` in the flow and its content `inset` below that. A box's first piece reaches up to its
    /// top and its last down to its bottom, so no column ends with a lone border. At the
    /// container's own level (`root`), `spanners` collects each `column-span: all` child with the
    /// band of the flow it took.
    #[allow(clippy::too_many_arguments)]
    fn atoms_of(
        &self,
        id: DomId,
        y: f32,
        inset: f32,
        breakable: bool,
        root: bool,
        out: &mut Vec<Atom>,
        mut spanners: Option<&mut Vec<(DomId, f32, f32)>>,
    ) {
        let node = &self.nodes[id];
        let height = node.unrounded_layout().size.height;
        let avoid = node.primary_styles().is_some_and(|s| s.get_box().break_inside != BreakWithin::Auto);
        let start = out.len();
        if let Some(text) = node.element_data().and_then(|e| e.inline_layout_data.as_ref()) {
            let scale = text.layout.scale().max(f32::MIN_POSITIVE);
            let inset = inset + text.block_offset;
            let count = text.layout.len();
            for (i, line) in text.layout.lines().enumerate() {
                let m = line.metrics();
                // Two orphans and two widows, as browsers default them.
                let ok = i == 0 || (i >= 2 && count - i >= 2);
                out.push(Atom {
                    top: y + inset + m.block_min_coord / scale,
                    bottom: y + inset + m.block_max_coord / scale,
                    breakable: ok,
                    forced: false,
                });
            }
        } else if (monolithic(node) && !root)
            || (!root && !node.layout_children.borrow().iter().flatten().any(|&c| is_box(&self.nodes[c])))
        {
            // A box kept whole, or one with nothing in it but its own height.
            out.push(Atom { top: y, bottom: y + height, breakable: true, forced: false });
        } else {
            let children = node.layout_children.borrow().clone().unwrap_or_default();
            let forces = |b: BreakBetween| {
                matches!(b, BreakBetween::Always | BreakBetween::Page | BreakBetween::Left | BreakBetween::Right)
            };
            for c in children {
                let child = &self.nodes[c];
                if !is_box(child) || child.is_out_of_flow() {
                    continue;
                }
                let at = flow_location(child);
                let layout = child.unrounded_layout();
                let (cy, ch) = (y + at.y, layout.size.height);
                let styles = child.primary_styles();
                if let (Some(spanners), Some(s)) = (spanners.as_deref_mut(), styles.as_ref())
                    && s.get_column().column_span == ColumnSpan::All
                {
                    spanners.push((c, cy - layout.margin.top, cy + ch + layout.margin.bottom));
                    continue;
                }
                let (before, after) = styles
                    .as_ref()
                    .map_or((false, false), |s| (forces(s.get_box().break_before), forces(s.get_box().break_after)));
                let k = out.len();
                self.atoms_of(c, cy, layout.padding.top + layout.border.top, !avoid, false, out, None);
                if before && let Some(a) = out.get_mut(k) {
                    a.forced = true;
                }
                if after {
                    out.push(Atom { top: cy + ch, bottom: cy + ch, breakable: true, forced: true });
                }
            }
        }
        if !root && out.len() > start {
            out[start].top = out[start].top.min(y);
            let last = out.len() - 1;
            out[last].bottom = out[last].bottom.max(y + height);
        }
        // A box kept whole: nothing inside it starts a column.
        if avoid || !breakable {
            for a in out.iter_mut().skip(start + 1) {
                a.breakable = false;
                a.forced = false;
            }
        }
    }

    /// Moves each box in node `id`'s flow (its border box's top at `y`, already moved by `at`) to
    /// where its top shows, recording the fragments of each box a cut crosses.
    fn relocate(&mut self, id: DomId, y: f32, at: (f32, f32), cols: &Columns, skip: &[DomId]) {
        let children = self.nodes[id].layout_children.borrow().clone().unwrap_or_default();
        for c in children {
            let child = &self.nodes[c];
            if !is_box(child) || child.is_out_of_flow() || skip.contains(&c) {
                continue;
            }
            let flow = flow_location(child);
            let h = child.unrounded_layout().size.height;
            let whole = monolithic(child);
            let cy = y + flow.y;
            let to = cols.shift_at(cy);
            let moved = Point { x: flow.x + to.0 - at.0, y: flow.y + to.1 - at.1 };
            let fragments = if whole { None } else { cols.fragments(cy, h, to) };
            let data = self.nodes[c].layout_data_mut();
            data.unrounded_layout.location = moved;
            data.lfm_moved = (moved != flow).then_some((flow, moved));
            data.lfm_fragments = fragments;
            if !whole {
                self.relocate(c, cy, to, cols, &[]);
            }
        }
    }

    /// Puts back what columns did to a container's flow, once it no longer has columns.
    pub(crate) fn drop_columns(&mut self, id: DomId) {
        let data = self.nodes[id].layout_data_mut();
        data.lfm_fragments = None;
        if data.lfm_columns.take().is_none() {
            return;
        }
        let mut stack = self.nodes[id].layout_children.borrow().clone().unwrap_or_default();
        while let Some(c) = stack.pop() {
            if !is_box(&self.nodes[c]) {
                continue;
            }
            let data = self.nodes[c].layout_data_mut();
            if let Some((flow, moved)) = data.lfm_moved.take()
                && data.unrounded_layout.location == moved
            {
                data.unrounded_layout.location = flow;
            }
            data.lfm_fragments = None;
            if data.lfm_columns.is_none() {
                stack.extend(self.nodes[c].layout_children.borrow().iter().flatten().copied());
            }
        }
    }
}

/// A column `pack` fills: where it starts and ends in the flow, and how tall it would have to be
/// to end at its next break instead (infinite when none can follow).
struct Cut {
    start: f32,
    end: f32,
    need: f32,
}

/// The columns `atoms` (from `start` to `end`) fill at height `h`. A column ends where the next
/// starts, at the top of the piece that starts it; the margin before that piece is truncated, so
/// the column's content ends at the bottom of its last piece.
fn pack(atoms: &[Atom], start: f32, end: f32, h: f32) -> Vec<Cut> {
    const EPS: f32 = 0.01;
    let mut cuts = Vec::new();
    let (mut s, mut i) = (start, 0);
    // Whether a column starting at `s` with piece `i` may end before piece `j`.
    let may_end = |s: f32, i: usize, j: usize| j > i && atoms[j].top > s + EPS && (atoms[j].breakable || atoms[j].forced);
    let reach = |s: f32, i: usize, j: usize| atoms[i..j].iter().map(|a| a.bottom).fold(s, f32::max) - s;
    loop {
        let limit = s + h;
        let mut cut = None;
        let mut forced = false;
        let mut j = i;
        while j < atoms.len() {
            if may_end(s, i, j) {
                cut = Some(j);
                if atoms[j].forced {
                    forced = true;
                    break;
                }
            }
            if atoms[j].bottom > limit + EPS {
                break;
            }
            j += 1;
        }
        let rest = Cut { start: s, end: end.max(s), need: f32::INFINITY };
        if j == atoms.len() && !forced {
            cuts.push(rest);
            return cuts;
        }
        // Nothing may end the column within its height: the piece too tall for it shows whole.
        let Some(k) = cut.or_else(|| (i + 1..atoms.len()).find(|&k| may_end(s, i, k))) else {
            cuts.push(rest);
            return cuts;
        };
        let need = if forced {
            f32::INFINITY
        } else {
            let next = (k + 1..atoms.len()).find(|&m| may_end(s, i, m)).unwrap_or(atoms.len());
            reach(s, i, next)
        };
        cuts.push(Cut { start: s, end: atoms[k].top, need });
        s = atoms[k].top;
        i = k;
    }
}

/// The height at which `atoms` fit in `n` columns, as Chrome balances them: an even share of the
/// flow (margins and all), or the tallest run of it no column may cut if that is taller, grown
/// by the least that lets some column take more until the columns hold it.
fn balance(atoms: &[Atom], start: f32, end: f32, n: usize) -> f32 {
    let total = (end - start).max(0.0);
    if n <= 1 || total == 0.0 {
        return total;
    }
    // The runs between breaks: the first from the top of the flow, where nothing breaks.
    let (mut tallest, mut top, mut bottom) = (0.0f32, start, start);
    for (k, a) in atoms.iter().enumerate() {
        if k > 0 && a.top > top && (a.breakable || a.forced) {
            tallest = tallest.max(bottom - top);
            top = a.top;
        }
        bottom = bottom.max(a.bottom);
    }
    tallest = tallest.max(bottom - top);
    let mut h = (total / n as f32).max(tallest);
    for _ in 0..atoms.len() + 1 {
        let cuts = pack(atoms, start, end, h);
        if cuts.len() <= n {
            return h;
        }
        let grow = cuts.iter().map(|c| c.need - h).filter(|g| *g > 0.0).fold(f32::INFINITY, f32::min);
        if !grow.is_finite() {
            return h;
        }
        h += grow;
    }
    h
}

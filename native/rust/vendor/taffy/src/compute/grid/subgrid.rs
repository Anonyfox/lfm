//! lfm: subgrids (css-grid-2 § 9).
//!
//! A grid item whose `grid-template-columns` or `-rows` is `subgrid` lays its items out in the
//! tracks of its parent that it spans in that axis, instead of tracks of its own:
//!
//! - its items size the parent's tracks: the parent sizes them as items of its own in that axis
//!   ("lifted"), each in the parent's lines it spans, with the subgrid's margin, border and padding
//!   as extra margin at the subgrid's edges, and half any difference of gaps at its inner lines;
//! - the parent hands the sized tracks down ([`SubgridTracks`]), and the subgrid lays its items
//!   out in fixed tracks of those sizes, so its lines meet the parent's.
//!
//! The subgrid itself sizes none of the tracks it subgrids and is stretched across them. It sees
//! the names of the parent's lines it spans. Without a grid parent, or when it contains its
//! layout, `subgrid` behaves as `none`.
use super::types::{GridItem, GridTrack, NamedLineResolver};
use super::{place_items, AutoRepeatStrategy, OriginZeroLine};
use crate::geometry::{AbsoluteAxis, AbstractAxis, Line, Rect, Size};
use crate::style::AvailableSpace;
use crate::style::{AlignItemsKeyword, AlignSelf, GenericGridPlacement, LengthPercentage};
use crate::sys::{String, Vec};
use crate::tree::{LayoutPartialTreeExt, SizingMode};
use crate::util::ResolveOrZero;
use crate::{CoreStyle, GridContainerStyle, LayoutGridContainer, MaxTrackSizingFunction, MinTrackSizingFunction};

/// The tracks of its parent that a subgrid spans in one axis, measured in its content box
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SubgridAxis {
    /// The size of each track, once the parent has sized them
    pub sizes: Option<Vec<f32>>,
    /// The gutter after each track but the last
    pub gutters: Vec<f32>,
    /// The names of each line: the parent's, then the subgrid's own
    pub names: Vec<Vec<String>>,
}

impl SubgridAxis {
    /// The number of tracks spanned
    pub fn span(&self) -> u16 {
        self.gutters.len() as u16 + 1
    }
}

/// The tracks of its grid parent a subgrid spans, in each axis it subgrids
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SubgridTracks {
    /// Its columns, if it subgrids them
    pub columns: Option<SubgridAxis>,
    /// Its rows, if it subgrids them
    pub rows: Option<SubgridAxis>,
}

impl SubgridTracks {
    /// The tracks in `axis`, if subgridded
    pub(super) fn get(&self, axis: AbstractAxis) -> Option<&SubgridAxis> {
        match axis {
            AbstractAxis::Inline => self.columns.as_ref(),
            AbstractAxis::Block => self.rows.as_ref(),
        }
    }
}

/// How a subgrid child takes the tracks it spans in one axis
#[derive(Debug, Clone)]
struct Plan {
    /// Its margin, border and padding at its start and end edges
    insets: Line<f32>,
    /// Its own gap, if it sets one
    gap: Option<f32>,
    /// The names of its lines
    names: Vec<Vec<String>>,
    /// The gutters of the parent between the tracks it spans, before they are sized
    parent_gutters: Vec<f32>,
}

impl Plan {
    /// Half the difference of the subgrid's gap and the parent's gutter `gutter`, taken from each
    /// track beside an inner line
    fn half(&self, gutter: f32) -> f32 {
        self.gap.map_or(0.0, |gap| (gap - gutter) / 2.0)
    }

    /// The margin an item of the subgrid takes at line `line` (origin-zero, in the subgrid)
    fn extra(&self, line: i16) -> f32 {
        let span = self.parent_gutters.len() as i16 + 1;
        match line {
            l if l <= 0 => self.insets.start,
            l if l >= span => self.insets.end,
            l => self.half(self.parent_gutters[l as usize - 1]),
        }
    }

    /// The tracks the subgrid lays out in, from the parent's track `sizes` (once sized) and
    /// `gutters` between them
    fn axis(&self, sizes: Option<Vec<f32>>, gutters: &[f32]) -> SubgridAxis {
        let span = gutters.len() + 1;
        let sizes = sizes.map(|sizes| {
            (0..span)
                .map(|t| {
                    let start = if t == 0 { self.insets.start } else { self.half(gutters[t - 1]) };
                    let end = if t + 1 == span { self.insets.end } else { self.half(gutters[t]) };
                    (sizes[t] - start - end).max(0.0)
                })
                .collect()
        });
        SubgridAxis {
            sizes,
            gutters: gutters.iter().map(|&g| self.gap.unwrap_or(g)).collect(),
            names: self.names.clone(),
        }
    }
}

/// A subgrid child of a grid, with how it takes the grid's tracks in each axis it subgrids
pub(super) struct SubgridChild {
    /// Its index among the grid's items
    index: usize,
    /// The items lifted out of it, among the grid's items
    lifted: core::ops::Range<usize>,
    /// Its margins
    margins: Rect<f32>,
    /// Its columns' plan
    columns: Option<Plan>,
    /// Its rows' plan
    rows: Option<Plan>,
}

/// The tracks a grid parent last handed `node` down, in the axes its style still subgrids
pub(super) fn own_tracks<Tree: LayoutGridContainer>(
    tree: &Tree,
    node: crate::NodeId,
    style: &Tree::GridContainerStyle<'_>,
) -> SubgridTracks {
    let Some(mut tracks) = tree.lfm_subgrid_tracks(node) else { return SubgridTracks::default() };
    if style.lfm_subgrid(AbsoluteAxis::Horizontal, None).is_none() {
        tracks.columns = None;
    }
    if style.lfm_subgrid(AbsoluteAxis::Vertical, None).is_none() {
        tracks.rows = None;
    }
    tracks
}

/// A subgridded axis's tracks: fixed at the sizes handed down, or `auto` until they are sized
pub(super) fn fix_tracks(tracks: &mut Vec<GridTrack>, axis: Option<&SubgridAxis>) {
    let Some(axis) = axis else { return };
    let span = axis.span() as usize;
    tracks.clear();
    tracks.push(GridTrack::gutter(LengthPercentage::length(0.0)));
    for t in 0..span {
        tracks.push(match &axis.sizes {
            Some(sizes) => {
                GridTrack::new(MinTrackSizingFunction::length(sizes[t]), MaxTrackSizingFunction::length(sizes[t]))
            }
            None => GridTrack::new(MinTrackSizingFunction::auto(), MaxTrackSizingFunction::auto()),
        });
        let gutter = if t + 1 < span { axis.gutters[t] } else { 0.0 };
        tracks.push(GridTrack::gutter(LengthPercentage::length(gutter)));
    }
    tracks.first_mut().unwrap().collapse();
    tracks.last_mut().unwrap().collapse();
}

/// Clamp an item's definite lines into a subgridded axis's `span` tracks before it is placed, so
/// it is auto-placed where its clamped lines are free, as Chrome places it
pub(super) fn clamp_placement(
    placement: Line<GenericGridPlacement<OriginZeroLine>>,
    span: u16,
) -> Line<GenericGridPlacement<OriginZeroLine>> {
    use GenericGridPlacement::{Auto, Line as At, Span};
    let lines = match (placement.start, placement.end) {
        (At(start), At(end)) if start == end => Some((start.0, start.0 + 1)),
        (At(start), At(end)) => Some((start.0.min(end.0), start.0.max(end.0))),
        (At(start), Span(n)) => Some((start.0, start.0 + n as i16)),
        (At(start), Auto) => Some((start.0, start.0 + 1)),
        (Span(n), At(end)) => Some((end.0 - n as i16, end.0)),
        (Auto, At(end)) => Some((end.0 - 1, end.0)),
        _ => None,
    };
    match (lines, placement.start, placement.end) {
        (Some((start, end)), _, _) => {
            let mut line = Line { start: OriginZeroLine(start), end: OriginZeroLine(end) };
            clamp(&mut line, span);
            Line { start: At(line.start), end: At(line.end) }
        }
        (None, Auto, Span(n)) => Line { start: Auto, end: Span(n.min(span)) },
        (None, Span(n), Auto) => Line { start: Span(n.min(span)), end: Auto },
        _ => placement,
    }
}

/// Clamp a placement into a subgridded axis's `span` tracks, as an overlarge grid clamps
/// (css-grid-2 § 9: a subgrid has no implicit tracks in the axes it subgrids)
pub(super) fn clamp(line: &mut Line<OriginZeroLine>, span: u16) {
    let last = span as i16;
    let start = line.start.0.clamp(0, last - 1);
    let end = line.end.0.clamp(start + 1, last);
    *line = Line { start: OriginZeroLine(start), end: OriginZeroLine(end) };
}

/// Lift the items of each subgrid child among `items` (in the grid's lines `names` resolves) into
/// `items`, to size the tracks they span, and mark the subgrids as sizing none of them. Returns
/// the subgrid children, to hand their tracks down with [`publish`].
pub(super) fn lift<Tree: LayoutGridContainer>(
    tree: &Tree,
    items: &mut Vec<GridItem>,
    names: &NamedLineResolver<Tree::CustomIdent>,
    gaps: Size<f32>,
    basis: Option<f32>,
) -> Vec<SubgridChild> {
    let mut children = Vec::new();
    let mut lifted = Vec::new();
    let own = items.len();
    for index in 0..own {
        if !(items[index].lfm_subgrid.width || items[index].lfm_subgrid.height) {
            continue;
        }
        let item = &items[index];
        let gutters = |axis: AbstractAxis| alloc_gutters(item.span(axis), gaps.get(axis));
        let placement = Size { width: item.column, height: item.row };
        let (plans, insets) = plans_of(tree, item.node, item.lfm_subgrid, placement, names, gutters, basis);
        let first = own + lifted.len();
        lift_items(tree, item, &plans, insets, basis, &mut lifted);
        items[index].lfm_sizes = Size { width: plans.width.is_none(), height: plans.height.is_none() };
        let margins = tree
            .get_grid_child_style(items[index].node)
            .margin()
            .resolve_or_zero(basis, |val, basis| tree.calc(val, basis));
        children.push(SubgridChild {
            index,
            lifted: first..own + lifted.len(),
            margins,
            columns: plans.width,
            rows: plans.height,
        });
    }
    items.extend(lifted);
    children
}

/// `span - 1` gutters of `gap`
fn alloc_gutters(span: u16, gap: f32) -> Vec<f32> {
    core::iter::repeat_n(gap, span.saturating_sub(1) as usize).collect()
}

/// The plan of the subgrid `node`, placed at `placement` in the lines `names` resolves, in each of
/// the axes `subgrid`, and its margin, border and padding
fn plans_of<Tree: LayoutGridContainer>(
    tree: &Tree,
    node: crate::NodeId,
    subgrid: Size<bool>,
    placement: Size<Line<OriginZeroLine>>,
    names: &NamedLineResolver<Tree::CustomIdent>,
    gutters: impl Fn(AbstractAxis) -> Vec<f32>,
    basis: Option<f32>,
) -> (Size<Option<Plan>>, Size<Line<f32>>) {
    let calc = |val, basis| tree.calc(val, basis);
    let style = tree.get_grid_child_style(node);
    let edges = style.margin().resolve_or_zero(basis, calc)
        + style.padding().resolve_or_zero(basis, calc)
        + style.border().resolve_or_zero(basis, calc);
    drop(style);
    let insets = Size {
        width: Line { start: edges.left, end: edges.right },
        height: Line { start: edges.top, end: edges.bottom },
    };
    let container = tree.get_grid_container_style(node);
    let plan = |axis: AbstractAxis| {
        if !subgrid.get(axis) {
            return None;
        }
        let line = placement.get(axis);
        let abs = axis.as_abs_naive();
        let own = container.lfm_subgrid(abs, Some(line.span()))?;
        let mut names = names.lfm_line_names(abs, line.start.0, line.end.0);
        for (set, more) in names.iter_mut().zip(own.names) {
            set.extend(more);
        }
        Some(Plan {
            insets: insets.get(axis),
            gap: own.gap.map(|gap| gap.resolve_or_zero(basis, calc)),
            names,
            parent_gutters: gutters(axis),
        })
    };
    (Size { width: plan(AbstractAxis::Inline), height: plan(AbstractAxis::Block) }, insets)
}

/// The tracks a subgrid lays out in before its parent sized them
fn estimate(plans: &Size<Option<Plan>>) -> SubgridTracks {
    let axis = |plan: &Option<Plan>| plan.as_ref().map(|p| p.axis(None, &p.parent_gutters));
    SubgridTracks { columns: axis(&plans.width), rows: axis(&plans.height) }
}

/// Lift the items of the subgrid `sub` (an item of the grid being sized, in its lines) into
/// `out`, and the items of the subgrids among them in the axes they share.
fn lift_items<Tree: LayoutGridContainer>(
    tree: &Tree,
    sub: &GridItem,
    plans: &Size<Option<Plan>>,
    insets: Size<Line<f32>>,
    basis: Option<f32>,
    out: &mut Vec<GridItem>,
) {
    let tracks = estimate(plans);
    let style = tree.get_grid_container_style(sub.node);
    let (align, justify) = (style.align_items(), style.justify_items());
    let strategy = Size {
        width: AutoRepeatStrategy::MinRepetitionsThatDoOverflow,
        height: AutoRepeatStrategy::MinRepetitionsThatDoOverflow,
    };
    let placed = place_items(tree, sub.node, &style, &tracks, Size::NONE, strategy, align, justify);
    drop(style);
    let sizes = Size { width: plans.width.is_some(), height: plans.height.is_some() };
    for mut item in placed.items {
        let mut extra = Rect::ZERO;
        for axis in [AbstractAxis::Inline, AbstractAxis::Block] {
            let at = sub.placement(axis);
            let carried = edges(sub.lfm_extra, axis);
            let (line, edge) = match plan_in(plans, axis) {
                Some(plan) => {
                    let own = item.placement(axis);
                    let span = at.span() as i16;
                    let line = Line { start: shift(at.start, own.start.0), end: shift(at.start, own.end.0) };
                    let start = plan.extra(own.start.0) + if own.start.0 <= 0 { carried.start } else { 0.0 };
                    let end = plan.extra(own.end.0) + if own.end.0 >= span { carried.end } else { 0.0 };
                    (line, Line { start, end })
                }
                // In an axis it does not subgrid, the item lies anywhere in the subgrid's area.
                None => {
                    let inset = insets.get(axis);
                    (at, Line { start: inset.start + carried.start, end: inset.end + carried.end })
                }
            };
            match axis {
                AbstractAxis::Inline => {
                    item.column = line;
                    (extra.left, extra.right) = (edge.start, edge.end);
                }
                AbstractAxis::Block => {
                    item.row = line;
                    (extra.top, extra.bottom) = (edge.start, edge.end);
                }
            }
        }
        item.lfm_extra = extra;
        item.lfm_sizes = sizes;
        // Baselines are shared within a grid's own rows; a lifted item sizes, it is not aligned.
        if item.align_self.keyword == AlignItemsKeyword::Baseline {
            item.align_self = AlignSelf::START;
        }
        // A subgrid among them in an axis it shares passes its own items on in that axis.
        let nested =
            Size { width: item.lfm_subgrid.width && sizes.width, height: item.lfm_subgrid.height && sizes.height };
        if nested.width || nested.height {
            let gutters = |axis: AbstractAxis| {
                let gutter = tracks.get(axis).and_then(|t| t.gutters.first().copied()).unwrap_or(0.0);
                alloc_gutters(item.span(axis), gutter)
            };
            // Its lines in the subgrid, where the subgrid's names resolve
            let back = |line: Line<OriginZeroLine>, from: OriginZeroLine| Line {
                start: shift(line.start, -from.0),
                end: shift(line.end, -from.0),
            };
            let local = Size { width: back(item.column, sub.column.start), height: back(item.row, sub.row.start) };
            let (inner, inner_insets) = plans_of(tree, item.node, nested, local, &placed.name_resolver, gutters, basis);
            item.lfm_sizes = Size { width: sizes.width && !nested.width, height: sizes.height && !nested.height };
            lift_items(tree, &item, &inner, inner_insets, basis, out);
        }
        item.source_order = u16::MAX;
        out.push(item);
    }
}

/// `line` moved by `by` lines
fn shift(line: OriginZeroLine, by: i16) -> OriginZeroLine {
    OriginZeroLine(line.0 + by)
}

/// The plan in `axis`, if the subgrid subgrids it
fn plan_in(plans: &Size<Option<Plan>>, axis: AbstractAxis) -> Option<&Plan> {
    match axis {
        AbstractAxis::Inline => plans.width.as_ref(),
        AbstractAxis::Block => plans.height.as_ref(),
    }
}

/// The start and end of `rect` in `axis`
fn edges(rect: Rect<f32>, axis: AbstractAxis) -> Line<f32> {
    match axis {
        AbstractAxis::Inline => Line { start: rect.left, end: rect.right },
        AbstractAxis::Block => Line { start: rect.top, end: rect.bottom },
    }
}

/// Once a grid's columns are sized, lay each subgrid child that subgrids its rows but not its
/// columns out across its columns, and give the items lifted out of it the widths it gives them:
/// their grid areas across while they size the rows.
pub(super) fn measure_across<Tree: LayoutGridContainer>(
    tree: &mut Tree,
    children: &[SubgridChild],
    items: &mut [GridItem],
    columns: &[GridTrack],
) {
    for child in children.iter().filter(|c| c.rows.is_some() && c.columns.is_none()) {
        let lines = items[child.index].placement_indexes(AbstractAxis::Inline);
        let area: f32 = columns[(lines.start as usize + 1)..(lines.end as usize)].iter().map(|t| t.base_size).sum();
        let width = (area - child.margins.left - child.margins.right).max(0.0);
        tree.perform_child_layout(
            items[child.index].node,
            Size { width: Some(width), height: None },
            Size { width: Some(area), height: None },
            Size { width: AvailableSpace::Definite(area), height: AvailableSpace::MaxContent },
            SizingMode::InherentSize,
            Line::FALSE,
        );
        for item in &mut items[child.lifted.clone()] {
            let Some(layout) = tree.lfm_unrounded_layout(item.node) else { continue };
            item.lfm_cross_area.width = Some(layout.size.width + layout.margin.left + layout.margin.right);
            (item.lfm_extra.left, item.lfm_extra.right) = (0.0, 0.0);
            item.known_dimensions_cache = None;
            item.grid_area_size_cache = None;
        }
    }
}

/// Which of a grid's axes are sized, and whether its tracks are aligned (their offsets final)
#[derive(Clone, Copy)]
pub(super) struct Stage {
    /// Whether the columns are sized
    pub columns: bool,
    /// Whether the rows are sized
    pub rows: bool,
    /// Whether the tracks are aligned
    pub aligned: bool,
}

/// Hand each subgrid child the grid's tracks it spans, as far as they are sized
pub(super) fn publish<Tree: LayoutGridContainer>(
    tree: &mut Tree,
    children: &[SubgridChild],
    items: &[GridItem],
    columns: &[GridTrack],
    rows: &[GridTrack],
    stage: Stage,
) {
    for child in children {
        let item = &items[child.index];
        let axis = |plan: &Option<Plan>, axis: AbstractAxis, tracks: &[GridTrack], sized: bool| {
            let plan = plan.as_ref()?;
            if !sized {
                return Some(plan.axis(None, &plan.parent_gutters));
            }
            let lines = item.placement_indexes(axis);
            let spanned: Vec<usize> = ((lines.start as usize + 1)..(lines.end as usize)).step_by(2).collect();
            let sizes = spanned.iter().map(|&t| tracks[t].base_size).collect();
            let gutters: Vec<f32> = spanned
                .windows(2)
                .map(|pair| {
                    let (t, next) = (pair[0], pair[1]);
                    if stage.aligned {
                        tracks[next].offset - tracks[t].offset - tracks[t].base_size
                    } else {
                        tracks[t + 1].base_size
                    }
                })
                .collect();
            Some(plan.axis(Some(sizes), &gutters))
        };
        let tracks = SubgridTracks {
            columns: axis(&child.columns, AbstractAxis::Inline, columns, stage.columns),
            rows: axis(&child.rows, AbstractAxis::Block, rows, stage.rows),
        };
        tree.lfm_set_subgrid_tracks(item.node, tracks);
    }
}

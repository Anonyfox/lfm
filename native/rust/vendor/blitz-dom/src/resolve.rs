//! Resolve style and layout

use blitz_traits::node_id::NodeId;
use std::cell::RefCell;

use debug_timer::debug_timer;
use kurbo::{Affine, Rect};
use parley::LayoutContext;

#[cfg(feature = "parallel-construct")]
use rayon::prelude::*;

// FIXME: static thread_local FontCtx isn't necessarily correct in multi-document context.
// Should use thread_local crate with ThreadLocal value store in the Document.
thread_local! {
    pub(crate) static LAYOUT_CTX: RefCell<Option<Box<LayoutContext<TextBrush>>>> = const { RefCell::new(None) };
}

use taffy::AvailableSpace;

use crate::{
    BaseDocument,
    document::DocumentFlags,
    layout::{
        LayoutPassState,
        construct::{
            ConstructionTask, ConstructionTaskData, ConstructionTaskResult,
            ConstructionTaskResultData, LayoutChildren, collect_layout_children,
        },
        damage::{ALL_DAMAGE, CONSTRUCT_BOX, CONSTRUCT_DESCENDENT, CONSTRUCT_FC},
        inline::build_inline_layout_into,
    },
    node::TextBrush,
};

impl BaseDocument {
    /// Restyle the tree and then relayout it
    pub fn resolve(&mut self, current_time_for_animations: f64) {
        // lfm: container queries are answered from a container's last layout; where this layout
        // gave a queried container another size, its subtree is styled and laid out again, until
        // the sizes settle (three rounds at most), so styles always match the layout they sit in.
        self.resolve_once(current_time_for_animations);
        for _ in 0..3 {
            let moved: Vec<NodeId> = self
                .nodes
                .iter()
                .filter(|(_, n)| {
                    let seen = n.container_seen.load(std::sync::atomic::Ordering::Relaxed);
                    seen != u64::MAX && seen != n.container_size_bits()
                })
                .map(|(id, _)| id)
                .collect();
            if moved.is_empty() {
                return;
            }
            for id in moved {
                if let Some(n) = self.get_node_mut(id) {
                    // Answered again by the queries the restyle makes; a container nothing queries
                    // any more (hidden, or its rules gone) is not checked again.
                    n.container_seen.store(u64::MAX, std::sync::atomic::Ordering::Relaxed);
                    n.set_restyle_hint(style::invalidation::element::restyle_hints::RestyleHint::restyle_subtree());
                }
            }
            self.resolve_once(current_time_for_animations);
        }
    }

    fn resolve_once(&mut self, current_time_for_animations: f64) {
        // lfm: font stacks match this document's own @font-face rules (see lfm_fonts).
        let _fonts = crate::lfm_fonts::enter(self.id());
        if self.root_node().first_element_child().is_none() {
            #[cfg(feature = "tracing")]
            tracing::warn!("No DOM - not resolving");
            return;
        }

        // Process messages that have been sent to our message channel (e.g. loaded resource)
        self.handle_messages();

        // While render-blocking resources (e.g. stylesheets linked from the `<head>`) are
        // still loading, don't resolve styles or layout (matching how browsers block
        // rendering). Resolving styles before the document's stylesheets have loaded would
        // give elements computed styles based on an incomplete cascade, and a later restyle
        // (once the stylesheet loads) would treat those as genuine "before-change styles",
        // spuriously starting CSS transitions from unstyled values. See issue #689.
        //
        // `handle_messages` above must still run so that loaded resources are ingested and
        // this state can clear.
        if self.has_pending_critical_resources() {
            return;
        }

        self.resolve_scroll_animation();

        // Drop scrollbar-activity entries whose fade-out has finished (also
        // sheds entries for removed nodes).
        {
            use crate::node::scrollbar::{FADE_DELAY, FADE_DURATION};
            self.scrollbar_activity
                .retain(|_, last| last.elapsed() < FADE_DELAY + FADE_DURATION);
        }

        let root_node_id = self.root_element().id;
        debug_timer!(timer, feature = "log-phase-times");

        // Apply any device changes (viewport resize, zoom, color-scheme, etc)
        // accumulated since the last resolve as a single device rebuild.
        self.flush_pending_device_changes();

        // we need to resolve stylist first since it will need to drive our layout bits
        self.resolve_stylist(current_time_for_animations);
        timer.record_time("style");

        // Non-incremental mode is "every node is damaged every frame": mark the
        // whole tree and let the same damage pipeline reconstruct and relayout
        // everything.
        if !self.incremental_layout {
            self.mark_all_damaged();
            timer.record_time("mark_all");
        }

        // Propagate damage flags (from mutation and restyles) up and down the tree
        self.propagate_damage_flags(root_node_id);
        timer.record_time("damage");

        // Fix up tree for layout (insert anonymous blocks as necessary, etc)
        self.resolve_layout_children();
        #[cfg(debug_assertions)]
        self.assert_layout_parents_consistent();
        timer.record_time("construct");

        self.resolve_deferred_tasks();
        // Flush background/mask images from style to dedicated storage on the
        // nodes whose style changed (queued by the style traversal and by
        // pseudo-element box construction), fetching any not-yet-loaded images.
        self.flush_pending_style_images();
        timer.record_time("pconstruct");

        // Next we resolve layout with the data resolved by stlist
        self.resolve_layout();
        self.clamp_viewport_scroll();
        self.clamp_scroll_animation();
        self.check_resize_observers();
        timer.record_time("layout");
        self.nodes.bump_geometry_generation();

        // Resolve transforms
        let resolve_all = self.flags.contains(DocumentFlags::RESOLVE_ALL_TRANSFORMS);
        self.flags.remove(DocumentFlags::RESOLVE_ALL_TRANSFORMS);
        self.resolve_transforms(root_node_id, resolve_all);
        timer.record_time("transform");

        // Build paint children / stacking contexts for damaged subtrees. Runs
        // after layout and transforms so that stacking-context roots created by
        // this frame's transforms are picked up, and before damage is cleared.
        self.build_paint_tree(root_node_id);
        timer.record_time("paint_tree");

        // Clear all damage and dirty flags, walking only subtrees which are
        // marked as (potentially) containing damage.
        let doc_node_id = self.root_node().id;
        self.clear_damage_and_dirty_flags(doc_node_id);
        timer.record_time("c_damage");

        // Re-resolve the hover node from the pointer position against the fresh
        // layout. This must run *after* the damage/dirty flags are cleared
        // above, so that the restyle hint and ancestor `dirty_descendants`
        // flags set by any resulting hover change survive into the next resolve
        // pass (the clearing loop would otherwise wipe them). Any resulting
        // restyle is picked up on the next resolve pass; a redraw is requested
        // if the hovered node actually changes.
        self.refresh_hover();

        let mut subdoc_is_animating = false;
        for &node_id in &self.sub_document_nodes {
            let node = &mut self.nodes[node_id];
            let size = node.final_layout().size;
            if let Some(mut sub_doc) = node.subdoc_mut().map(|doc| doc.inner_mut()) {
                // Set viewport
                // viewport_mut handles change detection. So we just unconditionally set the values;
                let mut sub_viewport = sub_doc.viewport_mut();
                sub_viewport.hidpi_scale = self.viewport.hidpi_scale;
                sub_viewport.zoom = self.viewport.zoom;
                sub_viewport.color_scheme = self.viewport.color_scheme;

                let viewport_scale = self.viewport.scale();
                sub_viewport.window_size = (
                    (size.width * viewport_scale) as u32,
                    (size.height * viewport_scale) as u32,
                );
                drop(sub_viewport);

                sub_doc.resolve(current_time_for_animations);

                subdoc_is_animating |= sub_doc.is_animating();
            }
        }
        self.subdoc_is_animating = subdoc_is_animating;
        timer.record_time("subdocs");

        timer.print_times(&format!("Resolve({}): ", self.id()));
    }

    fn resolve_transforms(&mut self, node_id: NodeId, resolve_all: bool) -> Rect {
        if !self.nodes.contains_key(node_id) {
            return Rect::ZERO;
        }

        let scale = self.viewport.scale_f64();

        // Anonymous boxes are never skipped: damage marking walks the DOM
        // parent chain, which bypasses them, so a damaged descendant may be
        // reachable only through an undamaged anonymous box.
        if !resolve_all
            && !self.nodes[node_id].is_anonymous()
            && !self.nodes[node_id]
                .damage()
                .map(|d| d.contains(style::selector_parser::RestyleDamage::RECALCULATE_OVERFLOW))
                .unwrap_or(false)
        {
            let node = &self.nodes[node_id];
            let location = node.final_layout().location.map(|v| v as f64 * scale);

            let mut transform = Affine::translate((location.x, location.y));
            if let Some(t) = node.transform().as_deref() {
                transform *= *t
            }

            let overflow = *node.scrollable_overflow();
            return transform.transform_rect_bbox(overflow);
        }

        let transform = self.nodes[node_id].set_transform(scale as f32);

        let w = self.nodes[node_id].final_layout().size.width as f64 * scale;
        let h = self.nodes[node_id].final_layout().size.height as f64 * scale;
        let mut overflow = Rect::new(0.0, 0.0, w, h);

        let layout_children = std::mem::take(self.nodes[node_id].layout_children.get_mut());

        if let Some(ref children) = layout_children {
            for &child_id in children {
                // Out-of-flow children are laid out relative to their containing
                // block, not their DOM parent: they are visited (and their overflow
                // accounted for) via the containing block's hoisted list below.
                if self.nodes[child_id].is_out_of_flow() {
                    continue;
                }
                let child_rect_in_self = self.resolve_transforms(child_id, resolve_all);
                overflow = overflow.union(child_rect_in_self);
            }
        }
        let hoisted_children =
            std::mem::take(&mut *self.nodes[node_id].hoisted_children.borrow_mut());
        for &child_id in &hoisted_children {
            if !self.nodes.contains_key(child_id) {
                continue;
            }
            let child_rect_in_self = self.resolve_transforms(child_id, resolve_all);
            overflow = overflow.union(child_rect_in_self);
        }
        *self.nodes[node_id].hoisted_children.borrow_mut() = hoisted_children;
        for pseudo in [self.nodes[node_id].before(), self.nodes[node_id].after()] {
            let Some(pseudo) = pseudo else { continue };
            if self.nodes[pseudo].is_out_of_flow() {
                continue;
            }
            let child_rect_in_self = self.resolve_transforms(pseudo, resolve_all);
            overflow = overflow.union(child_rect_in_self);
        }

        *self.nodes[node_id].scrollable_overflow_mut() = overflow;
        *self.nodes[node_id].layout_children.get_mut() = layout_children;

        let scaled_x = self.nodes[node_id].final_layout().location.x as f64 * scale;
        let scaled_y = self.nodes[node_id].final_layout().location.y as f64 * scale;

        let full = if let Some(t) = transform {
            Affine::translate((scaled_x, scaled_y)) * t
        } else {
            Affine::translate((scaled_x, scaled_y))
        };

        full.transform_rect_bbox(overflow)
    }

    /// Ensure that the layout_children field is populated for all nodes
    pub fn resolve_layout_children(&mut self) {
        resolve_layout_children_recursive(self, self.root_node().id);

        fn resolve_layout_children_recursive(doc: &mut BaseDocument, node_id: NodeId) {
            // Anonymous blocks and pseudo-elements can be removed from the slab
            // between render passes. Bail out rather than panicking on a stale key.
            if doc.nodes.get(node_id).is_none() {
                return;
            }

            let mut damage = doc.nodes[node_id].damage().unwrap_or(ALL_DAMAGE);
            let _flags = doc.nodes[node_id].flags;

            if damage.intersects(CONSTRUCT_FC | CONSTRUCT_BOX) {
                //} || flags.contains(NodeFlags::IS_INLINE_ROOT) {

                // Deallocate the anonymous blocks created for this node in the
                // previous construction round. They live only in the slab, so
                // reconstructing without freeing them would leak a slab entry per
                // anonymous block per reconstruction.
                let old_anonymous_blocks = std::mem::take(&mut doc.nodes[node_id].anonymous_blocks);
                for anon_id in old_anonymous_blocks {
                    doc.deallocate_anonymous_block(anon_id);
                }

                let mut collected = LayoutChildren::default();
                collect_layout_children(doc, node_id, &mut collected);
                let layout_children = collected.children;
                doc.nodes[node_id].anonymous_blocks = collected.anonymous_blocks;

                // Recurse into newly collected layout children
                for child_id in layout_children.iter().copied() {
                    resolve_layout_children_recursive(doc, child_id);
                    doc.nodes[child_id].layout_parent.set(Some(node_id));
                    if let Some(mut data) = doc.nodes[child_id]
                        .try_stylo_element_data_mut()
                        .and_then(|s| s.get_mut())
                    {
                        data.damage
                            .remove(CONSTRUCT_DESCENDENT | CONSTRUCT_FC | CONSTRUCT_BOX);
                    }
                }

                *doc.nodes[node_id].layout_children.borrow_mut() = Some(layout_children.clone());
                // *doc.nodes[node_id].paint_children.borrow_mut() = Some(layout_children);

                damage.remove(CONSTRUCT_DESCENDENT | CONSTRUCT_FC | CONSTRUCT_BOX);
                // damage.insert(RestyleDamage::RELAYOUT | RestyleDamage::REPAINT);
            } else {
                //if damage.contains(CONSTRUCT_DESCENDENT) {
                let layout_children = doc.nodes[node_id].layout_children.borrow_mut().take();
                if let Some(layout_children) = layout_children {
                    for child_id in layout_children.iter().copied() {
                        // Anonymous blocks and pseudo-elements can be removed from the
                        // slab between render passes; skip stale IDs.
                        if !doc.nodes.contains_key(child_id) {
                            continue;
                        }
                        resolve_layout_children_recursive(doc, child_id);
                        doc.nodes[child_id].layout_parent.set(Some(node_id));
                    }

                    *doc.nodes[node_id].layout_children.borrow_mut() = Some(layout_children);
                }

                // damage.remove(CONSTRUCT_DESCENDENT);
                // damage.insert(RestyleDamage::RELAYOUT | RestyleDamage::REPAINT);
            }

            doc.nodes[node_id].set_damage(damage);
        }
    }

    /// Every layout child must point back at its container via
    /// `layout_parent`, which `propagate_damage_flags` relies on to reach
    /// anonymous boxes.
    #[cfg(debug_assertions)]
    fn assert_layout_parents_consistent(&self) {
        use crate::node::NodeFlags;

        for (parent_id, node) in self.nodes.iter() {
            if !node.flags.contains(NodeFlags::IS_IN_DOCUMENT) {
                continue;
            }
            let Some(children) = node.layout_children.borrow().clone() else {
                continue;
            };
            for child_id in children {
                let Some(child) = self.nodes.get(child_id) else {
                    panic!("layout child {child_id:?} of {parent_id:?} is not in the slab");
                };
                debug_assert_eq!(
                    child.layout_parent.get(),
                    Some(parent_id),
                    "layout_parent of {child_id:?} does not point at its layout container {parent_id:?}"
                );
            }
        }
    }

    /// lfm: an element that was a block container (an inline root with lines of its own) and is
    /// inline content of `root` now, after a viewport change crossed a breakpoint, kept its old
    /// flag and lines; readers of the tree took it for a root still. Clear them (to be offered
    /// upstream).
    fn clear_stale_inline_state(&mut self, root: NodeId) {
        use style::values::specified::box_::{DisplayInside, DisplayOutside};
        use stylo_taffy::CopyStyleGetters;
        let mut stack: Vec<NodeId> = self.nodes[root].children.iter().copied().collect();
        while let Some(id) = stack.pop() {
            let node = &self.nodes[id];
            let Some(element) = node.element_data() else { continue };
            if crate::layout::replaced::is_inline_box_element(&element.name.local) {
                continue;
            }
            let inline_flow = node.primary_styles().is_some_and(|s| {
                let d = s.clone_display();
                d.outside() == DisplayOutside::Inline && d.inside() == DisplayInside::Flow
            });
            if !inline_flow {
                continue;
            }
            stack.extend(node.children.iter().copied());
            let node = &mut self.nodes[id];
            node.flags.reset_construction_flags();
            if let Some(e) = node.element_data_mut() {
                e.take_inline_layout();
            }
        }
    }

    pub fn resolve_deferred_tasks(&mut self) {
        let mut deferred_construction_nodes = std::mem::take(&mut self.deferred_construction_nodes);

        // Deduplicate deferred tasks by node_id to avoid redundant work
        deferred_construction_nodes.sort_unstable_by_key(|task| task.node_id);
        deferred_construction_nodes.dedup_by_key(|task| task.node_id);

        // lfm: spread over helper threads when the embedder asked for them (see lfm_spread).
        #[cfg(not(feature = "parallel-construct"))]
        let helpers = crate::lfm_spread::helpers(deferred_construction_nodes.len());
        #[cfg(feature = "parallel-construct")]
        let helpers = 0;
        if helpers > 0 {
            let results = self.construct_spread(deferred_construction_nodes, helpers);
            self.apply_construction(results);
            return;
        }

        #[cfg(feature = "parallel-construct")]
        let iter = deferred_construction_nodes.into_par_iter();
        #[cfg(not(feature = "parallel-construct"))]
        let iter = deferred_construction_nodes.into_iter();

        let results: Vec<ConstructionTaskResult> = iter
            .map(|task: ConstructionTask| match task.data {
                ConstructionTaskData::InlineLayout(mut layout) => {
                    #[cfg(feature = "parallel-construct")]
                    let mut layout_ctx = LAYOUT_CTX
                        .take()
                        .unwrap_or_else(|| Box::new(LayoutContext::new()));
                    #[cfg(feature = "parallel-construct")]
                    let layout_ctx_mut = &mut layout_ctx;

                    #[cfg(feature = "parallel-construct")]
                    let mut font_ctx = self
                        .thread_font_contexts
                        .get_or(|| RefCell::new(Box::new(self.font_ctx.lock().unwrap().clone())))
                        .borrow_mut();
                    #[cfg(feature = "parallel-construct")]
                    let font_ctx_mut = &mut *font_ctx;

                    #[cfg(not(feature = "parallel-construct"))]
                    let layout_ctx_mut = &mut self.layout_ctx;
                    #[cfg(not(feature = "parallel-construct"))]
                    let font_ctx_mut = &mut *self.font_ctx.lock().unwrap();

                    layout.content_widths = None;
                    build_inline_layout_into(
                        &self.nodes,
                        layout_ctx_mut,
                        font_ctx_mut,
                        &mut layout,
                        self.viewport.scale(),
                        task.node_id,
                    );

                    #[cfg(feature = "parallel-construct")]
                    {
                        LAYOUT_CTX.set(Some(layout_ctx));
                    }

                    // If layout doesn't contain any inline boxes, then it is safe to populate the content_widths
                    // cache during this parallelized stage.
                    // if layout.layout.inline_boxes().is_empty() {
                    //     layout.content_widths();
                    // }

                    ConstructionTaskResult {
                        node_id: task.node_id,
                        data: ConstructionTaskResultData::InlineLayout(layout),
                    }
                }
            })
            .collect();

        self.apply_construction(results);
    }

    /// The results of construction tasks, stored on their nodes.
    fn apply_construction(&mut self, results: Vec<ConstructionTaskResult>) {
        for result in results {
            match result.data {
                ConstructionTaskResultData::InlineLayout(layout) => {
                    self.nodes[result.node_id].clear_layout_cache();
                    self.nodes[result.node_id]
                        .element_data_mut()
                        .unwrap()
                        .inline_layout_data = Some(layout);
                    self.clear_stale_inline_state(result.node_id);
                }
            }
        }

        self.deferred_construction_nodes.clear();
    }

    /// lfm: the tasks done by this thread and `helpers` more, taking them from one queue; the
    /// results in the tasks' order. A helper that cannot be started leaves its share to the rest;
    /// a panic in one reaches the caller, as it would laid out here.
    #[cfg(not(feature = "parallel-construct"))]
    fn construct_spread(&mut self, tasks: Vec<ConstructionTask>, helpers: usize) -> Vec<ConstructionTaskResult> {
        let doc = self.id();
        let scale = self.viewport.scale();
        let copies: Vec<parley::FontContext> = (0..helpers).map(|_| self.font_ctx.lock().unwrap().clone()).collect();
        let queue = std::sync::Mutex::new(tasks.into_iter().enumerate());
        let nodes = &self.nodes;
        let layout_ctx = &mut self.layout_ctx;
        let font_ctx = &mut *self.font_ctx.lock().unwrap();
        let work = |layout_ctx: &mut LayoutContext<TextBrush>, font_ctx: &mut parley::FontContext| {
            let mut done = Vec::new();
            loop {
                let next = queue.lock().unwrap_or_else(|e| e.into_inner()).next();
                let Some((k, task)) = next else { break };
                let task_data = match task.data {
                    ConstructionTaskData::InlineLayout(mut layout) => {
                        layout.content_widths = None;
                        build_inline_layout_into(nodes, layout_ctx, font_ctx, &mut layout, scale, task.node_id);
                        ConstructionTaskResultData::InlineLayout(layout)
                    }
                };
                done.push((k, ConstructionTaskResult { node_id: task.node_id, data: task_data }));
            }
            done
        };
        let work = &work;
        let mut all = std::thread::scope(|s| {
            let started: Vec<_> = copies
                .into_iter()
                .filter_map(|mut font_ctx| {
                    std::thread::Builder::new()
                        .stack_size(16 << 20)
                        .spawn_scoped(s, move || {
                            // Font stacks match this document's own @font-face rules here too.
                            let _fonts = crate::lfm_fonts::enter(doc);
                            work(&mut LayoutContext::new(), &mut font_ctx)
                        })
                        .ok()
                })
                .collect();
            let mut all = work(layout_ctx, font_ctx);
            for helper in started {
                all.extend(helper.join().unwrap_or_else(|e| std::panic::resume_unwind(e)));
            }
            all
        });
        all.sort_unstable_by_key(|(k, _)| *k);
        all.into_iter().map(|(_, r)| r).collect()
    }

    /// Walk the nodes now that they're properly styled and transfer their styles to the taffy style system
    ///
    /// TODO: update taffy to use an associated type instead of slab key
    /// TODO: update taffy to support traited styles so we don't even need to rely on taffy for storage
    pub fn resolve_layout(&mut self) {
        let size = self.stylist.device().au_viewport_size();

        let available_space = taffy::Size {
            width: AvailableSpace::Definite(size.width.to_f32_px()),
            height: AvailableSpace::Definite(size.height.to_f32_px()),
        };

        let root_element_id = crate::taffy_node_id(self.root_element().id);

        // println!("\n\nRESOLVE LAYOUT\n===========\n");

        let mut state = LayoutPassState::new(self);
        #[cfg(feature = "writing-mode")]
        let available_space = {
            state.layout_wm = state.layout_wm_of(crate::dom_node_id(root_element_id));
            if state.layout_wm.is_vertical() {
                available_space.transpose()
            } else {
                available_space
            }
        };
        taffy::compute_root_layout(&mut state, root_element_id, available_space);
        #[cfg(feature = "writing-mode")]
        state.physicalise_and_round_layout(root_element_id);
        #[cfg(not(feature = "writing-mode"))]
        taffy::round_layout(&mut state, root_element_id);

        // println!("\n\n");
        // taffy::print_tree(self, root_node_id)
    }
}

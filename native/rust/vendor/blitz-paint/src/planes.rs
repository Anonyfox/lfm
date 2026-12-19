//! lfm: 3D transforms painted as browsers paint them (css-transforms-2 §6, to be offered
//! upstream). An element whose transform is 3D under a perspective, or that keeps a
//! `preserve-3d` space, paints as planes: its own content, and each child its space keeps, painted
//! apart in their own coordinates, sorted far to near, and each shown through its homography
//! ([`blitz_dom::lfm_space`]). An affine one is replayed as vectors; a perspective goes to the
//! projector the embedder sets, which warps the plane's pixels; without one, the plane is drawn
//! through the affine map nearest its homography at its middle.

use crate::render::BlitzDomPainter;
use crate::text::RunText;
use anyrender::recording::RenderCommand;
use anyrender::{PaintScene, Scene};
use blitz_dom::NodeId;
use blitz_dom::lfm_space::{self as sp, H3, M4};
use kurbo::{Affine, Rect, Shape};
use std::collections::VecDeque;
use std::sync::{Arc, OnceLock};

/// A plane's drawing in its own device pixels, with the text of each glyph run and the figure of
/// each fill and stroke, in order, as a scene that writes text needs them (empty when no scene on
/// this thread asks for run text).
#[derive(Default)]
pub struct Plane {
    pub scene: Scene,
    pub texts: Vec<Option<RunText>>,
    pub figures: Vec<Option<NodeId>>,
}

/// Turns a plane into what shows of it through a perspective: given the plane, the homography
/// from its device pixels to the scene's, the plane's bounds in its own pixels and the area of the
/// scene that shows, the drawing to put in the scene in scene units.
pub type Projector = fn(Plane, H3, Rect, Rect) -> Option<Plane>;

static PROJECTOR: OnceLock<Projector> = OnceLock::new();

/// Sets the projector for every painter of this process, once.
pub fn set_projector(p: Projector) {
    let _ = PROJECTOR.set(p);
}

fn wants_text() -> bool {
    crate::text::run_text_wanted()
}

impl anyrender::RenderContext for Plane {}

impl PaintScene for Plane {
    fn reset(&mut self) {
        self.scene.reset();
        self.texts.clear();
        self.figures.clear();
    }
    fn push_layer(&mut self, fill: peniko::Fill, blend: impl Into<peniko::BlendMode>, alpha: f32, transform: Affine, clip: &impl Shape, filter: Option<Arc<anyrender::Filter>>, backdrop_filter: Option<Arc<anyrender::Filter>>) {
        self.scene.push_layer(fill, blend, alpha, transform, clip, filter, backdrop_filter);
    }
    fn push_clip_layer(&mut self, fill: peniko::Fill, transform: Affine, clip: &impl Shape) {
        self.scene.push_clip_layer(fill, transform, clip);
    }
    fn push_mask_layer(&mut self, fill: peniko::Fill, mode: anyrender::MaskMode, transform: Affine, clip: &impl Shape) {
        self.scene.push_mask_layer(fill, mode, transform, clip);
    }
    fn pop_layer(&mut self) {
        self.scene.pop_layer();
    }
    fn stroke<'a>(&mut self, style: &kurbo::Stroke, transform: Affine, brush: impl Into<anyrender::PaintRef<'a>>, brush_transform: Option<Affine>, shape: &impl Shape, aa: anyrender::AntiAliasing) {
        if wants_text() { self.figures.push(crate::text::current_figure()); }
        self.scene.stroke(style, transform, brush, brush_transform, shape, aa);
    }
    fn fill<'a>(&mut self, style: peniko::Fill, transform: Affine, brush: impl Into<anyrender::PaintRef<'a>>, brush_transform: Option<Affine>, shape: &impl Shape, aa: anyrender::AntiAliasing) {
        if wants_text() { self.figures.push(crate::text::current_figure()); }
        self.scene.fill(style, transform, brush, brush_transform, shape, aa);
    }
    fn draw_glyphs<'a, 's: 'a>(&'s mut self, font: &'a peniko::FontData, font_size: f32, hint: bool, normalized_coords: &'a [anyrender::NormalizedCoord], embolden: kurbo::Vec2, style: impl Into<peniko::StyleRef<'a>>, brush: impl Into<anyrender::PaintRef<'a>>, brush_alpha: f32, transform: Affine, glyph_transform: Option<Affine>, glyphs: impl Iterator<Item = anyrender::Glyph> + Clone, aa: anyrender::AntiAliasing) {
        if wants_text() { self.texts.push(crate::text::take_run_text()); }
        self.scene.draw_glyphs(font, font_size, hint, normalized_coords, embolden, style, brush, brush_alpha, transform, glyph_transform, glyphs, aa);
    }
    fn draw_box_shadow(&mut self, transform: Affine, box_shape: &anyrender::NonUniformRoundedRect, offset: kurbo::Vec2, spread: f64, std_dev: f64, color: peniko::Color, kind: anyrender::BoxShadowKind) {
        self.scene.draw_box_shadow(transform, box_shape, offset, spread, std_dev, color, kind);
    }
}

impl Plane {
    /// Draws the plane into `painter`, transformed, handing each glyph run its text and each fill
    /// and stroke its figure as the plane recorded them.
    pub fn replay<S: PaintScene + ?Sized>(self, painter: &mut S, transform: Affine) {
        if self.texts.is_empty() && self.figures.is_empty() {
            self.scene.replay(painter, transform);
            return;
        }
        let (mut texts, mut figures) = (self.texts.into_iter(), self.figures.into_iter());
        for cmd in &self.scene.commands {
            match cmd {
                RenderCommand::PushLayer(c) => painter.push_layer(c.fill, c.blend, c.alpha, transform * c.transform, &c.clip, c.filter.clone(), c.backdrop_filter.clone()),
                RenderCommand::PushClipLayer(c) => painter.push_clip_layer(c.fill, transform * c.transform, &c.clip),
                RenderCommand::PushMaskLayer(c) => painter.push_mask_layer(c.fill, c.mode, transform * c.transform, &c.clip),
                RenderCommand::PopLayer => painter.pop_layer(),
                RenderCommand::Stroke(c) => {
                    crate::text::put_figure(figures.next().flatten());
                    painter.stroke(&c.style, transform * c.transform, c.brush.as_ref(), c.brush_transform, &c.shape, c.anti_aliasing);
                }
                RenderCommand::Fill(c) => {
                    crate::text::put_figure(figures.next().flatten());
                    painter.fill(c.fill, transform * c.transform, c.brush.as_ref(), c.brush_transform, &c.shape, c.anti_aliasing);
                }
                RenderCommand::GlyphRun(c) => {
                    crate::text::put_run_text(texts.next().flatten());
                    painter.draw_glyphs(&c.font_data, c.font_size, c.hint, &c.normalized_coords, c.embolden, &c.style, c.brush.as_ref(), c.brush_alpha, transform * c.transform, c.glyph_transform, c.glyphs.iter().copied(), c.anti_aliasing);
                }
                RenderCommand::BoxShadow(c) => painter.draw_box_shadow(transform * c.transform, &c.box_shape, c.offset, c.spread, c.std_dev, c.color, c.kind),
            }
        }
        crate::text::put_figure(None);
    }
}

impl BlitzDomPainter<'_, '_> {
    /// Paints `node_id` and the children its 3D space keeps as planes, into `scene`, where the
    /// node's containing block's scrolled content sits at `parent` (scene units).
    pub(crate) fn render_planes(&self, scene: &mut impl PaintScene, node_id: NodeId, parent: Affine, clip_rect: Rect) {
        let dom = self.dom.as_ref();
        let node = &dom.tree()[node_id];
        let cb = node.containing_block().and_then(|c| dom.get_node(c));
        let s = cb.map_or((0.0, 0.0), |c| (c.scroll_offset().x, c.scroll_offset().y));
        let loc = node.final_layout().location;
        let stuck = crate::render::sticky_shift(dom, node, self.height as f64 / self.scale);
        let first = sp::in_block(node, cb, (loc.x as f64 - s.0, loc.y as f64 + stuck - s.1));
        // The containing block's border box, in scene units: where every matrix here maps to.
        let base = parent * Affine::scale(self.scale) * Affine::translate((s.0, s.1));

        let outer_deferred = self.deferred.take();
        let mut planes: Vec<(NodeId, M4, Plane)> = Vec::new();
        let mut queue = VecDeque::from([(node_id, first)]);
        while let Some((id, m)) = queue.pop_front() {
            let n = &dom.tree()[id];
            let keeps = sp::preserves_3d(n);
            self.space.borrow_mut().push((keeps.then_some(id), m));
            let was = self.local_root.replace(Some(id));
            let mut plane = Plane::default();
            self.render_element(&mut plane, id, Affine::IDENTITY, Rect::new(-1e9, -1e9, 1e9, 1e9));
            self.local_root.set(was);
            self.space.borrow_mut().pop();
            let so = n.scroll_offset();
            for (kid, in_space) in self.deferred.take() {
                let k = &dom.tree()[kid];
                let l = k.final_layout().location;
                queue.push_back((kid, sp::in_block(k, Some(n), (l.x as f64 - so.x, l.y as f64 - so.y)).then(&in_space)));
            }
            if !sp::hides_back(n, &m) { planes.push((id, m, plane)); }
        }
        *self.deferred.borrow_mut() = outer_deferred;

        // Far to near; planes at one depth keep the order the page paints them in.
        let depth = |id: NodeId, m: &M4| {
            let size = dom.tree()[id].final_layout().size;
            sp::depth(m, size.width as f64 / 2.0, size.height as f64 / 2.0)
        };
        if planes.len() > 1 {
            planes.sort_by(|a, b| depth(a.0, &a.1).partial_cmp(&depth(b.0, &b.1)).unwrap_or(std::cmp::Ordering::Equal));
        }
        let unscale = [1.0 / self.scale, 0.0, 0.0, 0.0, 1.0 / self.scale, 0.0, 0.0, 0.0, 1.0];
        let base = sp::from_affine(base.as_coeffs());
        let shown = clip_rect + kurbo::Vec2::new(self.initial_x, self.initial_y);
        for (id, m, plane) in planes {
            let h = sp::compose(&base, &sp::compose(&sp::flatten(&m), &unscale));
            if !sp::projective(&h) {
                plane.replay(scene, Affine::new(sp::to_affine(&h)));
                continue;
            }
            let n = &dom.tree()[id];
            let size = n.final_layout().size;
            let own = Rect::new(0.0, 0.0, size.width as f64 * self.scale, size.height as f64 * self.scale);
            let o = *n.scrollable_overflow();
            let reach = Rect::new(o.x0 * self.scale, o.y0 * self.scale, o.x1 * self.scale, o.y1 * self.scale);
            // Outlines and shadows paint outside the box.
            let bounds = own.union(reach).inflate(64.0 * self.scale, 64.0 * self.scale);
            match PROJECTOR.get() {
                Some(project) => {
                    if let Some(out) = project(plane, h, bounds, shown) { out.replay(scene, Affine::IDENTITY); }
                }
                None => {
                    let c = own.center();
                    plane.replay(scene, Affine::new(sp::affine_at(&h, c.x, c.y)));
                }
            }
        }
    }
}

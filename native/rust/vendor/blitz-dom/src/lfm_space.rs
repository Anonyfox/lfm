//! lfm: 3D transforms as browsers paint them (css-transforms-2 §6). Every element is a plane; its
//! map into its containing block is a 4×4 matrix (its own transform, its offset, and the
//! containing block's `perspective`), and a `transform-style: preserve-3d` block keeps its
//! children in its own 3D space, so their matrices compose before anything is flattened. The page
//! shows each plane through the flattening of its matrix: a 3×3 homography, affine without a
//! perspective. Matrices are euclid's: row vectors, `a.then(b)` applies `a` first.

use crate::node::Node;
use euclid::default::{Rect, Transform3D};
use style::values::computed::transform::TransformOperation;
use style::values::computed::CSSPixelLength;
use style::values::generics::transform::{Rotate, Scale, ToMatrix, Translate};
use style::values::specified::box_::BackfaceVisibility;
use style::values::generics::transform::TransformStyle;

/// A plane's matrix in 3D space.
pub type M4 = Transform3D<f64>;

/// A homography, row-major for column vectors: X = (h0 x + h1 y + h2) / W, Y = (h3 x + h4 y + h5)
/// / W, W = h6 x + h7 y + h8.
pub type H3 = [f64; 9];

/// An element's own transform: `transform-origin`, `translate`, `rotate`, `scale` and `transform`
/// composed as the spec orders them, over its border box. `None` without any of them.
pub fn own(node: &Node) -> Option<M4> {
    let styles = node.primary_styles()?;
    let b = styles.get_box();
    if b.transform.0.is_empty()
        && matches!(b.translate, Translate::None)
        && matches!(b.rotate, Rotate::None)
        && matches!(b.scale, Scale::None)
    {
        return None;
    }
    let size = node.final_layout().size;
    let (w, h) = (CSSPixelLength::new(size.width), CSSPixelLength::new(size.height));
    let reference = Rect::new(euclid::point2(CSSPixelLength::new(0.0), CSSPixelLength::new(0.0)), euclid::size2(w, h));
    let op = |o: TransformOperation| o.to_3d_matrix(Some(&reference)).ok();
    let mut m = M4::identity();
    // Applied first: `transform`, then `scale`, `rotate`, `translate` (§6, read from the inside).
    if !b.transform.0.is_empty() {
        m = b.transform.to_transform_3d_matrix_f64(Some(&reference)).ok()?.0;
    }
    if let Scale::Scale(x, y, z) = b.scale {
        m = m.then(&op(TransformOperation::Scale3D(x, y, z))?);
    }
    match &b.rotate {
        Rotate::None => {}
        Rotate::Rotate(a) => m = m.then(&op(TransformOperation::Rotate(*a))?),
        Rotate::Rotate3D(x, y, z, a) => m = m.then(&op(TransformOperation::Rotate3D(*x, *y, *z, *a))?),
    }
    if let Translate::Translate(x, y, z) = &b.translate {
        m = m.then(&op(TransformOperation::Translate3D(x.clone(), y.clone(), *z))?);
    }
    let o = &b.transform_origin;
    let (ox, oy, oz) = (
        o.horizontal.resolve(w).px() as f64,
        o.vertical.resolve(h).px() as f64,
        o.depth.px() as f64,
    );
    Some(M4::translation(-ox, -oy, -oz).then(&m).then(&M4::translation(ox, oy, oz)))
}

/// The perspective an element gives its children: `perspective` around `perspective-origin`, in
/// its border box. `None` without one.
pub fn perspective(node: &Node) -> Option<M4> {
    let styles = node.primary_styles()?;
    let b = styles.get_box();
    let style::values::generics::box_::Perspective::Length(d) = b.perspective else { return None };
    let size = node.final_layout().size;
    let o = &b.perspective_origin;
    let (px, py) = (
        o.horizontal.resolve(CSSPixelLength::new(size.width)).px() as f64,
        o.vertical.resolve(CSSPixelLength::new(size.height)).px() as f64,
    );
    let d = (d.0.px() as f64).max(1.0);
    Some(M4::translation(-px, -py, 0.0).then(&M4::perspective(d)).then(&M4::translation(px, py, 0.0)))
}

/// Whether an element keeps its children in its 3D space: `transform-style: preserve-3d`, unless
/// a grouping property flattens it (overflow clipping, opacity, a filter, a clip path, a mask, a
/// blend mode or isolation).
pub fn preserves_3d(node: &Node) -> bool {
    use style::computed_values::{isolation::T as Isolation, overflow_x::T as Overflow};
    let Some(styles) = node.primary_styles() else { return false };
    let b = styles.get_box();
    if b.transform_style != TransformStyle::Preserve3d { return false; }
    let fx = styles.get_effects();
    let svg = styles.get_svg();
    !(b.overflow_x != Overflow::Visible
        || b.overflow_y != Overflow::Visible
        || fx.opacity < 1.0
        || !fx.filter.0.is_empty()
        || !matches!(svg.clip_path, style::values::generics::basic_shape::ClipPath::None)
        || svg.mask_image.0.iter().any(|i| !matches!(i, style::values::computed::Image::None))
        || fx.mix_blend_mode != style::computed_values::mix_blend_mode::T::Normal
        || b.isolation == Isolation::Isolate)
}

/// Whether the element is hidden because `m`, its matrix in the 3D space it shows in, turns its
/// back to the viewer while `backface-visibility` is `hidden` (Chrome's test: the inverse's z
/// scale is negative).
pub fn hides_back(node: &Node, m: &M4) -> bool {
    let hidden = node.primary_styles().is_some_and(|s| s.get_box().backface_visibility == BackfaceVisibility::Hidden);
    hidden && m.inverse().is_some_and(|i| i.m33 < 0.0)
}

/// Whether a matrix moves anything off the page's plane or through a perspective: one an affine
/// map of x and y does not say.
pub fn is_3d(m: &M4) -> bool {
    m.m13 != 0.0 || m.m23 != 0.0 || m.m31 != 0.0 || m.m32 != 0.0 || m.m33 != 1.0 || m.m34 != 0.0
        || m.m43 != 0.0 || m.m14 != 0.0 || m.m24 != 0.0 || m.m44 != 1.0
}

/// The plane z = 0 seen through `m`: the homography it shows on the page.
pub fn flatten(m: &M4) -> H3 {
    [m.m11, m.m21, m.m41, m.m12, m.m22, m.m42, m.m14, m.m24, m.m44]
}

/// Whether a homography is a perspective: one whose W varies.
pub fn projective(h: &H3) -> bool {
    h[6].abs() > 1e-12 || h[7].abs() > 1e-12 || (h[8] - 1.0).abs() > 1e-12
}

/// How near the viewer the point (x, y) of a plane under `m` is: its depth after the matrix
/// (larger is nearer, as CSS's z axis points out of the screen).
pub fn depth(m: &M4, x: f64, y: f64) -> f64 {
    let w = x * m.m14 + y * m.m24 + m.m44;
    let z = x * m.m13 + y * m.m23 + m.m43;
    if w.abs() < 1e-12 { z } else { z / w }
}

/// The matrix of `node` in its containing block `cb`'s border box, before anything `cb` itself
/// carries: its own transform, then its offset (`at`: its location less `cb`'s scroll), then
/// `cb`'s perspective.
pub fn in_block(node: &Node, cb: Option<&Node>, at: (f64, f64)) -> M4 {
    let mut m = own(node).unwrap_or_else(M4::identity).then(&M4::translation(at.0, at.1, 0.0));
    if let Some(p) = cb.and_then(perspective) { m = m.then(&p); }
    m
}


/// `a` after `b`: the homography that applies `b`, then `a`.
pub fn compose(a: &H3, b: &H3) -> H3 {
    let mut r = [0.0; 9];
    for i in 0..3 {
        for j in 0..3 {
            r[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
        }
    }
    r
}

/// An affine map (kurbo's coefficients) as a homography.
pub fn from_affine(c: [f64; 6]) -> H3 { [c[0], c[2], c[4], c[1], c[3], c[5], 0.0, 0.0, 1.0] }

/// The affine part of a homography that is affine (kurbo's coefficients), divided by its W.
pub fn to_affine(h: &H3) -> [f64; 6] {
    let k = h[8];
    [h[0] / k, h[3] / k, h[1] / k, h[4] / k, h[2] / k, h[5] / k]
}

/// The affine map nearest a homography around (x, y): its first-order expansion there.
pub fn affine_at(h: &H3, x: f64, y: f64) -> [f64; 6] {
    let w = h[6] * x + h[7] * y + h[8];
    let (px, py) = ((h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w);
    let (a, c) = ((h[0] - h[6] * px) / w, (h[1] - h[7] * px) / w);
    let (b, d) = ((h[3] - h[6] * py) / w, (h[4] - h[7] * py) / w);
    [a, b, c, d, px - a * x - c * y, py - b * x - d * y]
}

/// The inverse of a homography, or `None` for a degenerate one.
pub fn invert(h: &H3) -> Option<H3> {
    let [a, b, c, d, e, f, g, hh, i] = *h;
    let det = a * (e * i - f * hh) - b * (d * i - f * g) + c * (d * hh - e * g);
    if det.abs() < 1e-18 || !det.is_finite() { return None; }
    let k = 1.0 / det;
    Some([
        (e * i - f * hh) * k, (c * hh - b * i) * k, (b * f - c * e) * k,
        (f * g - d * i) * k, (a * i - c * g) * k, (c * d - a * f) * k,
        (d * hh - e * g) * k, (b * g - a * hh) * k, (a * e - b * d) * k,
    ])
}

/// Whether an element paints as a plane of its own: it keeps a 3D space for its children, or its
/// transform is 3D and shows through a perspective or may turn its back to a viewer it hides from.
pub fn paints_as_plane(node: &Node, cb: Option<&Node>) -> bool {
    if preserves_3d(node) { return true; }
    let Some(m) = own(node) else { return false };
    is_3d(&m)
        && (m.m14 != 0.0 || m.m24 != 0.0 || m.m44 != 1.0 || m.m34 != 0.0
            || cb.and_then(perspective).is_some()
            || node.primary_styles().is_some_and(|s| s.get_box().backface_visibility == BackfaceVisibility::Hidden))
}

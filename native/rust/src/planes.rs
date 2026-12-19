//! Planes seen through a perspective, painted: blitz-paint's projector ([`blitz_paint::Projector`]).
//!
//! A plane's drawing is painted on its own, at the density the perspective stretches it to, and
//! every pixel of the scene it covers reads it back through the inverse homography, sampled
//! bilinearly, as browsers texture a 3D-transformed layer. A printed page gets the image at the
//! print density, with the plane's text laid over it invisibly where it shows, so it stays
//! selectable and searchable.

use anyrender::recording::{LayerCommand, RenderCommand};
use blitz_dom::lfm_space::{self as sp, H3};
use blitz_paint::Plane;
use kurbo::{Affine, Rect, Shape};
use resvg::tiny_skia;

/// The most pixels a plane is painted with before it is warped.
const MOST: f64 = 16_000_000.0;

/// Sets the projector for this process.
pub(crate) fn install() {
    blitz_paint::set_projector(project);
}

fn project(plane: Plane, h: H3, bounds: Rect, shown: Rect) -> Option<Plane> {
    // A scene that writes text is a printed page.
    let printing = blitz_paint::run_text_wanted();
    let k = if printing { crate::pdf::PRINT_DENSITY } else { 1.0 };
    let inv = sp::invert(&h)?;
    let forward_w = |x: f64, y: f64| h[6] * x + h[7] * y + h[8];
    // Where the plane shows: its bounds through the homography, in front of the viewer, cut to
    // what the scene shows.
    let corners = [(bounds.x0, bounds.y0), (bounds.x1, bounds.y0), (bounds.x1, bounds.y1), (bounds.x0, bounds.y1)];
    const NEAR: f64 = 1e-6;
    let mut seen = Rect::new(f64::MAX, f64::MAX, f64::MIN, f64::MIN);
    let mut add = |(x, y): (f64, f64)| {
        let w = forward_w(x, y);
        let p = ((h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w);
        seen = Rect::new(seen.x0.min(p.0), seen.y0.min(p.1), seen.x1.max(p.0), seen.y1.max(p.1));
    };
    for i in 0..4 {
        let (p, q) = (corners[i], corners[(i + 1) % 4]);
        let (wp, wq) = (forward_w(p.0, p.1), forward_w(q.0, q.1));
        if wp > NEAR { add(p); }
        if (wp > NEAR) != (wq > NEAR) {
            let s = (NEAR - wp) / (wq - wp);
            add((p.0 + s * (q.0 - p.0), p.1 + s * (q.1 - p.1)));
        }
    }
    let area = seen.intersect(shown.inflate(2.0, 2.0));
    if !(area.width() > 0.0 && area.height() > 0.0) { return None; }
    let out = crate::effects::pixels(area, k)?;

    // How finely to paint the plane: as finely as the perspective stretches it at its most.
    let stretch = |x: f64, y: f64| {
        let w = forward_w(x, y);
        if w <= NEAR { return 0.0; }
        let [a, b, c, d, _, _] = sp::affine_at(&h, x, y);
        a.hypot(b).max(c.hypot(d))
    };
    let samples = corners.iter().copied().chain([(bounds.center().x, bounds.center().y)]);
    let mut density = samples.map(|(x, y)| stretch(x, y)).fold(0.0, f64::max).clamp(0.05, 8.0) * k;
    let most = (MOST / (bounds.width() * bounds.height()).max(1.0)).sqrt();
    density = density.min(most);
    let src = crate::effects::pixels(bounds, density)?;
    let flat = crate::effects::flatten(&plane.scene.commands, bounds, density);
    let pm = crate::effects::paint(&flat, 0, src, density)?;

    let (ow, oh) = (out.width() as u32, out.height() as u32);
    let mut dst = tiny_skia::Pixmap::new(ow, oh)?;
    let (sw, sh) = (pm.width() as i64, pm.height() as i64);
    let sdata = pm.data();
    let texel = |x: i64, y: i64| -> [f32; 4] {
        if x < 0 || y < 0 || x >= sw || y >= sh { return [0.0; 4]; }
        let i = ((y * sw + x) * 4) as usize;
        [sdata[i] as f32, sdata[i + 1] as f32, sdata[i + 2] as f32, sdata[i + 3] as f32]
    };
    let ddata = dst.data_mut();
    for j in 0..oh {
        for i in 0..ow {
            // The scene point at this pixel's centre, back on the plane.
            let (qx, qy) = ((out.x0 + i as f64 + 0.5) / k, (out.y0 + j as f64 + 0.5) / k);
            let w = inv[6] * qx + inv[7] * qy + inv[8];
            if w.abs() < 1e-12 { continue; }
            let (x, y) = ((inv[0] * qx + inv[1] * qy + inv[2]) / w, (inv[3] * qx + inv[4] * qy + inv[5]) / w);
            if forward_w(x, y) <= NEAR { continue; }
            let (sx, sy) = (x * density - src.x0 - 0.5, y * density - src.y0 - 0.5);
            let (fx, fy) = (sx.floor(), sy.floor());
            let (tx, ty) = ((sx - fx) as f32, (sy - fy) as f32);
            let (x0, y0) = (fx as i64, fy as i64);
            let (p00, p10, p01, p11) = (texel(x0, y0), texel(x0 + 1, y0), texel(x0, y0 + 1), texel(x0 + 1, y0 + 1));
            let o = ((j * ow + i) * 4) as usize;
            for c in 0..4 {
                let top = p00[c] + (p10[c] - p00[c]) * tx;
                let bottom = p01[c] + (p11[c] - p01[c]) * tx;
                ddata[o + c] = (top + (bottom - top) * ty).round().clamp(0.0, 255.0) as u8;
            }
        }
    }

    let mut drawn = Plane::default();
    drawn.scene.commands.push(crate::effects::image(dst, out, k));
    if printing {
        drawn.figures.push(plane.figures.iter().flatten().copied().next());
        // The text, invisible, where it shows: each run through the affine map nearest the
        // homography at its first glyph.
        let mut texts = plane.texts.into_iter();
        let mut runs = Vec::new();
        for cmd in &plane.scene.commands {
            let RenderCommand::GlyphRun(c) = cmd else { continue };
            let text = texts.next().flatten();
            let at = c.glyphs.first().map_or(kurbo::Point::ORIGIN, |g| c.transform * kurbo::Point::new(g.x as f64, g.y as f64));
            if forward_w(at.x, at.y) <= NEAR { continue; }
            let mut run = c.clone();
            run.transform = Affine::new(sp::affine_at(&h, at.x, at.y)) * c.transform;
            runs.push((RenderCommand::GlyphRun(run), text));
        }
        if !runs.is_empty() {
            drawn.scene.commands.push(RenderCommand::PushLayer(LayerCommand {
                fill: peniko::Fill::NonZero, blend: peniko::BlendMode::default(), alpha: 0.0, transform: Affine::IDENTITY,
                clip: area.to_path(0.1), filter: None, backdrop_filter: None,
            }));
            for (run, text) in runs {
                drawn.scene.commands.push(run);
                drawn.texts.push(text);
            }
            drawn.scene.commands.push(RenderCommand::PopLayer);
        }
    }
    Some(drawn)
}

#[cfg(test)]
mod tests;

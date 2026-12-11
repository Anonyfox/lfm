//! lfm: thin lines snapped to device pixels, as browsers paint them. A 0.6pt border lands at a
//! fractional pixel position, and antialiasing spreads it over two or three pixels, so equal lines
//! look unequal in a screenshot; Chrome rounds a line's width to whole device pixels (at least one)
//! and its edges to the pixel grid. Only raster painting snaps: a scene that writes vectors (a PDF)
//! keeps the geometry as laid out. To be offered upstream.

use kurbo::{Affine, Rect};
use std::cell::Cell;

std::thread_local! {
    static SNAP: Cell<bool> = const { Cell::new(true) };
}

/// On this thread, snap thin lines to device pixels (the default) or keep their exact geometry.
pub fn set_pixel_snap(on: bool) {
    SNAP.with(|s| s.set(on));
}

/// The transform's offset when it only translates and snapping is on: lines can be snapped then.
fn offset(transform: Affine) -> Option<(f64, f64)> {
    let [a, b, c, d, e, f] = transform.as_coeffs();
    (SNAP.with(|s| s.get()) && a == 1.0 && b == 0.0 && c == 0.0 && d == 1.0).then_some((e, f))
}

/// A band from `start` to `end` along one axis (device units, before `offset`): its width rounded
/// to whole pixels (at least one) around its centre, its edges on the grid.
fn band(start: f64, end: f64, offset: f64) -> (f64, f64) {
    let width = (end - start).round().max(1.0);
    let s = ((start + end) / 2.0 + offset - width / 2.0).round() - offset;
    (s, s + width)
}

fn edge(v: f64, offset: f64) -> f64 {
    (v + offset).round() - offset
}

/// A horizontal or vertical line drawn as a filled rect (device units), snapped.
pub(crate) fn line(transform: Affine, r: Rect, horizontal: bool) -> Rect {
    let Some((ox, oy)) = offset(transform) else { return r };
    if horizontal {
        let (y0, y1) = band(r.y0, r.y1, oy);
        Rect::new(edge(r.x0, ox), y0, edge(r.x1, ox), y1)
    } else {
        let (x0, x1) = band(r.x0, r.x1, ox);
        Rect::new(x0, edge(r.y0, oy), x1, edge(r.y1, oy))
    }
}

/// A square-cornered border of `width` around `outer` (device units): the outer box on the grid and
/// the width whole pixels, or `None` when nothing is snapped.
pub(crate) fn frame(transform: Affine, outer: Rect, width: f64) -> Option<(Rect, f64)> {
    let (ox, oy) = offset(transform)?;
    let r = Rect::new(edge(outer.x0, ox), edge(outer.y0, oy), edge(outer.x1, ox), edge(outer.y1, oy));
    Some((r, width.round().max(1.0)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn thin_lines_land_on_whole_pixels_with_whole_widths() {
        let t = Affine::translate((10.3, 4.0));
        // A 1.6 px line at a fractional position: two whole pixels, on the grid.
        let r = line(t, Rect::new(0.0, 7.1, 100.0, 8.7), true);
        assert_eq!(((r.y0 + 4.0), (r.y1 + 4.0)), (11.0, 13.0));
        assert_eq!(r.x0 + 10.3, 10.0);
        // A hairline keeps one pixel.
        let h = line(t, Rect::new(0.0, 3.0, 50.0, 3.3), true);
        assert_eq!(h.y1 - h.y0, 1.0);
        // A vector scene keeps the geometry.
        set_pixel_snap(false);
        assert_eq!(line(t, Rect::new(0.0, 7.1, 100.0, 8.7), true), Rect::new(0.0, 7.1, 100.0, 8.7));
        set_pixel_snap(true);
        // A rotated or scaled transform is left alone.
        assert_eq!(frame(Affine::scale(2.0), Rect::new(0.0, 0.0, 9.5, 9.5), 0.8), None);
    }
}

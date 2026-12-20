// Copyright 2020 the Resvg Authors
// SPDX-License-Identifier: Apache-2.0 OR MIT

// Based on https://github.com/fschutt/fastblur

#![allow(clippy::needless_range_loop)]

use super::ImageRefMut;
use rgb::RGBA8;
use std::cmp;

const STEPS: usize = 5;

/// Applies a box blur.
///
/// Input image pixels should have a **premultiplied alpha**.
///
/// A negative or zero `sigma_x`/`sigma_y` will disable the blur along that axis.
///
/// # Allocations
///
/// This method will allocate a copy of the `src` image as a back buffer.
pub fn apply(sigma_x: f64, sigma_y: f64, mut src: ImageRefMut) {
    let boxes_horz = create_box_gauss(sigma_x as f32);
    let boxes_vert = create_box_gauss(sigma_y as f32);
    let mut backbuf = src.data.to_vec();
    let mut backbuf = ImageRefMut::new(src.width, src.height, &mut backbuf);

    for (box_size_horz, box_size_vert) in boxes_horz.iter().zip(boxes_vert.iter()) {
        let radius_horz = ((box_size_horz - 1) / 2) as usize;
        let radius_vert = ((box_size_vert - 1) / 2) as usize;
        box_blur_impl(radius_horz, radius_vert, &mut backbuf, &mut src);
    }
}

#[inline(never)]
fn create_box_gauss(sigma: f32) -> [i32; STEPS] {
    if sigma > 0.0 {
        let n_float = STEPS as f32;

        // Ideal averaging filter width
        let w_ideal = (12.0 * sigma * sigma / n_float).sqrt() + 1.0;
        let mut wl = w_ideal.floor() as i32;
        if wl % 2 == 0 {
            wl -= 1;
        }

        let wu = wl + 2;

        let wl_float = wl as f32;
        let m_ideal = (12.0 * sigma * sigma
            - n_float * wl_float * wl_float
            - 4.0 * n_float * wl_float
            - 3.0 * n_float)
            / (-4.0 * wl_float - 4.0);
        let m = m_ideal.round() as usize;

        let mut sizes = [0; STEPS];
        for i in 0..STEPS {
            if i < m {
                sizes[i] = wl;
            } else {
                sizes[i] = wu;
            }
        }

        sizes
    } else {
        [1; STEPS]
    }
}

#[inline]
fn box_blur_impl(
    blur_radius_horz: usize,
    blur_radius_vert: usize,
    backbuf: &mut ImageRefMut,
    frontbuf: &mut ImageRefMut,
) {
    box_blur_vert(blur_radius_vert, frontbuf, backbuf);
    box_blur_horz(blur_radius_horz, backbuf, frontbuf);
}

/// lfm: the vertical pass row by row, one running sum per column, instead of column by column:
/// reading down a column jumps a whole row in memory at every pixel, which defeats the cache on
/// a large blur. Each output is the same exact integer sum over the same window (the rows within
/// `blur_radius`, clipped to the image), rounded the same way, so the pixels are identical.
#[inline]
fn box_blur_vert(blur_radius: usize, backbuf: &ImageRefMut, frontbuf: &mut ImageRefMut) {
    if blur_radius == 0 {
        frontbuf.data.copy_from_slice(backbuf.data);
        return;
    }

    let width = backbuf.width as usize;
    let height = backbuf.height as usize;

    let iarr = 1.0 / (blur_radius + blur_radius + 1) as f32;
    let mut sums = vec![[0i32; 4]; width];
    let add = |sums: &mut [[i32; 4]], row: usize, sign: i32| {
        for (sum, px) in sums.iter_mut().zip(&backbuf.data[row * width..(row + 1) * width]) {
            sum[0] += sign * px.r as i32;
            sum[1] += sign * px.g as i32;
            sum[2] += sign * px.b as i32;
            sum[3] += sign * px.a as i32;
        }
    };
    for row in 0..cmp::min(blur_radius, height) {
        add(&mut sums, row, 1);
    }
    for row in 0..height {
        if row + blur_radius < height {
            add(&mut sums, row + blur_radius, 1);
        }
        if row > blur_radius {
            add(&mut sums, row - blur_radius - 1, -1);
        }
        for (out, sum) in frontbuf.data[row * width..(row + 1) * width].iter_mut().zip(&sums) {
            *out = RGBA8 {
                r: round(sum[0] as f32 * iarr) as u8,
                g: round(sum[1] as f32 * iarr) as u8,
                b: round(sum[2] as f32 * iarr) as u8,
                a: round(sum[3] as f32 * iarr) as u8,
            };
        }
    }
}

/// lfm: the horizontal pass two rows at a time, one running sum per row: a row's sums form a
/// chain, each step waiting on the one before, and two chains side by side keep the processor
/// busy while each waits. The window is the same (the pixels within `blur_radius`, clipped to the
/// row, transparent beyond it), the sums are exact integers rounded the same way, so the pixels
/// are identical to resvg's.
#[inline]
fn box_blur_horz(blur_radius: usize, backbuf: &ImageRefMut, frontbuf: &mut ImageRefMut) {
    if blur_radius == 0 {
        frontbuf.data.copy_from_slice(backbuf.data);
        return;
    }
    let width = backbuf.width as usize;
    let iarr = 1.0 / (blur_radius + blur_radius + 1) as f32;
    let mut ins = backbuf.data.chunks_exact(width * 2);
    let mut outs = frontbuf.data.chunks_exact_mut(width * 2);
    for (rows, out) in (&mut ins).zip(&mut outs) {
        box_blur_rows::<2>(blur_radius, iarr, width, rows, out);
    }
    let (rows, out) = (ins.remainder(), outs.into_remainder());
    if !rows.is_empty() {
        box_blur_rows::<1>(blur_radius, iarr, width, rows, out);
    }
}

/// Blurs `K` consecutive rows of `width` pixels along the row.
#[inline(always)]
fn box_blur_rows<const K: usize>(blur_radius: usize, iarr: f32, width: usize, rows: &[RGBA8], out: &mut [RGBA8]) {
    let row: [&[RGBA8]; K] = std::array::from_fn(|k| &rows[k * width..(k + 1) * width]);
    let mut sums = [[0i32; 4]; K];
    let add = |sum: &mut [i32; 4], px: RGBA8, sign: i32| {
        sum[0] += sign * px.r as i32;
        sum[1] += sign * px.g as i32;
        sum[2] += sign * px.b as i32;
        sum[3] += sign * px.a as i32;
    };
    for x in 0..cmp::min(blur_radius, width) {
        for k in 0..K {
            add(&mut sums[k], row[k][x], 1);
        }
    }
    for x in 0..width {
        if x + blur_radius < width {
            for k in 0..K {
                add(&mut sums[k], row[k][x + blur_radius], 1);
            }
        }
        if x > blur_radius {
            for k in 0..K {
                add(&mut sums[k], row[k][x - blur_radius - 1], -1);
            }
        }
        for k in 0..K {
            let sum = &sums[k];
            out[k * width + x] = RGBA8 {
                r: round(sum[0] as f32 * iarr) as u8,
                g: round(sum[1] as f32 * iarr) as u8,
                b: round(sum[2] as f32 * iarr) as u8,
                a: round(sum[3] as f32 * iarr) as u8,
            };
        }
    }
}

/// Fast rounding for x <= 2^23.
/// This is orders of magnitude faster than built-in rounding intrinsic.
///
/// Source: https://stackoverflow.com/a/42386149/585725
#[inline]
fn round(mut x: f32) -> f32 {
    x += 12582912.0;
    x -= 12582912.0;
    x
}

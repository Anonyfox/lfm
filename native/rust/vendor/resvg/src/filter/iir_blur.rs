// Copyright 2020 the Resvg Authors
// SPDX-License-Identifier: Apache-2.0 OR MIT

// An IIR blur.
//
// Based on http://www.getreuer.info/home/gaussianiir
//
// Licensed under 'Simplified BSD License'.
//
//
// Implements the fast Gaussian convolution algorithm of Alvarez and Mazorra,
// where the Gaussian is approximated by a cascade of first-order infinite
// impulsive response (IIR) filters.  Boundaries are handled with half-sample
// symmetric extension.
//
// Gaussian convolution is approached as approximating the heat equation and
// each timestep is performed with an efficient recursive computation.  Using
// more steps yields a more accurate approximation of the Gaussian.  A
// reasonable default value for `numsteps` is 4.
//
// Reference:
// Alvarez, Mazorra, "Signal and Image Restoration using Shock Filters and
// Anisotropic Diffusion," SIAM J. on Numerical Analysis, vol. 31, no. 2,
// pp. 590-605, 1994.

// TODO: Blurs right and bottom sides twice for some reason.

use super::ImageRefMut;

struct BlurData {
    width: usize,
    height: usize,
    sigma_x: f64,
    sigma_y: f64,
    steps: usize,
}

/// Applies an IIR blur.
///
/// Input image pixels should have a **premultiplied alpha**.
///
/// A negative or zero `sigma_x`/`sigma_y` will disable the blur along that axis.
///
/// # Allocations
///
/// This method will allocate a 2x `src` buffer.
/// lfm: the four channels blurred side by side, four rows at once along rows, and the vertical
/// pass row by row, instead of one channel after another, row after row and column by column: a
/// channel's sums form a chain, each step waiting on the one before, and reading down a column
/// jumps a whole row in memory at every pixel. Every
/// value goes through the same operations in the same order as in resvg, so the pixels are
/// identical.
pub fn apply(sigma_x: f64, sigma_y: f64, src: ImageRefMut) {
    if src.data.is_empty() {
        return;
    }
    let d = BlurData {
        width: src.width as usize,
        height: src.height as usize,
        sigma_x,
        sigma_y,
        steps: 4,
    };

    let mut buf: Vec<[f64; 4]> = src
        .data
        .iter()
        .map(|p| [p.r as f64 / 255.0, p.g as f64 / 255.0, p.b as f64 / 255.0, p.a as f64 / 255.0])
        .collect();

    let post_scale = gaussianiir2d(&d, &mut buf);

    for (p, v) in src.data.iter_mut().zip(&buf) {
        let c = |c: f64| (c * post_scale * 255.0) as u8;
        *p = rgb::RGBA8 { r: c(v[0]), g: c(v[1]), b: c(v[2]), a: c(v[3]) };
    }
}

/// `to += dnu * from`, per channel.
#[inline(always)]
fn feed(to: &mut [f64; 4], from: &[f64; 4], dnu: f64) {
    for c in 0..4 {
        to[c] += dnu * from[c];
    }
}

/// Runs the cascade along `K` consecutive rows of `w` values at once: each row is a chain of
/// sums, and side by side they keep the processor busy while each waits on its last step.
#[inline(always)]
fn along_rows<const K: usize>(rows: &mut [[f64; 4]], w: usize, steps: usize, dnu: f64) {
    for _ in 0..steps {
        for x in 1..w {
            for k in 0..K {
                let (done, rest) = rows.split_at_mut(k * w + x);
                feed(&mut rest[0], &done[k * w + x - 1], dnu);
            }
        }
        for x in (1..w).rev() {
            for k in 0..K {
                let (head, tail) = rows.split_at_mut(k * w + x);
                feed(&mut head[k * w + x - 1], &tail[0], dnu);
            }
        }
    }
}

/// Runs the cascade along rows, then along columns, and returns the scale every value is
/// multiplied by after.
fn gaussianiir2d(d: &BlurData, buf: &mut [[f64; 4]]) -> f64 {
    let (lambda_x, dnu_x) = if d.sigma_x > 0.0 {
        let (lambda, dnu) = gen_coefficients(d.sigma_x, d.steps);

        let mut rows = buf.chunks_exact_mut(4 * d.width);
        for four in &mut rows {
            along_rows::<4>(four, d.width, d.steps, dnu);
        }
        for one in rows.into_remainder().chunks_exact_mut(d.width) {
            along_rows::<1>(one, d.width, d.steps, dnu);
        }

        (lambda, dnu)
    } else {
        (1.0, 1.0)
    };

    let (lambda_y, dnu_y) = if d.sigma_y > 0.0 {
        let (lambda, dnu) = gen_coefficients(d.sigma_y, d.steps);
        let w = d.width;
        for _ in 0..d.steps {
            for y in 1..d.height {
                let (done, rest) = buf.split_at_mut(y * w);
                for (to, from) in rest[..w].iter_mut().zip(&done[(y - 1) * w..]) {
                    feed(to, from, dnu);
                }
            }
            for y in (1..d.height).rev() {
                let (head, tail) = buf.split_at_mut(y * w);
                for (to, from) in head[(y - 1) * w..].iter_mut().zip(&tail[..w]) {
                    feed(to, from, dnu);
                }
            }
        }

        (lambda, dnu)
    } else {
        (1.0, 1.0)
    };

    ((dnu_x * dnu_y).sqrt() / (lambda_x * lambda_y).sqrt()).powi(2 * d.steps as i32)
}

fn gen_coefficients(sigma: f64, steps: usize) -> (f64, f64) {
    let lambda = (sigma * sigma) / (2.0 * steps as f64);
    let dnu = (1.0 + 2.0 * lambda - (1.0 + 4.0 * lambda).sqrt()) / (2.0 * lambda);
    (lambda, dnu)
}

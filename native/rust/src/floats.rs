//! One math library on every platform (spec/design.md, "Same verdicts on every platform").
//!
//! The system's `cbrt`, `pow`, `sin` and the like are approximations, and each platform's differ in
//! the last bits: macOS's and glibc's `cbrt` disagree on most colours' OKLab, `hypot` on a tenth of
//! its inputs, the others on fewer, so a contrast ratio near 4.5:1 or a chart's coordinate could
//! come out otherwise on a Mac and on Linux. lfm's binary therefore defines these functions itself,
//! from the `libm` crate (musl's, CORE-MATH's correctly rounded `cbrt`): every caller in the binary,
//! OCaml's runtime, Stylo, Blitz and QuickJS alike, binds to these definitions before the system
//! library, and they compute with exactly rounded operations only (Rust never fuses on its own), so
//! every platform gets the same bits. The exact functions (`sqrt`, `floor`, `fmod`, `ldexp`…) are
//! the same everywhere and stay the system's. The names toolchains emit for merged calls are here
//! too: `__sincos_stret` and `__exp10` (Apple), `sincos` and `exp10` (glibc).

macro_rules! portable {
    ($($t:ty: $($name:ident($($a:ident),*)),*;)*) => {$($(
        #[unsafe(no_mangle)]
        pub extern "C" fn $name($($a: $t),*) -> $t { libm::$name($($a),*) }
    )*)*};
}

portable! {
    f64: acos(x), acosh(x), asin(x), asinh(x), atan(x), atan2(y, x), atanh(x), cbrt(x), cos(x),
        cosh(x), erf(x), erfc(x), exp(x), exp10(x), exp2(x), expm1(x), hypot(x, y), log(x),
        log10(x), log1p(x), log2(x), pow(x, y), sin(x), sinh(x), tan(x), tanh(x);
    f32: acosf(x), acoshf(x), asinf(x), asinhf(x), atanf(x), atan2f(y, x), atanhf(x), cbrtf(x),
        cosf(x), coshf(x), erff(x), erfcf(x), expf(x), exp10f(x), exp2f(x), expm1f(x),
        hypotf(x, y), logf(x), log10f(x), log1pf(x), log2f(x), powf(x, y), sinf(x), sinhf(x),
        tanf(x), tanhf(x);
}

/// Apple's name for `exp10`.
#[unsafe(no_mangle)]
pub extern "C" fn __exp10(x: f64) -> f64 { libm::exp10(x) }

/// Apple's name for `exp10f`.
#[unsafe(no_mangle)]
pub extern "C" fn __exp10f(x: f32) -> f32 { libm::exp10f(x) }

#[repr(C)]
pub struct SinCos { sin: f64, cos: f64 }

#[repr(C)]
pub struct SinCosF { sin: f32, cos: f32 }

/// Apple's `sin` and `cos` of one argument, as LLVM merges the two calls.
#[unsafe(no_mangle)]
pub extern "C" fn __sincos_stret(x: f64) -> SinCos { let (sin, cos) = libm::sincos(x); SinCos { sin, cos } }

#[unsafe(no_mangle)]
pub extern "C" fn __sincosf_stret(x: f32) -> SinCosF { let (sin, cos) = libm::sincosf(x); SinCosF { sin, cos } }

/// glibc's `sin` and `cos` of one argument.
///
/// # Safety
/// `s` and `c` point to writable doubles, as for the C function.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sincos(x: f64, s: *mut f64, c: *mut f64) {
    let (sin, cos) = libm::sincos(x);
    // SAFETY: the caller passes two writable doubles, as the C function requires.
    unsafe { s.write(sin); c.write(cos); }
}

/// # Safety
/// `s` and `c` point to writable floats, as for the C function.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sincosf(x: f32, s: *mut f32, c: *mut f32) {
    let (sin, cos) = libm::sincosf(x);
    // SAFETY: the caller passes two writable floats, as the C function requires.
    unsafe { s.write(sin); c.write(cos); }
}

#[cfg(test)]
mod tests {
    /// The bits every platform computes, pinned: a system library answering instead of these
    /// changes the digest (macOS's `cbrt` alone changes most of these values).
    #[test]
    fn the_same_bits_on_every_platform() {
        let mut h: u64 = 0xcbf2_9ce4_8422_2325;
        let mut mix = |v: f64| for b in v.to_bits().to_le_bytes() { h = (h ^ b as u64).wrapping_mul(0x100_0000_01b3); };
        let mut s: u64 = 0x9e37_79b9_7f4a_7c15;
        let mut next = || { s ^= s << 13; s ^= s >> 7; s ^= s << 17; (s >> 11) as f64 / (1u64 << 53) as f64 };
        for _ in 0..20_000 {
            let (u, v) = (next(), next());
            // Called through the exported names, as every caller in the binary reaches them.
            for r in [super::cbrt(u), super::pow(u, 2.4), super::pow(0.5 + u, 60.0 * v - 30.0), super::exp(40.0 * u - 20.0),
                      super::log(1e6 * u + 1e-6), super::log10(1e6 * u + 1e-6), super::atan2(u - 0.5, v - 0.5),
                      super::hypot(u, v), super::sin(14.0 * u - 7.0), super::cos(14.0 * u - 7.0), super::tanh(4.0 * u - 2.0),
                      super::powf(u as f32, 2.4) as f64, super::cbrtf(u as f32) as f64, super::sinf(7.0 * v as f32) as f64] {
                mix(r);
            }
        }
        assert_eq!(h, 0x35ea_bc5a_0314_563d, "digest");
    }
}

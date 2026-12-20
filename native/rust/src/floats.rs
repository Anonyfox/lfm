//! One math library on every platform (spec/design.md, "Same verdicts on every platform").
//!
//! The system's `cbrt`, `pow`, `sin` and the like are approximations, and each platform's differ in
//! the last bits: macOS's and glibc's `cbrt` disagree on most colours' OKLab, `hypot` on a tenth of
//! its inputs, the others on fewer, so a contrast ratio near 4.5:1 or a chart's coordinate could
//! come out otherwise on a Mac and on Linux. lfm's binary therefore defines these functions itself,
//! from the `libm` crate (musl's, CORE-MATH's correctly rounded `cbrt`) and `powf` after Arm's
//! (below): every caller in the binary, OCaml's runtime, Stylo, Blitz and QuickJS alike, binds to
//! these definitions before the system library, and they compute with exactly rounded operations
//! only (Rust never fuses on its own), so every platform gets the same bits. The exact functions
//! (`sqrt`, `floor`, `fmod`, `ldexp`…) are the same everywhere and stay the system's. The names
//! toolchains emit for merged calls are here too: `__sincos_stret` and `__exp10` (Apple), `sincos`
//! and `exp10` (glibc).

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
        hypotf(x, y), logf(x), log10f(x), log1pf(x), log2f(x), sinf(x), sinhf(x),
        tanf(x), tanhf(x);
}

/// `powf`, after Arm's optimized-routines (musl's `powf` since 1.1.20; MIT, Copyright (c) 2017-2018
/// Arm Limited): log2 from a 16-entry table and a degree-5 polynomial, exp2 from a 32-entry table, in
/// double precision. The libm crate's `powf` is the older FreeBSD one, about six times slower and less
/// exact (one result in 16 off by an ulp, against one in 1 600 here, never more than one); box
/// shadows call it per pixel. Exactly rounded double operations only, as everything in this file.
#[unsafe(no_mangle)]
pub extern "C" fn powf(x: f32, y: f32) -> f32 { arm_powf::powf(x, y) }

mod arm_powf {
    const LOG2_TAB: [(u64, u64); 16] = [
        (0x3ff661ec79f8f3be, 0xbfdefec65b963019),
        (0x3ff571ed4aaf883d, 0xbfdb0b6832d4fca4),
        (0x3ff49539f0f010b0, 0xbfd7418b0a1fb77b),
        (0x3ff3c995b0b80385, 0xbfd39de91a6dcf7b),
        (0x3ff30d190c8864a5, 0xbfd01d9bf3f2b631),
        (0x3ff25e227b0b8ea0, 0xbfc97c1d1b3b7af0),
        (0x3ff1bb4a4a1a343f, 0xbfc2f9e393af3c9f),
        (0x3ff12358f08ae5ba, 0xbfb960cbbf788d5c),
        (0x3ff0953f419900a7, 0xbfaa6f9db6475fce),
        (0x3ff0000000000000, 0x0000000000000000),
        (0x3fee608cfd9a47ac, 0x3fb338ca9f24f53d),
        (0x3feca4b31f026aa0, 0x3fc476a9543891ba),
        (0x3feb2036576afce6, 0x3fce840b4ac4e4d2),
        (0x3fe9c2d163a1aa2d, 0x3fd40645f0c6651c),
        (0x3fe886e6037841ed, 0x3fd88e9c2c1b9ff8),
        (0x3fe767dcf5534862, 0x3fdce0a44eb17bcc),
];
    const LOG2_POLY: [u64; 5] = [0x3fd27616c9496e0b, 0xbfd71969a075c67a, 0x3fdec70a6ca7badd, 0xbfe7154748bef6c8, 0x3ff71547652ab82b];
    const EXP2_TAB: [u64; 32] = [
        0x3ff0000000000000, 0x3fefd9b0d3158574, 0x3fefb5586cf9890f, 0x3fef9301d0125b51,
        0x3fef72b83c7d517b, 0x3fef54873168b9aa, 0x3fef387a6e756238, 0x3fef1e9df51fdee1,
        0x3fef06fe0a31b715, 0x3feef1a7373aa9cb, 0x3feedea64c123422, 0x3feece086061892d,
        0x3feebfdad5362a27, 0x3feeb42b569d4f82, 0x3feeab07dd485429, 0x3feea47eb03a5585,
        0x3feea09e667f3bcd, 0x3fee9f75e8ec5f74, 0x3feea11473eb0187, 0x3feea589994cce13,
        0x3feeace5422aa0db, 0x3feeb737b0cdc5e5, 0x3feec49182a3f090, 0x3feed503b23e255d,
        0x3feee89f995ad3ad, 0x3feeff76f2fb5e47, 0x3fef199bdd85529c, 0x3fef3720dcef9069,
        0x3fef5818dcfba487, 0x3fef7c97337b9b5f, 0x3fefa4afa2a490da, 0x3fefd0765b6e4540,
];
    const EXP2_POLY: [u64; 3] = [0x3fac6af84b912394, 0x3fcebfce50fac4f3, 0x3fe62e42ff0c52d6];
    const OVERFLOW_BOUND: u64 = 0x405fffffffd1d571;
    /// 0x1.8p52 / 32: adding it rounds to a multiple of 1/32.
    const SHIFT: f64 = 211_106_232_532_992.0;

    fn f(b: u64) -> f64 { f64::from_bits(b) }

    /// log2 of the float with bits `ix` (normal, positive; a subnormal arrives normalized with a
    /// negative biased exponent).
    #[inline(always)]
    fn log2(ix: u32) -> f64 {
        // x = 2^k z, z in [0x3f330000, 2 * 0x3f330000), near the centre c of its subinterval.
        let tmp = ix.wrapping_sub(0x3f33_0000);
        let i = ((tmp >> 19) % 16) as usize;
        let top = tmp & 0xff80_0000;
        let k = (top as i32) >> 23;
        let (invc, logc) = (f(LOG2_TAB[i].0), f(LOG2_TAB[i].1));
        let z = f32::from_bits(ix.wrapping_sub(top)) as f64;
        // log2(x) = log1p(z/c - 1) / ln2 + log2(c) + k
        let r = z * invc - 1.0;
        let a = |j: usize| f(LOG2_POLY[j]);
        let r2 = r * r;
        let y = a(0) * r + a(1);
        let p = a(2) * r + a(3);
        let q = p * r2 + (a(4) * r + (logc + k as f64));
        y * (r2 * r2) + q
    }

    /// 2^xd as a float, |xd| < 150; `sign_bias` (bit 16) makes it negative.
    #[inline(always)]
    fn exp2(xd: f64, sign_bias: u64) -> f32 {
        // xd = k/32 + r, r in [-1/64, 1/64]
        let kd = xd + SHIFT;
        let ki = kd.to_bits();
        let r = xd - (kd - SHIFT);
        let s = f64::from_bits(EXP2_TAB[(ki % 32) as usize].wrapping_add(ki.wrapping_add(sign_bias) << 47));
        let c = |j: usize| f(EXP2_POLY[j]);
        let y = (c(0) * r + c(1)) * (r * r) + (c(2) * r + 1.0);
        (y * s) as f32
    }

    /// 0 when the float with bits `iy` (non-zero, finite) is no integer, 1 when odd, 2 when even.
    fn checkint(iy: u32) -> u32 {
        let e = iy >> 23 & 0xff;
        if e < 0x7f { return 0; }
        if e > 0x7f + 23 { return 2; }
        if iy & ((1 << (0x7f + 23 - e)) - 1) != 0 { return 0; }
        if iy & (1 << (0x7f + 23 - e)) != 0 { 1 } else { 2 }
    }

    /// Zero, infinity or NaN.
    fn zeroinfnan(i: u32) -> bool { i.wrapping_mul(2).wrapping_sub(1) >= 2 * 0x7f80_0000 - 1 }

    pub fn powf(x: f32, y: f32) -> f32 {
        let mut sign_bias = 0u64;
        let mut ix = x.to_bits();
        let iy = y.to_bits();
        if ix.wrapping_sub(0x0080_0000) >= 0x7f80_0000 - 0x0080_0000 || zeroinfnan(iy) {
            // x below 2^-126, infinite or NaN, or y zero, infinite or NaN.
            if zeroinfnan(iy) {
                if iy.wrapping_mul(2) == 0 || ix == 0x3f80_0000 { return 1.0; }
                if ix.wrapping_mul(2) > 2 * 0x7f80_0000 || iy.wrapping_mul(2) > 2 * 0x7f80_0000 { return x + y; }
                if ix.wrapping_mul(2) == 2 * 0x3f80_0000 { return 1.0; }
                // |x| < 1 and y = inf, or |x| > 1 and y = -inf.
                if (ix.wrapping_mul(2) < 2 * 0x3f80_0000) == (iy & 0x8000_0000 == 0) { return 0.0; }
                return y * y;
            }
            if zeroinfnan(ix) {
                let x2 = if ix & 0x8000_0000 != 0 && checkint(iy) == 1 { -(x * x) } else { x * x };
                return if iy & 0x8000_0000 != 0 { 1.0 / x2 } else { x2 };
            }
            // x and y non-zero and finite.
            if ix & 0x8000_0000 != 0 {
                match checkint(iy) {
                    // A negative number to a fraction: one NaN on every platform (dividing zero by
                    // zero gives x86's negative one and Arm's positive one).
                    0 => return f32::NAN,
                    1 => sign_bias = 1 << 16,
                    _ => {}
                }
                ix &= 0x7fff_ffff;
            }
            if ix < 0x0080_0000 {
                // Subnormal: normalized, its exponent negative.
                ix = ((x * f32::from_bits(0x4b00_0000)).to_bits() & 0x7fff_ffff).wrapping_sub(23 << 23);
            }
        }
        let ylogx = y as f64 * log2(ix);
        if (ylogx.to_bits() >> 47 & 0xffff) >= 126f64.to_bits() >> 47 {
            // |y log2 x| >= 126: overflow or underflow, with the sign.
            let neg = sign_bias != 0;
            if ylogx > f(OVERFLOW_BOUND) { let h = f32::from_bits(0x7000_0000); return if neg { -h * h } else { h * h }; }
            if ylogx <= -150.0 { let t = f32::from_bits(0x1000_0000); return if neg { -t * t } else { t * t }; }
        }
        exp2(ylogx, sign_bias)
    }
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
        assert_eq!(h, 0x0abd_28dd_d92c_483c, "digest");
    }

    /// `powf` within an ulp of the correctly rounded power (double `pow`, rounded once), across
    /// magnitudes and signs; and where IEEE 754 fixes the answer (zeros, infinities, NaN, integer
    /// powers of negatives, overflow and underflow), the libm crate's answer.
    #[test]
    fn powf_is_within_an_ulp_and_exact_where_ieee_fixes_it() {
        let ulps = |a: f32, b: f32| if a.is_nan() && b.is_nan() || a == b { 0 } else { (a.to_bits() as i64 - b.to_bits() as i64).abs() };
        let mut s: u64 = 0x9e37_79b9_7f4a_7c15;
        let (mut off, mut n) = (0, 0);
        for _ in 0..400_000 {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17;
            let x = f32::from_bits(s as u32 & 0x7fff_ffff);
            let y = f32::from_bits(((s >> 32) as u32 & 0x87ff_ffff) | 0x3800_0000);
            let want = libm::pow(x as f64, y as f64) as f32;
            if !x.is_finite() || !want.is_finite() || want == 0.0 { continue; }
            let d = ulps(super::powf(x, y), want);
            assert!(d <= 1, "powf({x:e}, {y:e}) is {d} ulps off");
            off += (d > 0) as usize;
            n += 1;
        }
        assert!(off * 500 < n, "{off} of {n} results off by an ulp");
        let special = [0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 2.0, -2.0, 3.0, -3.0, 1.5, -1.5, f32::INFINITY, f32::NEG_INFINITY, f32::NAN,
                       f32::MIN_POSITIVE, -f32::MIN_POSITIVE, 1e-45, -1e-45, 1e-40, f32::MAX, -f32::MAX, 127.0, 128.0, 149.0, 150.0,
                       -149.0, -150.0, 16_777_216.0, -16_777_217.0, 8_388_609.0];
        for &x in &special {
            for &y in &special {
                let (got, crate_) = (super::powf(x, y), libm::powf(x, y));
                let fixed = [x, y].iter().any(|v| *v == 0.0 || !v.is_finite()) || x.abs() == 1.0 || !crate_.is_finite() || crate_ == 0.0;
                let want = if fixed { crate_ } else { libm::pow(x as f64, y as f64) as f32 };
                assert!(ulps(got, want) <= (!fixed) as i64, "powf({x:e}, {y:e}) is {got:e}, not {want:e}");
            }
        }
    }
}

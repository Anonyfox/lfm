/* The pixel statistics of lib/check/pixels.ml (design.machine): what a painted page spends in colour
   and how its surfaces are made, over every second pixel of a page painted at a quarter of its size.
   Pure arithmetic over RGB rows, a page's worth of pixels per call: written in C, with the same
   operations in the same order as pixels.ml's reference versions (its tests compare them on random
   pages), compiled without contracting multiplies and adds into one rounding (-ffp-contract=off),
   so every number is the one OCaml computes.

   rgb: width * height * 3 bytes. mask: width * height bytes (1 skips the pixel), or empty for none.
   The runtime is released while a large page is counted: strings over 2 KB live in the major heap,
   which never moves them. */
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct px {
  const unsigned char *rgb;
  const unsigned char *mask; /* NULL: nothing skipped */
  long w, h;
};

static inline int skipped(const struct px *t, long x, long y) {
  return t->mask != NULL && t->mask[y * t->w + x] == 1;
}

static inline int get(const struct px *t, long x, long y, int k) {
  return t->rgb[(y * t->w + x) * 3 + k];
}

/* OCaml's Float.max and Float.min on the numbers these see (no NaN). */
static inline double fmax_(double a, double b) { return a > b ? a : b; }
static inline double fmin_(double a, double b) { return a < b ? a : b; }

/* pixels.ml's luma and light: the weighted sum in integers, out of 2,550,000. */
static inline long luma(int r, int g, int b) { return 2126L * r + 7152L * g + 722L * b; }
static inline double light(int r, int g, int b) { return (double)luma(r, g, b) / 2550000.; }

static inline void hsv(int ri, int gi, int bi, double *h, double *s, double *v) {
  double r = (double)ri / 255., g = (double)gi / 255., b = (double)bi / 255.;
  double mx = fmax_(r, fmax_(g, b)), mn = fmin_(r, fmin_(g, b));
  double d = mx - mn;
  if (d == 0.) *h = 0.;
  else if (mx == r) *h = 60. * fmod(((g - b) / d) + 6., 6.);
  else if (mx == g) *h = 60. * (((b - r) / d) + 2.);
  else *h = 60. * (((r - g) / d) + 4.);
  *s = mx == 0. ? 0. : d / mx;
  *v = mx;
}

/* out: saturated, hue_entropy, violet_blue, mean_saturation, ground, dark, palette. */
static void colour(const struct px *t, double out[7]) {
  long rows = (t->h - 1) / 2 + 1, cols = (t->w - 1) / 2 + 1;
  long n = 0;
  if (t->h <= 0 || t->w <= 0) n = 0;
  else if (t->mask == NULL) n = rows * cols;
  else
    for (long y2 = 0; y2 < rows; y2++)
      for (long x2 = 0; x2 < cols; x2++)
        if (!skipped(t, 2 * x2, 2 * y2)) n++;
  if (n == 0) {
    double none[7] = {0., 0., 0., 0., 1., 0., 0.};
    memcpy(out, none, sizeof none);
    return;
  }
  long bins[12] = {0}, sat = 0, vb = 0, dark = 0;
  long lights[256] = {0};
  long counts[4096] = {0};
  double ssum = 0., s = 0.;
  long last = -1;
  int bin = -1, vbc = 0, dk = 0, li = 0, cell = 0;
  /* A run of one colour is classified once and counted once, when it ends: the counts are integers,
     and the saturation sum still adds each pixel's in order (adding a zero changes nothing). */
  long run = 0;
#define COUNT_RUN()                \
  do {                             \
    if (bin >= 0) {                \
      sat += run;                  \
      bins[bin] += run;            \
      if (vbc) vb += run;          \
    }                              \
    if (dk) dark += run;           \
    lights[li] += run;             \
    counts[cell] += run;           \
    run = 0;                       \
  } while (0)
  for (long y2 = 0; y2 < rows; y2++) {
    long y = 2 * y2;
    const unsigned char *row = t->rgb + y * t->w * 3;
    for (long x2 = 0; x2 < cols; x2++) {
      long x = 2 * x2;
      if (skipped(t, x, y)) continue;
      const unsigned char *p = row + x * 3;
      int r = p[0], g = p[1], b = p[2];
      long rgb = ((long)r << 16) | ((long)g << 8) | b;
      if (rgb != last) {
        if (run > 0) COUNT_RUN();
        last = rgb;
        double hh, ss, vv;
        hsv(r, g, b, &hh, &ss, &vv);
        s = ss;
        if (ss > 0.25 && vv > 0.2) {
          int k = (int)(hh / 30.);
          bin = k < 11 ? k : 11;
        } else bin = -1;
        vbc = bin >= 0 && hh >= 200. && hh <= 290.;
        long lum = luma(r, g, b);
        dk = lum < 510000;
        li = lum / 10000 < 255 ? (int)(lum / 10000) : 255;
        cell = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
      }
      run++;
      if (s != 0.) ssum = ssum + s;
    }
  }
  if (run > 0) COUNT_RUN();
#undef COUNT_RUN
  double fn = (double)n;
  double entropy = 0.;
  if (sat != 0)
    for (int k = 0; k < 12; k++)
      if (bins[k] != 0) {
        double p = (double)bins[k] / (double)sat;
        entropy = entropy - (p * log2(p));
      }
  long half = n / 2, acc = 0;
  int k = 0;
  while (k < 255 && acc + lights[k] <= half) {
    acc += lights[k];
    k++;
  }
  long palette = 0;
  for (int i = 0; i < 4096; i++)
    if ((double)counts[i] >= 0.005 * fn) palette++;
  out[0] = (double)sat / fn;
  out[1] = entropy;
  out[2] = sat == 0 ? 0. : (double)vb / (double)sat;
  out[3] = ssum / fn;
  out[4] = (double)k / 255.;
  out[5] = (double)dark / fn;
  out[6] = (double)palette;
}

static double mean(const struct px *t, long x0, long y0, long w, long h, int k) {
  long s = 0;
  for (long y = y0; y <= y0 + h - 1; y++)
    for (long x = x0; x <= x0 + w - 1; x++) s += get(t, x, y, k);
  return (double)s / (double)(w * h);
}

/* [n] pixels from [p] on are one colour: each byte equals the one a pixel later. */
static inline int one_colour(const unsigned char *p, long n) {
  return n < 2 || memcmp(p, p + 3, (size_t)(n - 1) * 3) == 0;
}

/* out: flat, ramps, blobs, empty_rows. */
static void surface(const struct px *t, long b, double ground, double out[4]) {
  long bw = t->w / b, bh = t->h / b;
  if (bw == 0 || bh == 0) {
    out[0] = out[1] = out[2] = out[3] = 0.;
    return;
  }
  long flat = 0, ramps = 0, blobs = 0, counted = 0;
  long q = b / 4 > 1 ? b / 4 : 1;
  double c[12];
  /* Where each sampled pixel sits between a block's corners, the same for every block: x / (b - 1)
     and its complement, computed once as the loop below would compute them. */
  long half = (b - 1) / 2 + 1;
  double *at = malloc(sizeof(double) * 2 * (size_t)half);
  if (at == NULL) {
    out[0] = out[1] = out[2] = out[3] = 0.;
    return;
  }
  for (long i = 0; i < half; i++) {
    at[2 * i] = (double)(2 * i) / (double)(b - 1);
    at[2 * i + 1] = 1. - at[2 * i];
  }
  for (long j = 0; j < bh; j++)
    for (long i = 0; i < bw; i++) {
      long x0 = i * b, y0 = j * b;
      int touched = 0;
      if (t->mask != NULL)
        for (long y = y0; y <= y0 + b - 1 && !touched; y++)
          for (long x = x0; x <= x0 + b - 1; x++)
            if (skipped(t, x, y)) touched = 1;
      if (touched) continue;
      counted++;
      /* A block of one colour, most of a page: its corners agree and nothing strays, so it is flat
         without the arithmetic below. */
      const unsigned char *top = t->rgb + (y0 * t->w + x0) * 3;
      if (one_colour(top, b)) {
        long y = 1;
        while (y < b && memcmp(top, top + y * t->w * 3, (size_t)b * 3) == 0) y++;
        if (y == b) {
          flat++;
          continue;
        }
      }
      /* Each corner's channel sums in one pass over its pixels: integer sums, in any order. */
      for (int n = 0; n < 4; n++) {
        long cx = x0 + (n & 1) * (b - q), cy = y0 + (n >> 1) * (b - q);
        long s[3] = {0, 0, 0};
        for (long y = cy; y <= cy + q - 1; y++) {
          const unsigned char *p = t->rgb + (y * t->w + cx) * 3;
          for (long x = 0; x < q; x++, p += 3) {
            s[0] += p[0];
            s[1] += p[1];
            s[2] += p[2];
          }
        }
        for (int k = 0; k < 3; k++) c[3 * n + k] = (double)s[k] / (double)(q * q);
      }
      /* The stray sum only grows (its terms are never negative, and rounding keeps a sum of them
         from falling), so once it reaches the limit below the block is neither flat nor a ramp:
         the rest is not added. */
      double stray = 0., samples = (double)(b / 2 * (b / 2) * 3);
      for (long y2 = 0; y2 < half && stray / samples < 2.5; y2++) {
        long y = 2 * y2;
        double fy = at[2 * y2], gy = at[2 * y2 + 1];
        const unsigned char *row = t->rgb + ((y0 + y) * t->w + x0) * 3;
        for (long x2 = 0; x2 < half; x2++) {
          double fx = at[2 * x2], gx = at[2 * x2 + 1];
          const unsigned char *p = row + 2 * x2 * 3;
          for (int k = 0; k < 3; k++) {
            double blend = (c[k] * gx * gy) + (c[3 + k] * fx * gy) + (c[6 + k] * gx * fy) +
                           (c[9 + k] * fx * fy);
            stray = stray + fabs((double)p[k] - blend);
          }
        }
      }
      stray = stray / samples;
      double d03 = fabs(c[0] - c[9]) + fabs(c[1] - c[10]) + fabs(c[2] - c[11]);
      double d12 = fabs(c[3] - c[6]) + fabs(c[4] - c[7]) + fabs(c[5] - c[8]);
      double spread = fmax_(d03, d12);
      if (stray < 2.5) {
        if (spread < 3.) flat++;
        else if (spread >= 6.) {
          ramps++;
          double r = mean(t, x0, y0, b, b, 0), g = mean(t, x0, y0, b, b, 1),
                 bl = mean(t, x0, y0, b, b, 2);
          double hh, ss, vv;
          hsv((int)r, (int)g, (int)bl, &hh, &ss, &vv);
          if (ss > 0.3 && vv > 0.25 && fabs(light((int)r, (int)g, (int)bl) - ground) > 0.08) blobs++;
        }
      }
    }
  free(at);
  long empty = 0;
  for (long y = 0; y < t->h; y++) {
    if (t->mask == NULL && one_colour(t->rgb + y * t->w * 3, t->w)) {
      empty++;
      continue;
    }
    int r0 = get(t, 0, y, 0), g0 = get(t, 0, y, 1), b0 = get(t, 0, y, 2);
    int same = 1;
    long x = 1;
    while (same && x < t->w) {
      if (skipped(t, x, y) ||
          abs(get(t, x, y, 0) - r0) + abs(get(t, x, y, 1) - g0) + abs(get(t, x, y, 2) - b0) > 12)
        same = 0;
      x++;
    }
    if (same) empty++;
  }
  double blocks = (double)(counted > 1 ? counted : 1);
  out[0] = (double)flat / blocks;
  out[1] = (double)ramps / blocks;
  out[2] = (double)blobs / blocks;
  out[3] = (double)empty / (double)t->h;
}

/* Released only where nothing it reads can move: a string over 2 KB is in the major heap. */
static int releasable(value rgb, value mask) {
  return caml_string_length(rgb) > 4096 && (caml_string_length(mask) == 0 || caml_string_length(mask) > 4096);
}

value lfm_pixels_colour(value rgb, value mask, value w, value h) {
  CAMLparam4(rgb, mask, w, h);
  CAMLlocal1(r);
  struct px t = {(const unsigned char *)String_val(rgb),
                 caml_string_length(mask) == 0 ? NULL : (const unsigned char *)Bytes_val(mask),
                 Long_val(w), Long_val(h)};
  double out[7];
  int rel = releasable(rgb, mask);
  if (rel) caml_release_runtime_system();
  colour(&t, out);
  if (rel) caml_acquire_runtime_system();
  r = caml_alloc_float_array(7);
  for (int i = 0; i < 7; i++) Store_double_flat_field(r, i, out[i]);
  CAMLreturn(r);
}

value lfm_pixels_surface(value rgb, value mask, value dims, value ground) {
  CAMLparam4(rgb, mask, dims, ground);
  CAMLlocal1(r);
  /* dims: (width, height, block) */
  struct px t = {(const unsigned char *)String_val(rgb),
                 caml_string_length(mask) == 0 ? NULL : (const unsigned char *)Bytes_val(mask),
                 Long_val(Field(dims, 0)), Long_val(Field(dims, 1))};
  long b = Long_val(Field(dims, 2));
  double g = Double_val(ground), out[4];
  int rel = releasable(rgb, mask);
  if (rel) caml_release_runtime_system();
  surface(&t, b, g, out);
  if (rel) caml_acquire_runtime_system();
  r = caml_alloc_float_array(4);
  for (int i = 0; i < 4; i++) Store_double_flat_field(r, i, out[i]);
  CAMLreturn(r);
}

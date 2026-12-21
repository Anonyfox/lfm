/* The word-vector arithmetic of lib/lang/vectors.ml (Cohesion): a quantized vector of a word added
   into running sums, and a sum's squared length. Each step is one exactly rounded fused
   multiply-add, as Float.fma computes it, in the same order; here the whole vector is one call, where
   OCaml made a call per element. Compiled without contracting any other multiply and add
   (-ffp-contract=off), so every number is the one vectors.ml's reference versions compute (its tests
   compare them). */
#include <caml/alloc.h>
#include <caml/mlvalues.h>
#include <math.h>

#define DIM 64

/* a.(j) <- fma ka x a.(j); b.(j) <- fma kb x b.(j), x the code at base + j less 128. */
value lfm_vectors_add2(value codes, intnat base, double ka, double kb, value a, value b) {
  const unsigned char *c = (const unsigned char *)String_val(codes) + base;
  double *pa = (double *)a, *pb = (double *)b;
  for (int j = 0; j < DIM; j++) {
    double x = (double)((int)c[j] - 128);
    pa[j] = fma(ka, x, pa[j]);
    pb[j] = fma(kb, x, pb[j]);
  }
  return Val_unit;
}

value lfm_vectors_add2_byte(value *argv, int argn) {
  (void)argn;
  return lfm_vectors_add2(argv[0], Long_val(argv[1]), Double_val(argv[2]), Double_val(argv[3]),
                          argv[4], argv[5]);
}

/* The sum of x * x over a, from 0, element by element. */
double lfm_vectors_sumsq(value a) {
  const double *p = (const double *)a;
  mlsize_t n = Wosize_val(a) / Double_wosize;
  double s = 0.;
  for (mlsize_t j = 0; j < n; j++) s = fma(p[j], p[j], s);
  return s;
}

value lfm_vectors_sumsq_byte(value a) { return caml_copy_double(lfm_vectors_sumsq(a)); }

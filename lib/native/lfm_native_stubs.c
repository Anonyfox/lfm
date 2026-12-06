/* The only C between OCaml and lfm's native archives. A request is copied out of the OCaml heap with
   its length (the GC may move the OCaml string once the runtime lock is released), the engine works
   while other domains keep running, and the answer, also passed with its length, is copied into an
   OCaml string and returned to the allocator of the side that made it. No NUL terminators, no
   strlen: any byte may cross. */
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned char byte;

extern const char *lfm_rs_version(void);
extern char *lfm_go_version(void);
extern void lfm_go_free(byte *);
extern void lfm_rs_free(byte *, size_t);
extern byte *lfm_css_bundle(const byte *, size_t, size_t *);
extern byte *lfm_image_probe(const byte *, size_t, size_t *);
extern byte *lfm_image_encode(const byte *, size_t, size_t *);
extern byte *lfm_js_bundle(byte *, size_t, size_t *);

value lfm_native_rs_version(value unit) {
  CAMLparam1(unit);
  CAMLreturn(caml_copy_string(lfm_rs_version()));
}

value lfm_native_go_version(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(s);
  char *v = lfm_go_version();
  s = caml_copy_string(v);
  lfm_go_free((byte *)v);
  CAMLreturn(s);
}

/* Every engine as the Rust exports are typed; the Go export takes a non-const pointer, so it is
   called through an adapter rather than a cast (calling through a mismatched type is undefined). */
typedef byte *(*engine_fn)(const byte *, size_t, size_t *);
typedef void (*release_fn)(byte *, size_t);

static void go_release(byte *p, size_t n) { (void)n; lfm_go_free(p); }

static byte *js_bundle(const byte *req, size_t n, size_t *out) {
  /* esbuild only reads the request; cgo cannot spell const. */
  return lfm_js_bundle((byte *)req, n, out);
}

/* An engine that answers nothing (it never should) gives an empty string, which the OCaml side
   reports as an error like any unreadable answer: no exception escapes the result contract. */
static value call(value req, engine_fn engine, release_fn release) {
  CAMLparam1(req);
  CAMLlocal1(out);
  size_t n = caml_string_length(req), m = 0;
  byte *c = malloc(n == 0 ? 1 : n);
  if (c == NULL) caml_raise_out_of_memory();
  memcpy(c, String_val(req), n);
  caml_release_runtime_system();
  byte *r = engine(c, n, &m);
  caml_acquire_runtime_system();
  free(c);
  if (r == NULL) CAMLreturn(caml_alloc_string(0));
  out = caml_alloc_initialized_string(m, (const char *)r);
  release(r, m);
  CAMLreturn(out);
}

value lfm_native_css_bundle(value req) {
  return call(req, lfm_css_bundle, lfm_rs_free);
}

value lfm_native_image_probe(value req) {
  return call(req, lfm_image_probe, lfm_rs_free);
}

value lfm_native_image_encode(value req) {
  return call(req, lfm_image_encode, lfm_rs_free);
}

value lfm_native_js_bundle(value req) {
  return call(req, js_bundle, go_release);
}

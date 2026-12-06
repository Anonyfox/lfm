/* The only C between OCaml and lfm's native archives. A request is copied out of the OCaml heap, the
   runtime lock is released while the engine works (other domains keep running), and the answer is
   copied back and returned to the allocator of the side that made it. */
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <stdlib.h>
#include <string.h>

extern const char *lfm_rs_version(void);
extern char *lfm_go_version(void);
extern void lfm_go_free(char *);
extern void lfm_rs_free(char *);
extern char *lfm_css_bundle(const char *);
extern char *lfm_image_probe(const char *);
extern char *lfm_image_encode(const char *);
extern char *lfm_js_bundle(char *);

value lfm_native_rs_version(value unit) {
  CAMLparam1(unit);
  CAMLreturn(caml_copy_string(lfm_rs_version()));
}

value lfm_native_go_version(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(s);
  char *v = lfm_go_version();
  s = caml_copy_string(v);
  lfm_go_free(v);
  CAMLreturn(s);
}

typedef char *(*engine_fn)(char *);
typedef void (*free_fn)(char *);

/* One engine call. The request must be copied: once the runtime lock is released, the GC may move
   or free the OCaml string. The engine never sees OCaml memory. */
static value call(value req, engine_fn engine, free_fn release, const char *what) {
  CAMLparam1(req);
  CAMLlocal1(out);
  size_t n = caml_string_length(req);
  char *c = malloc(n + 1);
  if (c == NULL) caml_raise_out_of_memory();
  memcpy(c, String_val(req), n);
  c[n] = '\0';
  caml_release_runtime_system();
  char *r = engine(c);
  caml_acquire_runtime_system();
  free(c);
  if (r == NULL) caml_failwith(what);
  out = caml_copy_string(r);
  release(r);
  CAMLreturn(out);
}

value lfm_native_css_bundle(value req) {
  return call(req, (engine_fn)lfm_css_bundle, lfm_rs_free, "Lightning CSS returned nothing");
}

value lfm_native_image_probe(value req) {
  return call(req, (engine_fn)lfm_image_probe, lfm_rs_free, "the image probe returned nothing");
}

value lfm_native_image_encode(value req) {
  return call(req, (engine_fn)lfm_image_encode, lfm_rs_free, "the image encoder returned nothing");
}

value lfm_native_js_bundle(value req) {
  return call(req, lfm_js_bundle, lfm_go_free, "esbuild returned nothing");
}

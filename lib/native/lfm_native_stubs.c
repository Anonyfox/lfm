/* The only C between OCaml and lfm's native archives. A request is copied out of the OCaml heap, the
   runtime lock is released while the engine works (other domains keep running), and the response is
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
extern char *lfm_css_bundle(const char *);
extern void lfm_rs_free(char *);
extern char *lfm_js_bundle(char *);
extern char *lfm_image_probe(const char *);
extern char *lfm_image_encode(const char *);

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

static char *copy_request(value req) {
  size_t n = caml_string_length(req);
  char *c = malloc(n + 1);
  if (c != NULL) { memcpy(c, String_val(req), n); c[n] = '\0'; }
  return c;
}

/* One Rust call: the request leaves the OCaml heap, the runtime lock is released while the engine
   works, and the response goes back to Rust's allocator. */
static value rs_call(value req, char *(*f)(const char *), const char *what) {
  CAMLparam1(req);
  CAMLlocal1(out);
  char *c = copy_request(req);
  if (c == NULL) caml_failwith("lfm_native: out of memory");
  caml_release_runtime_system();
  char *r = f(c);
  caml_acquire_runtime_system();
  free(c);
  if (r == NULL) caml_failwith(what);
  out = caml_copy_string(r);
  lfm_rs_free(r);
  CAMLreturn(out);
}

value lfm_native_css_bundle(value req) {
  return rs_call(req, lfm_css_bundle, "lfm_native: Lightning CSS returned nothing");
}

value lfm_native_image_probe(value req) {
  return rs_call(req, lfm_image_probe, "lfm_native: the image probe returned nothing");
}

value lfm_native_image_encode(value req) {
  return rs_call(req, lfm_image_encode, "lfm_native: the image encoder returned nothing");
}

value lfm_native_js_bundle(value req) {
  CAMLparam1(req);
  CAMLlocal1(out);
  char *c = copy_request(req);
  if (c == NULL) caml_failwith("lfm_native: out of memory");
  caml_release_runtime_system();
  char *r = lfm_js_bundle(c);
  caml_acquire_runtime_system();
  free(c);
  if (r == NULL) caml_failwith("lfm_native: esbuild returned nothing");
  out = caml_copy_string(r);
  lfm_go_free(r);
  CAMLreturn(out);
}

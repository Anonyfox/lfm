/* The only C between OCaml and lfm's native archives. A request is an array of strings: a JSON
   header, then the blobs it names. They are gathered into one frame (native/rust/src/util.rs: the
   header's length in 8 little-endian bytes, the header, the blobs) outside the OCaml heap, since the
   GC may move the strings once the runtime lock is released, and the engine works while other
   domains keep running. Its answer stays where the engine put it, in a custom
   block that remembers how to give it back: OCaml copies out the header and each blob once, then
   releases it (the finaliser is the backstop). No NUL terminators, no strlen: any byte may cross. */
#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned char byte;

extern void lfm_rs_width(size_t threads);
value lfm_native_width(value n) {
  lfm_rs_width(Long_val(n));
  return Val_unit;
}

extern size_t lfm_rs_collect(_Bool pressure);
value lfm_native_collect(value pressure) {
  CAMLparam1(pressure);
  caml_release_runtime_system();
  size_t retained = lfm_rs_collect(Bool_val(pressure));
  caml_acquire_runtime_system();
  CAMLreturn(Val_long(retained));
}

extern const char *lfm_rs_version(void);
extern char *lfm_go_version(void);
extern void lfm_rs_free(byte *, size_t);
extern byte *lfm_css_bundle(const byte *, size_t, size_t *);
extern byte *lfm_image_probe(const byte *, size_t, size_t *);
extern byte *lfm_image_encode(const byte *, size_t, size_t *);
extern byte *lfm_html5_parse(const byte *, size_t, size_t *);
extern byte *lfm_style_compute(const byte *, size_t, size_t *);
extern byte *lfm_frames_render(const byte *, size_t, size_t *);
extern byte *lfm_pdf_print(const byte *, size_t, size_t *);
extern byte *lfm_pdf_pages(const byte *, size_t, size_t *);
extern byte *lfm_script_settle(const byte *, size_t, size_t *);
extern byte *lfm_regex_scan(const byte *, size_t, size_t *);
extern byte *lfm_predict_measure(const byte *, size_t, size_t *);
extern byte *lfm_recalc_run(const byte *, size_t, size_t *);
extern byte *lfm_xsd_check(const byte *, size_t, size_t *);
extern byte *lfm_xsd_prepare(const byte *, size_t, size_t *);
extern byte *lfm_fetch_get(const byte *, size_t, size_t *);
extern byte *lfm_math_render(const byte *, size_t, size_t *);
extern byte *lfm_bib_parse(const byte *, size_t, size_t *);
extern byte *lfm_bib_format(const byte *, size_t, size_t *);
extern byte *lfm_deflate_compress(const byte *, size_t, size_t *);
extern byte *lfm_watch_start(const byte *, size_t, size_t *);
extern byte *lfm_watch_next(const byte *, size_t, size_t *);
extern byte *lfm_watch_stop(const byte *, size_t, size_t *);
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
  free(v); /* Go allocates its answers with C.malloc */
  CAMLreturn(s);
}

/* Every engine as the Rust exports are typed; the Go export takes a non-const pointer, so it is
   called through an adapter rather than a cast (calling through a mismatched type is undefined). */
typedef byte *(*engine_fn)(const byte *, size_t, size_t *);
typedef void (*release_fn)(byte *, size_t);

/* Go allocates every answer with C.malloc: it goes back with free, never through a call into the Go
   runtime, which a GC finaliser must not make. */
static void go_release(byte *p, size_t n) {
  (void)n;
  free(p);
}

static byte *js_bundle(const byte *req, size_t n, size_t *out) {
  /* esbuild only reads the request; cgo cannot spell const. */
  return lfm_js_bundle((byte *)req, n, out);
}

/* An engine's answer, owned by its side until [release] gives it back. */
struct answer {
  byte *p;
  size_t n;
  release_fn release;
};

#define Answer_val(v) ((struct answer *)Data_custom_val(v))

static void answer_release(struct answer *a) {
  if (a->p != NULL) a->release(a->p, a->n);
  a->p = NULL;
  a->n = 0;
}

static void answer_finalize(value v) { answer_release(Answer_val(v)); }

static struct custom_operations answer_ops = {
    "lfm.native.answer",       answer_finalize,          custom_compare_default,
    custom_hash_default,       custom_serialize_default, custom_deserialize_default,
    custom_compare_ext_default, custom_fixed_length_default};

/* An engine that answers nothing (it never should) gives an empty answer, which the OCaml side
   reports as an error like any unreadable one: no exception escapes the result contract. */
static value call(value req, engine_fn engine, release_fn release) {
  CAMLparam1(req);
  CAMLlocal1(out);
  size_t n = 8, m = 0;
  for (mlsize_t i = 0; i < Wosize_val(req); i++) n += caml_string_length(Field(req, i));
  /* Allocated before the engine runs, so a failed allocation cannot strand its answer; filled in
     after, through [out], which the GC keeps current if it moved the block meanwhile. */
  out = caml_alloc_custom_mem(&answer_ops, sizeof(struct answer), 0);
  *Answer_val(out) = (struct answer){NULL, 0, release};
  byte *c = malloc(n);
  if (c == NULL) caml_raise_out_of_memory();
  uint64_t header = Wosize_val(req) == 0 ? 0 : caml_string_length(Field(req, 0));
  for (int i = 0; i < 8; i++) c[i] = (byte)(header >> (8 * i));
  byte *at = c + 8;
  for (mlsize_t i = 0; i < Wosize_val(req); i++) {
    size_t len = caml_string_length(Field(req, i));
    memcpy(at, String_val(Field(req, i)), len);
    at += len;
  }
  caml_release_runtime_system();
  byte *r = engine(c, n, &m);
  caml_acquire_runtime_system();
  free(c);
  if (r != NULL) *Answer_val(out) = (struct answer){r, m, release};
  CAMLreturn(out);
}

value lfm_native_answer_length(value a) { return Val_long(Answer_val(a)->n); }

/* [len] bytes at [off], copied into a new string; out of bounds (or released) is Invalid_argument. */
value lfm_native_answer_sub(value a, value off, value len) {
  CAMLparam3(a, off, len);
  CAMLlocal1(s);
  intnat o = Long_val(off), l = Long_val(len);
  size_t n = Answer_val(a)->n;
  if (o < 0 || l < 0 || (size_t)o > n || (size_t)l > n - (size_t)o)
    caml_invalid_argument("Lfm_native: answer range");
  s = caml_alloc_string(l);
  /* Read after allocating: the allocation may have moved the custom block (not what it points to). */
  memcpy(Bytes_val(s), Answer_val(a)->p + o, l);
  CAMLreturn(s);
}

value lfm_native_answer_release(value a) {
  answer_release(Answer_val(a));
  return Val_unit;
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

value lfm_native_html5_parse(value req) {
  return call(req, lfm_html5_parse, lfm_rs_free);
}

value lfm_native_regex_scan(value req) {
  return call(req, lfm_regex_scan, lfm_rs_free);
}

value lfm_native_predict_measure(value req) {
  return call(req, lfm_predict_measure, lfm_rs_free);
}

value lfm_native_recalc_run(value req) { return call(req, lfm_recalc_run, lfm_rs_free); }
value lfm_native_xsd_check(value req) { return call(req, lfm_xsd_check, lfm_rs_free); }
value lfm_native_xsd_prepare(value req) { return call(req, lfm_xsd_prepare, lfm_rs_free); }
value lfm_native_fetch_get(value req) { return call(req, lfm_fetch_get, lfm_rs_free); }
value lfm_native_math_render(value req) { return call(req, lfm_math_render, lfm_rs_free); }
value lfm_native_bib_parse(value req) { return call(req, lfm_bib_parse, lfm_rs_free); }
value lfm_native_bib_format(value req) { return call(req, lfm_bib_format, lfm_rs_free); }
value lfm_native_deflate_compress(value req) { return call(req, lfm_deflate_compress, lfm_rs_free); }

value lfm_native_watch_start(value req) { return call(req, lfm_watch_start, lfm_rs_free); }

/* Blocks until the next change: the runtime is released meanwhile, as for every engine call. */
value lfm_native_watch_next(value req) { return call(req, lfm_watch_next, lfm_rs_free); }

value lfm_native_watch_stop(value req) { return call(req, lfm_watch_stop, lfm_rs_free); }

value lfm_native_frames_render(value req) {
  return call(req, lfm_frames_render, lfm_rs_free);
}

value lfm_native_pdf_print(value req) { return call(req, lfm_pdf_print, lfm_rs_free); }
value lfm_native_pdf_pages(value req) { return call(req, lfm_pdf_pages, lfm_rs_free); }

value lfm_native_script_settle(value req) {
  return call(req, lfm_script_settle, lfm_rs_free);
}

value lfm_native_style_compute(value req) {
  return call(req, lfm_style_compute, lfm_rs_free);
}

value lfm_native_js_bundle(value req) {
  return call(req, js_bundle, go_release);
}


/* The tool payload may already have been read by the native entry point. */
extern const char *lfm_hook_input(size_t *);
extern byte *lfm_hook_targets(const char *, size_t, size_t *);


CAMLprim value lfm_hook_buffer(value unit) {
  size_t len;
  const char *p = lfm_hook_input(&len);
  if (!p) return Val_none;
  value s = caml_alloc_initialized_string(len, p);
  return caml_alloc_some(s);
}

CAMLprim value lfm_route(value payload) {
  size_t len;
  byte *p = lfm_hook_targets(String_val(payload), caml_string_length(payload), &len);
  value s = caml_alloc_initialized_string(len, (const char *)p);
  lfm_rs_free(p, len);
  return s;
}

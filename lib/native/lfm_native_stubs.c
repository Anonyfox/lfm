/* The only C between OCaml and lfm's native archives. Strings are copied into the OCaml heap; the
   runtime lock is released around anything that can block (none yet). */
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <stdlib.h>

extern const char *lfm_rs_version(void);
extern char *lfm_go_version(void);

value lfm_native_rs_version(value unit) {
  CAMLparam1(unit);
  CAMLreturn(caml_copy_string(lfm_rs_version()));
}

value lfm_native_go_version(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(s);
  char *v = lfm_go_version();
  s = caml_copy_string(v);
  free(v);
  CAMLreturn(s);
}

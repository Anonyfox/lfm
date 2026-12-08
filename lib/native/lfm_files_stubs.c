/* Exchanging two paths in one step, where the operating system can: macOS renamex_np with
   RENAME_SWAP, Linux renameat2 with RENAME_EXCHANGE. Readers then see the old tree or the new one,
   never neither. Answers 0, or the errno. Whatever the reason it fails (no support in the system
   or the filesystem, or anything else), the caller falls back to two renames, which also recover
   from every failure the exchange could have. */
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__)
#include <stdio.h>
#elif defined(__linux__)
#include <fcntl.h>
#include <sys/syscall.h>
#include <unistd.h>
#ifndef RENAME_EXCHANGE
#define RENAME_EXCHANGE (1 << 1)
#endif
#endif

value lfm_fs_exchange(value a, value b) {
  CAMLparam2(a, b);
  /* Copied before the runtime lock is released: the GC may move the OCaml strings meanwhile. */
  char *pa = strdup(String_val(a));
  char *pb = strdup(String_val(b));
  int err = 0;
  if (pa == NULL || pb == NULL) {
    err = ENOMEM;
  } else {
    caml_release_runtime_system();
#if defined(__APPLE__)
    if (renamex_np(pa, pb, RENAME_SWAP) != 0) err = errno;
#elif defined(__linux__) && defined(SYS_renameat2)
    if (syscall(SYS_renameat2, AT_FDCWD, pa, AT_FDCWD, pb, RENAME_EXCHANGE) != 0) err = errno;
#else
    err = ENOSYS;
#endif
    caml_acquire_runtime_system();
  }
  free(pa);
  free(pb);
  CAMLreturn(Val_int(err));
}

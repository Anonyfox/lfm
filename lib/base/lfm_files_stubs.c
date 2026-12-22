/* Reading a file whole with its stamp, and exchanging two paths.

   Exchanging two paths in one step, where the operating system can: macOS renamex_np with
   RENAME_SWAP, Linux renameat2 with RENAME_EXCHANGE. Readers then see the old tree or the new one,
   never neither. Answers 0, or the errno. Whatever the reason it fails (no support in the system
   or the filesystem, or anything else), the caller falls back to two renames, which also recover
   from every failure the exchange could have. */
#define _GNU_SOURCE
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "lfm_stamp.h"

#if defined(__APPLE__)
#include <stdio.h>
#elif defined(__linux__)
#include <sys/syscall.h>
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

/* The open file at [fd] from its start: 0, or the errno. [*buf] holds [*cap] bytes and is replaced
   by a malloc'd one when the file does not fit. A regular file ends at the size its stamp names;
   one of size 0 (some system files say so) and anything else is read to its end. */
static int slurp(int fd, const struct stat *st, char **buf, size_t *cap, int *owned, size_t *len) {
  size_t known = S_ISREG(st->st_mode) && st->st_size > 0 ? (size_t)st->st_size : 0;
  size_t n = 0;
  if (known > *cap) {
    char *b = malloc(known);
    if (b == NULL) return ENOMEM;
    *buf = b, *cap = known, *owned = 1;
  }
  while (known == 0 || n < known) {
    if (n == *cap) {
      char *b = malloc(*cap * 2);
      if (b == NULL) return ENOMEM;
      memcpy(b, *buf, n);
      if (*owned) free(*buf);
      *buf = b, *cap *= 2, *owned = 1;
    }
    size_t want = (known == 0 ? *cap : known) - n;
    /* macOS refuses a single read of 2 GB or more. */
    ssize_t got = read(fd, *buf + n, want > (1u << 30) ? (1u << 30) : want);
    if (got < 0) {
      if (errno == EINTR) continue;
      return errno;
    }
    if (got == 0) break;
    n += (size_t)got;
  }
  *len = n;
  return 0;
}

/* (bytes, stamp) of the file at a path; Sys_error as the channel functions raise it. The stamp is
   the open file's, so a rename meanwhile never pairs one file's stamp with another's bytes. Five
   system calls and no channel; the runtime lock is free during all of them. */
value lfm_fs_read(value path) {
  CAMLparam1(path);
  CAMLlocal5(bytes, stamp, time, out, message);
  char small[32 * 1024];
  char *buf = small;
  size_t cap = sizeof small, len = 0;
  int owned = 0, err = 0;
  struct stat st;
  char *p = caml_stat_strdup(String_val(path));
  int named = strlen(p) == caml_string_length(path);
  caml_release_runtime_system();
  /* A name with a NUL in it names no file. */
  int fd = -1;
  if (!named) errno = ENOENT;
  else
    do fd = open(p, O_RDONLY | O_CLOEXEC);
    while (fd < 0 && errno == EINTR);
  if (fd < 0) err = errno;
  else {
    err = fstat(fd, &st) != 0 ? errno : slurp(fd, &st, &buf, &cap, &owned, &len);
    close(fd);
  }
  caml_acquire_runtime_system();
  if (err != 0) {
    if (owned) free(buf);
    message = caml_alloc_sprintf("%s: %s", p, strerror(err));
    caml_stat_free(p);
    caml_raise_sys_error(message);
  }
  caml_stat_free(p);
  bytes = caml_alloc_initialized_string(len, buf);
  if (owned) free(buf);
  /* A Fs.stamp: size, mtime, ctime, ino, dev. */
  stamp = caml_alloc_tuple(5);
  Store_field(stamp, 0, Val_long(st.st_size));
  time = caml_copy_double(timestamp(st.st_mtime, MTIME_NSEC(st)));
  Store_field(stamp, 1, time);
  time = caml_copy_double(timestamp(st.st_ctime, CTIME_NSEC(st)));
  Store_field(stamp, 2, time);
  Store_field(stamp, 3, Val_long(st.st_ino));
  Store_field(stamp, 4, Val_long(st.st_dev));
  out = caml_alloc_tuple(2);
  Store_field(out, 0, bytes);
  Store_field(out, 1, stamp);
  CAMLreturn(out);
}

/* Now, on the clock files are stamped by. Linux stamps them with the time of its last tick, up to
   10 ms behind clock_gettime(CLOCK_REALTIME): by that clock, a file written now is older than now. */
value lfm_fs_clock(value unit) {
  struct timespec t;
  (void)unit;
#ifdef CLOCK_REALTIME_COARSE
  clock_gettime(CLOCK_REALTIME_COARSE, &t);
#else
  clock_gettime(CLOCK_REALTIME, &t);
#endif
  return caml_copy_double(timestamp(t.tv_sec, t.tv_nsec));
}

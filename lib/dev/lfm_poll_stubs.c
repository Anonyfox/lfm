#include <caml/mlvalues.h>
#include <limits.h>
#include <sys/resource.h>

/* Eio's poll array is allocated before the watch raises the soft limit. */
CAMLprim value lfm_poll_limit(value unit) {
#ifdef __APPLE__
  struct rlimit files;
  if (!getrlimit(RLIMIT_NOFILE, &files) && files.rlim_cur < OPEN_MAX)
    return Val_int(files.rlim_cur);
  return Val_int(OPEN_MAX);
#else
  return Val_int(0);
#endif
}

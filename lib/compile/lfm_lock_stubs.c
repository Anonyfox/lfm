#include <caml/mlvalues.h>
#include <caml/unixsupport.h>
#include <errno.h>
#include <sys/file.h>

CAMLprim value lfm_try_flock(value fd) {
  while (flock(Int_val(fd), LOCK_EX | LOCK_NB) < 0) {
    if (errno == EWOULDBLOCK) return Val_false;
    if (errno != EINTR) uerror("flock", Nothing);
  }
  return Val_true;
}

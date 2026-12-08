/* The width of the terminal on a file descriptor, in columns: what a pinned region must fit in, so
   no line wraps and the region can be repainted by moving the cursor up its line count. 0 when the
   descriptor is not a terminal or the system does not say. */
#include <caml/mlvalues.h>
#include <sys/ioctl.h>
#include <unistd.h>

value lfm_tty_width(value fd) {
  struct winsize w;
  if (ioctl(Int_val(fd), TIOCGWINSZ, &w) == 0 && w.ws_col > 0) return Val_int(w.ws_col);
  return Val_int(0);
}

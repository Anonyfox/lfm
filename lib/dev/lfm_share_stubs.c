#include <caml/fail.h>
/* POSIX record locks belong to the process. One descriptor per dev, and only
   its compiler or its painter (never both) may hold a grant. No live counts
   on disk. A killed process loses its demand, priority and slots together. */
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <caml/unixsupport.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static int region(int fd, int op, short type, off_t start, off_t len) {
  struct flock l = {.l_type=type, .l_whence=SEEK_SET, .l_start=start, .l_len=len};
  int r;
  do r = fcntl(fd, op, &l); while (r < 0 && errno == EINTR);
  if (r < 0) return op == F_SETLK && (errno == EAGAIN || errno == EACCES) ? 0 : -1;
  return op == F_GETLK ? l.l_type == F_UNLCK : 1;
}

/* Serialise opening and last-close unlink on byte zero. A starter
   that had already opened the unlinked inode must join the new one. */
CAMLprim value lfm_share_open(value file) {
  for (;;) {
    int fd = open(String_val(file), O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW, 0600);
    if (fd < 0) caml_uerror("open CPU share", file);
    struct stat s;
    if (region(fd,F_SETLKW,F_WRLCK,0,1) < 0 || fstat(fd, &s) || !S_ISREG(s.st_mode) ||
        s.st_uid != geteuid() || region(fd,F_SETLK,F_RDLCK,1,1) != 1) {
      close(fd);
      caml_failwith("cannot lock the user's CPU share");
    }
    region(fd,F_SETLK,F_UNLCK,0,1);
    if (s.st_nlink) return Val_int(fd);
    close(fd);
  }
}

CAMLprim value lfm_share_close(value file, value handle) {
  int fd = Int_val(handle);
  if (region(fd,F_SETLKW,F_WRLCK,0,1) == 1 && region(fd,F_SETLK,F_WRLCK,1,1) == 1)
    unlink(String_val(file));
  close(fd);
  return Val_unit;
}

/* Byte 2 is the priority gate. [3,3+n) are the CPUs. Above that, each
   active site marks one byte, even while queued. Try the entire grant in
   one call in the common case. Contention sleeps in the kernel. */
static int grant(int fd, int n, int cap, int high) {
  int base = 3+n, ticket = 0, got = 0, r;
  if (region(fd,F_SETLKW,high ? F_RDLCK : F_WRLCK,2,1) < 0) return -1;
  /* With a second dev alive, leave the last core available for a
     request arriving during a background batch. Never idle it alone. */
  int slots = n;
  if (!high) {
    if (region(fd,F_SETLK,F_UNLCK,2,1) < 0) return -1;
    if (n > 1 && region(fd,F_GETLK,F_WRLCK,1,1) == 0) slots--;
  }
  if (cap > slots) cap = slots;
  while ((r=region(fd,F_SETLK,F_WRLCK,base+ticket,1)) == 0) ticket++;
  if (r < 0) return -1;
  if (!ticket && region(fd,F_GETLK,F_WRLCK,base+1,0) == 1 &&
      region(fd,F_SETLK,F_WRLCK,3,cap) == 1) {
    got = cap;
  } else {
    /* Claim a first slot before sizing the batch. A blocked site wakes
       after a release, so size against current demand, not the old grant. */
    int first = ticket%slots;
    for (int i=0; i<slots; i++) {
      first = (ticket+i)%slots;
      r = region(fd,F_SETLK,F_WRLCK,3+first,1);
      if (r < 0) return -1;
      if (r) break;
    }
    if (!r && region(fd,F_SETLKW,F_WRLCK,3+first,1) < 0) return -1;
    got = 1;
    int active = 1;
    for (int i=base; region(fd,F_GETLK,F_WRLCK,i,0) == 0; i++)
      active += region(fd,F_GETLK,F_WRLCK,i,1) == 0;
    int target = n/active + (ticket < n%active);
    for (int i=1; i<slots && got<target && got<cap; i++) {
      r = region(fd,F_SETLK,F_WRLCK,3+(first+i)%slots,1);
      if (r < 0) return -1;
      got += r;
    }
  }
  if (high && region(fd,F_SETLK,F_UNLCK,2,1) < 0) return -1;
  return got;
}

CAMLprim value lfm_share_take(value handle, value count, value limit, value waiting) {
  int fd = Int_val(handle), n = Int_val(count), cap = Int_val(limit), high = Bool_val(waiting);
  caml_release_runtime_system();
  int got = grant(fd,n,cap,high);
  int err = errno;
  caml_acquire_runtime_system();
  if (got < 0) {
    region(fd,F_SETLK,F_UNLCK,2,0);
    caml_unix_error(err,"CPU share",Nothing);
  }
  return Val_int(got);
}

CAMLprim value lfm_share_release(value handle) {
  if (region(Int_val(handle),F_SETLK,F_UNLCK,2,0) < 0)
    caml_uerror("release CPU share",Nothing);
  return Val_unit;
}

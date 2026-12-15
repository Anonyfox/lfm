/* Fs operations needed without the OCaml runtime: hook routing before
   startup and OS watch registration on a blocking thread. No source
   contents. On Darwin every watch handle is event-only. */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

char *lfm_fs_canonical(const char *path) { return realpath(path, NULL); }

struct identity {
  uint64_t dev, ino;
  int kind;
};

static void describe(const struct stat *st, struct identity *out) {
  out->dev = st->st_dev;
  out->ino = st->st_ino;
  out->kind = S_ISDIR(st->st_mode) ? 1 : S_ISREG(st->st_mode) ? 2 : 0;
}

int lfm_fs_identity(const char *path, int follow, struct identity *out) {
  struct stat st;
  if ((follow ? stat(path, &st) : lstat(path, &st)) != 0) return -1;
  describe(&st, out);
  return 0;
}

#ifdef __APPLE__
#include <dirent.h>
#include <string.h>

int lfm_fs_vnode(const char *path, struct identity *out) {
  int fd = open(path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) return -1;
  struct stat st;
  if (fstat(fd, &st) != 0) {
    int error = errno;
    close(fd);
    errno = error;
    return -1;
  }
  describe(&st, out);
  return fd;
}

/* A partial listing cannot prove watcher coverage. Propagate errors to
   the watcher so dev validates every read after a lost event. */
int lfm_fs_children(const char *path, void *ctx, void (*visit)(void *, const char *)) {
  DIR *d = opendir(path);
  if (d == NULL) return -1;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(d);
    if (entry == NULL) {
      int error = errno;
      closedir(d);
      errno = error;
      return error == 0 ? 0 : -1;
    }
    const char *name = entry->d_name;
    if (strcmp(name, ".") && strcmp(name, "..")) visit(ctx, name);
  }
}
#endif

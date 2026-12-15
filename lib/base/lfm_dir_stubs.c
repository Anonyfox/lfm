/* A folder's entries with their stats, in one call, outside the runtime lock, then one OCaml
   array. A walk of a site's sources stats tens of thousands of files; through Unix.stat each one
   costs a path lookup, a record and a lock round trip, and on macOS a system call of about 10 us.
   macOS reads a whole folder's attributes with getattrlistbulk (a few calls a folder); elsewhere
   readdir and fstatat relative to the open folder.

   Each entry: (name, kind, size, mtime, ctime, ino, dev), kind 0 a regular file, 1 a folder, 2 a
   symbolic link (only when not following), 3 anything else. An entry that vanished or cannot be
   stated is left out. The times are converted exactly as the Unix library converts them, so a
   stamp from here equals one from Unix.stat. None when the folder cannot be read. */
#define _GNU_SOURCE
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/threads.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <sys/attr.h>
#include <sys/vnode.h>
#endif

struct entry {
  char *name;
  int kind;
  long long size;
  double mtime, ctime;
  long long ino, dev;
};

/* The Unix library's caml_unix_stat_timestamp: seconds plus nanoseconds as a double, never
   rounded up to the next second. */
static double timestamp(time_t sec, long nsec) {
  double s = (double)sec;
  double t = s + (double)nsec / 1e9;
  if (t == s + 1.0) t = nextafter(t, s);
  return t;
}

#if defined(__APPLE__)
#define MTIME_NSEC(st) ((st).st_mtimespec.tv_nsec)
#define CTIME_NSEC(st) ((st).st_ctimespec.tv_nsec)
#else
#define MTIME_NSEC(st) ((st).st_mtim.tv_nsec)
#define CTIME_NSEC(st) ((st).st_ctim.tv_nsec)
#endif

struct list {
  struct entry *es;
  size_t n, cap;
};

/* Adds an entry (its name copied); 0 when out of memory. */
static int push(struct list *l, const char *name, int kind, long long size, double mtime,
                double ctime, long long ino, long long dev) {
  if (l->n == l->cap) {
    size_t c = l->cap == 0 ? 64 : l->cap * 2;
    struct entry *grown = realloc(l->es, c * sizeof *l->es);
    if (grown == NULL) return 0;
    l->es = grown;
    l->cap = c;
  }
  char *copy = strdup(name);
  if (copy == NULL) return 0;
  l->es[l->n++] = (struct entry){copy, kind, size, mtime, ctime, ino, dev};
  return 1;
}

static int kind_of(mode_t m) {
  return S_ISREG(m) ? 0 : S_ISDIR(m) ? 1 : S_ISLNK(m) ? 2 : 3;
}

/* An entry by fstatat: 1 added, 0 out of memory, -1 left out (it cannot be stated). */
static int push_stat(struct list *l, int dir, const char *name, int flags) {
  struct stat st;
  if (fstatat(dir, name, &st, flags) != 0) return -1;
  return push(l, name, kind_of(st.st_mode), (long long)st.st_size,
              timestamp(st.st_mtime, MTIME_NSEC(st)), timestamp(st.st_ctime, CTIME_NSEC(st)),
              (long long)st.st_ino, (long long)st.st_dev);
}

#if defined(__APPLE__)
/* The folder's entries by getattrlistbulk: 1 read, 0 failed. A symbolic link is stated on its
   own. A folder's size is left 0 (st_size of a folder means nothing portable). */
static int list_bulk(struct list *l, int fd, int follow) {
  struct attrlist al;
  memset(&al, 0, sizeof al);
  al.bitmapcount = ATTR_BIT_MAP_COUNT;
  al.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID |
                  ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_FILEID;
  al.fileattr = ATTR_FILE_DATALENGTH;
  static const size_t size = 128 * 1024;
  char *buf = malloc(size);
  if (buf == NULL) return 0;
  int ok = 1;
  for (;;) {
    int count = getattrlistbulk(fd, &al, buf, size, 0);
    if (count == 0) break;
    if (count < 0) { ok = 0; break; }
    char *entry = buf;
    for (int i = 0; i < count && ok; i++) {
      uint32_t length;
      memcpy(&length, entry, sizeof length);
      char *field = entry + sizeof(uint32_t);
      attribute_set_t got;
      memcpy(&got, field, sizeof got);
      field += sizeof got;
      uint32_t error = 0;
      if (got.commonattr & ATTR_CMN_ERROR) {
        memcpy(&error, field, sizeof error);
        field += sizeof error;
      }
      const char *name = NULL;
      if (got.commonattr & ATTR_CMN_NAME) {
        attrreference_t ref;
        memcpy(&ref, field, sizeof ref);
        name = field + ref.attr_dataoffset;
        field += sizeof ref;
      }
      dev_t dev = 0;
      if (got.commonattr & ATTR_CMN_DEVID) { memcpy(&dev, field, sizeof dev); field += sizeof dev; }
      fsobj_type_t type = VNON;
      if (got.commonattr & ATTR_CMN_OBJTYPE) { memcpy(&type, field, sizeof type); field += sizeof type; }
      struct timespec mt = {0, 0}, ct = {0, 0};
      if (got.commonattr & ATTR_CMN_MODTIME) { memcpy(&mt, field, sizeof mt); field += sizeof mt; }
      if (got.commonattr & ATTR_CMN_CHGTIME) { memcpy(&ct, field, sizeof ct); field += sizeof ct; }
      uint64_t ino = 0;
      if (got.commonattr & ATTR_CMN_FILEID) { memcpy(&ino, field, sizeof ino); field += sizeof ino; }
      off_t bytes = 0;
      if (got.fileattr & ATTR_FILE_DATALENGTH) { memcpy(&bytes, field, sizeof bytes); field += sizeof bytes; }
      entry += length;
      int complete = (got.commonattr & (ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME |
                                        ATTR_CMN_CHGTIME | ATTR_CMN_FILEID)) ==
                     (ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME |
                      ATTR_CMN_FILEID);
      if (error != 0 || name == NULL) continue;
      if (type == VLNK) {
        if (push_stat(l, fd, name, follow ? 0 : AT_SYMLINK_NOFOLLOW) == 0) ok = 0;
        continue;
      }
      if (!complete) {
        if (push_stat(l, fd, name, AT_SYMLINK_NOFOLLOW) == 0) ok = 0;
        continue;
      }
      int kind = type == VREG ? 0 : type == VDIR ? 1 : 3;
      if (!push(l, name, kind, kind == 0 ? (long long)bytes : 0, timestamp(mt.tv_sec, mt.tv_nsec),
                timestamp(ct.tv_sec, ct.tv_nsec), (long long)ino, (long long)dev))
        ok = 0;
    }
    if (!ok) break;
  }
  free(buf);
  return ok;
}
#endif

value lfm_dir_list(value path, value follow) {
  CAMLparam2(path, follow);
  CAMLlocal4(out, arr, item, name);
  char *p = strdup(String_val(path));
  int fol = Bool_val(follow);
  struct list l = {NULL, 0, 0};
  int ok = 0;
  if (p != NULL) {
    caml_release_runtime_system();
    int fd = open(p, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd >= 0) {
#if defined(__APPLE__)
      ok = list_bulk(&l, fd, fol);
      close(fd);
#else
      DIR *d = fdopendir(fd);
      if (d == NULL) close(fd);
      else {
        ok = 1;
        struct dirent *de;
        while (ok && (de = readdir(d)) != NULL) {
          const char *nm = de->d_name;
          if (nm[0] == '.' && (nm[1] == 0 || (nm[1] == '.' && nm[2] == 0))) continue;
          if (push_stat(&l, dirfd(d), nm, fol ? 0 : AT_SYMLINK_NOFOLLOW) == 0) ok = 0;
        }
        closedir(d);
      }
#endif
    }
    caml_acquire_runtime_system();
  }
  free(p);
  struct entry *es = l.es;
  size_t n = l.n;
  if (!ok) {
    for (size_t i = 0; i < n; i++) free(es[i].name);
    free(es);
    CAMLreturn(Val_none);
  }
  arr = caml_alloc(n, 0);
  for (size_t i = 0; i < n; i++) {
    name = caml_copy_string(es[i].name);
    item = caml_alloc_tuple(7);
    Store_field(item, 0, name);
    Store_field(item, 1, Val_int(es[i].kind));
    Store_field(item, 2, Val_long(es[i].size));
    Store_field(item, 3, caml_copy_double(es[i].mtime));
    Store_field(item, 4, caml_copy_double(es[i].ctime));
    Store_field(item, 5, Val_long(es[i].ino));
    Store_field(item, 6, Val_long(es[i].dev));
    Store_field(arr, i, item);
    free(es[i].name);
  }
  free(es);
  out = caml_alloc_some(arr);
  CAMLreturn(out);
}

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

#include <caml/alloc.h>
#if defined(__APPLE__)
#include <sys/mount.h>
#elif defined(__linux__)
#include <sys/vfs.h>
#endif

/* Only local filesystems with known event semantics qualify. Linux shares
   one magic for ext2/3/4, and another for FUSE, including remote mounts. */
CAMLprim value lfm_fs_type(value root) {
#if defined(__APPLE__) || defined(__linux__)
  struct statfs fs;
  if (statfs(String_val(root), &fs)) return caml_copy_string("unknown");
#ifdef __APPLE__
  return caml_copy_string(fs.f_fstypename);
#else
  switch ((unsigned int)fs.f_type) {
    case 0xef53: return caml_copy_string("ext4");
    case 0x58465342: return caml_copy_string("xfs");
    case 0x9123683e: return caml_copy_string("btrfs");
    case 0x01021994: return caml_copy_string("tmpfs");
    case 0x2fc12fc1: return caml_copy_string("zfs");
    case 0xf2f52010: return caml_copy_string("f2fs");
  }
#endif
#endif
  return caml_copy_string("unknown");
}

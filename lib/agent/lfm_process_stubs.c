#define _GNU_SOURCE
#include <caml/mlvalues.h>
#include <caml/unixsupport.h>
#include <fcntl.h>
#include <spawn.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
#include <stdlib.h>
#include <errno.h>
#ifdef __APPLE__
#include <mach/mach.h>
#else
#include <stdio.h>
#include <dirent.h>
#endif

CAMLprim value lfm_same_user(value fd) {
#ifdef __APPLE__
  uid_t user;
  gid_t group;
  return Val_bool(!getpeereid(Int_val(fd), &user, &group) && user == geteuid());
#else
  struct ucred peer;
  socklen_t len = sizeof(peer);
  return Val_bool(!getsockopt(Int_val(fd), SOL_SOCKET, SO_PEERCRED, &peer, &len)
                  && len == sizeof(peer) && peer.uid == geteuid());
#endif
}

/* Only the one-shot startup reply goes back to the caller. Keep 1 and 2
   occupied by /dev/null so no socket becomes stdout or stderr. */
CAMLprim value lfm_detach(value exe, value root, value env, value lockfd, value ready) {
  posix_spawnattr_t attr;
  posix_spawn_file_actions_t actions;
  short flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK;
  sigset_t empty;
  sigemptyset(&empty);
  int err = posix_spawnattr_init(&attr);
  if (err) goto fail;
  err = posix_spawn_file_actions_init(&actions);
  if (err) goto free_attr;
#ifdef __APPLE__
  flags |= POSIX_SPAWN_CLOEXEC_DEFAULT;
#endif
  if (!(err = posix_spawnattr_setflags(&attr, flags)))
    err = posix_spawnattr_setsigmask(&attr, &empty);
  /* dup2(fd, fd) need not clear close-on-exec on Darwin. */
  int held = fcntl(Int_val(lockfd), F_DUPFD_CLOEXEC, 5);
  int report = fcntl(Int_val(ready), F_DUPFD_CLOEXEC, 5);
  if (held < 0 || report < 0) err = errno;
  if (!err) err = posix_spawn_file_actions_adddup2(&actions, report, 4);
  if (!err) err = posix_spawn_file_actions_adddup2(&actions, held, 3);
  if (!err) err = posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDWR, 0);
  for (int i = 1; !err && i <= 2; i++)
    err = posix_spawn_file_actions_adddup2(&actions, 0, i);
#ifndef __APPLE__
  /* musl lacks addclosefrom_np. This client has no concurrent descriptor users. */
  DIR *fds = opendir("/proc/self/fd");
  if (!fds) err = errno;
  else {
    struct dirent *entry;
    while (!err && (entry = readdir(fds))) {
      int fd = atoi(entry->d_name);
      if (fd > 4 && fd != dirfd(fds))
        err = posix_spawn_file_actions_addclose(&actions, fd);
    }
    closedir(fds);
  }
#endif
  char *args[] = {(char *)String_val(exe), "dev", "--inherited-lock", (char *)String_val(root), NULL};
  size_t n = Wosize_val(env);
  char **vars = calloc(n + 1, sizeof(char *));
  if (!vars) err = ENOMEM;
  if (!err) {
    for (size_t i = 0; i < n; i++) vars[i] = (char *)String_val(Field(env, i));
    pid_t pid;
    err = posix_spawn(&pid, args[0], &actions, &attr, args, vars);
  }
  if (report >= 0) close(report);
  if (held >= 0) close(held);
  free(vars);
  posix_spawn_file_actions_destroy(&actions);
free_attr:
  posix_spawnattr_destroy(&attr);
fail:
  if (err) caml_unix_error(err, "posix_spawn", Nothing);
  return Val_unit;
}

CAMLprim value lfm_resident(value unit) {
#ifdef __APPLE__
  mach_task_basic_info_data_t info;
  mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
  if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS)
    return Val_long(info.resident_size);
#else
  FILE *f = fopen("/proc/self/statm", "r");
  if (f) {
    long pages;
    int ok = fscanf(f, "%*d %ld", &pages);
    fclose(f);
    if (ok == 1) return Val_long(pages * sysconf(_SC_PAGESIZE));
  }
#endif
  return Val_long(0);
}

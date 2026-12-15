/* One subscription per dev. Wake Eio via an ordinary descriptor, never
   enter OCaml from a dispatch callback or poll a memory counter. */
#include <caml/mlvalues.h>
#include <fcntl.h>
#include <unistd.h>
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#include <stdint.h>
static dispatch_source_t pressure;
static void notify(void *context) {
  char b = 1;
  (void)write((int)(intptr_t)context, &b, 1);
}
static void dispose(void *context) { close((int)(intptr_t)context); }

CAMLprim value lfm_pressure(value unit) {
  int f[2];
  if (pipe(f)) return Val_int(-1);
  for (int i=0; i<2; ++i) {
    fcntl(f[i], F_SETFD, FD_CLOEXEC);
    fcntl(f[i], F_SETFL, O_NONBLOCK);
  }
  pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
    DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
    dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0));
  if (!pressure) { close(f[0]); close(f[1]); return Val_int(-1); }
  dispatch_set_context(pressure, (void *)(intptr_t)f[1]);
  dispatch_source_set_event_handler_f(pressure, notify);
  dispatch_source_set_cancel_handler_f(pressure, dispose);
  dispatch_resume(pressure);
  return Val_int(f[0]);
}

CAMLprim value lfm_pressure_drain(value fd) {
  char buf[64];
  while (read(Int_val(fd), buf, sizeof(buf)) > 0) {}
  return Val_unit;
}

CAMLprim value lfm_pressure_stop(value fd) {
  dispatch_source_cancel(pressure);
  dispatch_release(pressure);
  close(Int_val(fd));
  return Val_unit;
}
#else
#include <sys/epoll.h>
#include <stdio.h>
#include <string.h>
static int source;
static int subscribe(int ep, const char *path, int psi) {
  int fd = open(path, (psi ? O_RDWR : O_RDONLY) | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) return 0;
  /* 100 ms of stalled tasks in a two-second window. */
  static const char trigger[] = "some 100000 2000000";
  struct epoll_event event = {.events=EPOLLPRI|EPOLLET};
  if ((!psi || write(fd,trigger,sizeof(trigger)-1) == sizeof(trigger)-1) &&
      !epoll_ctl(ep,EPOLL_CTL_ADD,fd,&event)) {
    source = fd;
    return 1;
  }
  close(fd);
  return 0;
}

CAMLprim value lfm_pressure(value unit) {
  int ep = epoll_create1(EPOLL_CLOEXEC);
  if (ep < 0) return Val_int(-1);
  char line[4096], path[4160];
  FILE *cg = fopen("/proc/self/cgroup","r");
  int ok = 0;
  if (cg) {
    while (fgets(line,sizeof(line),cg)) {
      if (strncmp(line,"0::/",4)) continue;
      line[strcspn(line,"\n")] = 0;
      snprintf(path,sizeof(path),"/sys/fs/cgroup%s/memory.events",line+3);
      ok = subscribe(ep,path,0);
      break;
    }
    fclose(cg);
  }
  if (ok || subscribe(ep,"/proc/pressure/memory",1)) return Val_int(ep);
  close(ep);
  return Val_int(-1);
}

CAMLprim value lfm_pressure_drain(value fd) {
  struct epoll_event e;
  char buf[512];
  if (epoll_wait(Int_val(fd), &e, 1, 0) > 0) (void)pread(source,buf,sizeof(buf),0);
  return Val_unit;
}
CAMLprim value lfm_pressure_stop(value fd) {
  close(source);
  close(Int_val(fd));
  return Val_unit;
}
#endif

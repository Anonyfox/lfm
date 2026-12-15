/* lfm: how long this process's threads have waited, runnable, for a CPU, in nanoseconds: time other
   processes took, which a test's budget does not count. 0 where the system does not tell. */
#include <caml/alloc.h>
#include <caml/mlvalues.h>
#include <stdint.h>

#if defined(__APPLE__)
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <unistd.h>

value fennec_runnable_ns(value unit) {
  (void)unit;
  struct rusage_info_v4 ri;
  if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) return caml_copy_int64(0);
  static mach_timebase_info_data_t tb;
  if (tb.denom == 0) mach_timebase_info(&tb);
  return caml_copy_int64((int64_t)(ri.ri_runnable_time * tb.numer / tb.denom));
}
#elif defined(__linux__)
#include <dirent.h>
#include <stdio.h>

/* Each thread's second schedstat field: nanoseconds spent waiting on a run queue. */
value fennec_runnable_ns(value unit) {
  (void)unit;
  int64_t total = 0;
  DIR *d = opendir("/proc/self/task");
  if (d == NULL) return caml_copy_int64(0);
  struct dirent *e;
  while ((e = readdir(d)) != NULL) {
    if (e->d_name[0] == '.') continue;
    char path[96];
    snprintf(path, sizeof path, "/proc/self/task/%s/schedstat", e->d_name);
    FILE *f = fopen(path, "r");
    if (f == NULL) continue;
    unsigned long long run = 0, wait = 0;
    if (fscanf(f, "%llu %llu", &run, &wait) == 2) total += (int64_t)wait;
    fclose(f);
  }
  closedir(d);
  return caml_copy_int64(total);
}
#else
value fennec_runnable_ns(value unit) {
  (void)unit;
  return caml_copy_int64(0);
}
#endif

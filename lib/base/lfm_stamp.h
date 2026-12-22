/* File times as the Unix library converts them, so a stamp taken here equals one from Unix.stat. */
#ifndef LFM_STAMP_H
#define LFM_STAMP_H
#include <math.h>
#include <sys/stat.h>
#include <time.h>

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
#endif

/* Text.find's search. Nothing is allocated and no lock released, so OCaml calls it like a function
   of its own. */
#define _GNU_SOURCE
#include <caml/mlvalues.h>
#include <stdint.h>
#include <string.h>

typedef uint8_t bytes16 __attribute__((vector_size(16)));

static inline bytes16 load(const char *p) {
  bytes16 v;
  memcpy(&v, p, sizeof v);
  return v;
}

/* The first [sub] (1 byte or more) in [n] bytes of text, or NULL. Sixteen places at a time are tried
   by the pattern's first and last byte together, which few places of ordinary text pass; a place that
   does is compared in full. Text where many pass and fail ("aaa…b" in "aaa…a") is left to memmem,
   slower here but linear whatever the text. */
static const char *search(const char *text, size_t n, const char *sub, size_t m) {
  if (m > n) return NULL;
  const char *p = text, *end = text + (n - m) + 1; /* past the last place it can start */
  const bytes16 first = (bytes16){0} + (uint8_t)sub[0], last = (bytes16){0} + (uint8_t)sub[m - 1];
  size_t wasted = 0;
  for (; end - p >= 16; p += 16) {
    bytes16 hit = (bytes16)((load(p) == first) & (load(p + m - 1) == last));
    uint64_t half[2];
    memcpy(half, &hit, sizeof half);
    if ((half[0] | half[1]) == 0) continue;
    for (int k = 0; k < 16; k++)
      if (hit[k]) {
        if (memcmp(p + k, sub, m) == 0) return p + k;
        wasted += m;
      }
    if (wasted > 4096 + 4 * (size_t)(p - text)) return memmem(p, n - (size_t)(p - text), sub, m);
  }
  for (; p < end; p++)
    if (*p == *sub && memcmp(p, sub, m) == 0) return p;
  return NULL;
}

/* Where the first [sub] (not empty) starts at or after [from] (0 to the length of [s]), or -1. */
intnat lfm_text_find(value s, intnat from, value sub) {
  const char *text = String_val(s);
  const char *at = search(text + from, caml_string_length(s) - (size_t)from, String_val(sub),
                          caml_string_length(sub));
  return at == NULL ? -1 : at - text;
}

value lfm_text_find_byte(value s, value from, value sub) {
  return Val_long(lfm_text_find(s, Long_val(from), sub));
}

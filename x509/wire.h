#ifndef ANYDB_X509_WIRE_H
#define ANYDB_X509_WIRE_H
#include "../crypto/native/hio_crypto.h"
#include <limits.h>
#include <stdlib.h>
typedef struct {
  u8 *p;
  size_t n, cap;
  int bad, fixed;
} Buf;
typedef struct {
  const u8 *p;
  size_t n;
  int bad;
} View;
static inline View view(const void *p, size_t n) { return (View){p, n, 0}; }
static inline int done(View v) { return !v.bad && !v.n; }
static inline View take(View *v, size_t n) {
  if (v->bad || n > v->n) {
    v->bad = 1;
    return (View){0, 0, 1};
  }
  View result = view(v->p, n);
  if (n)
    v->p += n;
  v->n -= n;
  return result;
}
static inline u32 num(View *v, int width) {
  View b = take(v, width);
  u32 x = 0;
  for (size_t i = 0; i < b.n; i++)
    x = (x << 8) | b.p[i];
  return x;
}
static inline View vec(View *v, int width) {
  size_t n = num(v, width);
  return take(v, n);
}
static inline int same(View v, const void *p, size_t n) {
  return !v.bad && v.n == n && (!n || !memcmp(v.p, p, n));
}
static inline void clear_buf(Buf *b) {
  if (b->p && !b->fixed) {
    hio_wipe(b->p, b->cap);
    free(b->p);
  }
  *b = (Buf){0};
}
static inline void consume(Buf *b, size_t n) {
  if (n > b->n) {
    b->bad = 1;
    return;
  }
  b->n -= n;
  if (b->n)
    memmove(b->p, b->p + n, b->n);
}
static inline void append(Buf *b, const void *p, size_t n) {
  if (b->bad || !n)
    return;
  if (b->n > 1048576 || n > 1048576 - b->n || !p) {
    b->bad = 1;
    return;
  }
  if (b->n + n > b->cap) {
    if (b->fixed) {
      b->bad = 1;
      return;
    }
    size_t cap = b->cap ? b->cap : 256;
    while (cap < b->n + n)
      cap *= 2;
    u8 *next = malloc(cap);
    if (!next) {
      b->bad = 1;
      return;
    }
    if (b->n)
      memcpy(next, b->p, b->n);
    if (b->p && !b->fixed) {
      hio_wipe(b->p, b->cap);
      free(b->p);
    }
    b->p = next;
    b->cap = cap;
  }
  memcpy(b->p + b->n, p, n);
  b->n += n;
}
static inline void put(Buf *b, u32 x, int width) {
  u8 t[4];
  hio_put32(t, x);
  append(b, t + 4 - width, width);
}
static inline size_t begin(Buf *b, int width) {
  size_t pos = b->n;
  put(b, 0, width);
  return pos;
}
static inline void end(Buf *b, size_t pos, int width) {
  if (b->bad || pos + width > b->n)
    return;
  size_t n = b->n - pos - width;
  if (n >= ((size_t)1 << (8 * width))) {
    b->bad = 1;
    return;
  }
  for (int i = width - 1; i >= 0; i--) {
    b->p[pos + i] = n;
    n >>= 8;
  }
}
#define LIT(b, s) append(b, s, sizeof(s) - 1)
#endif

#ifndef ANYDB_TLS_DER_H
#define ANYDB_TLS_DER_H
#include "engine.h"
static void tlv(Buf *b, int tag, const void *p, size_t n) {
  put(b, tag, 1);
  if (n < 128)
    put(b, n, 1);
  else if (n <= 255)
    put(b, 0x8100 | n, 2);
  else if (n <= 65535)
    put(b, 0x820000 | n, 3);
  else
    b->bad = 1;
  append(b, p, n);
}
static void wrap(Buf *b, int tag) {
  Buf tmp = *b;
  *b = (Buf){0};
  if (tmp.bad)
    b->bad = 1;
  else
    tlv(b, tag, tmp.p, tmp.n);
  clear_buf(&tmp);
}
static void integer(Buf *b, const u8 *a, size_t n) {
  while (n > 1 && !*a) {
    n--;
    a++;
  }
  put(b, 2, 1);
  put(b, n + (*a >> 7), 1);
  if (*a & 128)
    put(b, 0, 1);
  append(b, a, n);
}
#endif

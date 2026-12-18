// Linked only by test programs which request a self-signed certificate.
#include <moonbit.h>
#include "der.h"
#include "../x509/trust/platform.h"
#include <stdio.h>
#include <sys/stat.h>
#include <time.h>
#ifndef _WIN32
#include <fcntl.h>
#include <unistd.h>
#endif
#include "../x509/encoding.h"
static int save(const char *path, const char *kind, Buf *der) {
  if (der->bad)
    return 0;
#ifdef _WIN32
  FILE *f = fopen(path, "wb");
#else
  int fd = open(path, O_WRONLY | O_NOFOLLOW | O_CREAT | O_TRUNC, 0600);
  if (fd < 0)
    return 0;
  if (fchmod(fd, 0600)) {
    close(fd);
    return 0;
  }
  FILE *f = fdopen(fd, "wb");
  if (!f) {
    close(fd);
    return 0;
  }
#endif
  if (!f)
    return 0;
  fprintf(f, "-----BEGIN %s-----\n", kind);
  for (size_t i = 0; i < der->n; i += 3) {
    u32 a = (u32)der->p[i] << 16;
    if (i + 1 < der->n)
      a |= der->p[i + 1] << 8;
    if (i + 2 < der->n)
      a |= der->p[i + 2];
    for (int j = 0; j < 4; j++)
      fputc(i + j > der->n ? '=' : alphabet[(a >> (18 - 6 * j)) & 63], f);
    if ((i + 3) % 48 == 0 || i + 3 >= der->n)
      fputc('\n', f);
  }
  fprintf(f, "-----END %s-----\n", kind);
  int ok = !ferror(f);
  return fclose(f) == 0 && ok;
}
static void join(Buf *b, Buf *a) {
  if (a->bad)
    b->bad = 1;
  else
    append(b, a->p, a->n);
  clear_buf(a);
}
static void dn(Buf *b, const char *name) {
  Buf tmp = {0};
  LIT(&tmp, "\x06\x03\x55\x04\x03");
  tlv(&tmp, 12, name, strlen(name));
  wrap(&tmp, 48);
  wrap(&tmp, 49);
  wrap(&tmp, 48);
  join(b, &tmp);
}
static void utctime(Buf *b, time_t t) {
  struct tm utc;
  if (!hio_utc(&utc, t)) {
    b->bad = 1;
    return;
  }
  char str[16];
  if (strftime(str, sizeof str, "%y%m%d%H%M%SZ", &utc) != 13)
    b->bad = 1;
  else
    tlv(b, 23, str, 13);
}
MOONBIT_FFI_EXPORT int tls13_cert(const char *cert, const char *key, const char *name) {
  u8 raw[32], pk[65], serial[16], digest[32];
  Buf t = {0}, b = {0}, priv = {0}, sig = {0};
  int ok = 0;
  if (!hio_random(serial, 16) || !hio_random(raw, 32) || !hio_p256_pub(pk, raw))
    goto finish;
  LIT(&priv, "\x02\x01\x01");
  tlv(&priv, 4, raw, 32);
  LIT(&priv, "\xa0\x0a\x06\x08\x2a\x86\x48\xce\x3d\x03\x01\x07\xa1\x44\x03\x42\x00");
  append(&priv, pk, 65);
  wrap(&priv, 48);
  LIT(&t, "\xa0\x03\x02\x01\x02");
  integer(&t, serial, 16);
  append(&t, es256, sizeof es256 - 1);
  dn(&t, name);
  time_t now = time(NULL);
  utctime(&b, now - 3600);
  utctime(&b, now + 86400 * 30);
  wrap(&b, 48);
  join(&t, &b);
  dn(&t, name);
  tlv(&b, 48, alg, sizeof alg - 1);
  LIT(&b, "\x03\x42\x00");
  append(&b, pk, 65);
  wrap(&b, 48);
  join(&t, &b);
  tlv(&b, 0x82, name, strlen(name));
  LIT(&b, "\x87\x04\x7f\x00\x00\x01");
  wrap(&b, 48);
  wrap(&b, 4);
  Buf exts = {0};
  LIT(&exts, "\x06\x03\x55\x1d\x11");
  join(&exts, &b);
  wrap(&exts, 48);
  LIT(&exts,
      "\x30\x13\x06\x03\x55\x1d\x25\x04\x0c\x30\x0a\x06\x08\x2b\x06\x01\x05\x05\x07\x03\x01");
  wrap(&exts, 48);
  wrap(&exts, 0xa3);
  join(&t, &exts);
  wrap(&t, 48);
  if (t.bad)
    goto finish;
  hio_sha(t.p, t.n, digest);
  if (!hio_sign_der(&sig, raw, digest))
    goto finish;
  append(&t, es256, sizeof es256 - 1);
  put(&b, 0, 1);
  join(&b, &sig);
  wrap(&b, 3);
  join(&t, &b);
  wrap(&t, 48);
  ok = save(key, "EC PRIVATE KEY", &priv) && save(cert, "CERTIFICATE", &t);
finish:
  hio_wipe(raw, 32);
  clear_buf(&t);
  clear_buf(&b);
  clear_buf(&priv);
  clear_buf(&sig);
  return ok;
}

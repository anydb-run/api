#ifndef ANYDB_X509_ENCODING_H
#define ANYDB_X509_ENCODING_H
#include "wire.h"
#include <stdio.h>
static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static char *readfile(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f)
    return NULL;
  if (fseek(f, 0, SEEK_END)) {
    fclose(f);
    return NULL;
  }
  long n = ftell(f);
  rewind(f);
  char *data = NULL;
  if (n > 0 && n < 1048576) {
    data = malloc(n + 1);
    if (data) {
      if (fread(data, 1, n, f) != (size_t)n) {
        free(data);
        data = NULL;
      } else
        data[n] = 0;
    }
  }
  fclose(f);
  return data;
}
static const char *pem(const char *text, const char *kind, Buf *out) {
  char label[64];
  snprintf(label, sizeof label, "-----BEGIN %s-----", kind);
  const char *p = strstr(text, label);
  if (!p)
    return NULL;
  p += strlen(label);
  unsigned acc = 0, bits = 0;
  for (; *p && *p != '-'; p++) {
    if (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n' || *p == '=')
      continue;
    const char *q = strchr(alphabet, *p);
    if (!q)
      return NULL;
    acc = (acc << 6) | (unsigned)(q - alphabet);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      put(out, acc >> bits, 1);
    }
  }
  snprintf(label, sizeof label, "-----END %s-----", kind);
  return !out->bad && out->n && !strncmp(p, label, strlen(label)) ? p + strlen(label) : NULL;
}
static View der(View *v, int tag) {
  int type = num(v, 1);
  u32 n = num(v, 1);
  if ((tag >= 0 && type != tag) || n > 131 || n == 128)
    v->bad = 1;
  if (n > 128 && !v->bad) {
    unsigned bytes = n - 128;
    n = num(v, bytes);
    if (n < 128 || (bytes > 1 && n < (1u << (8 * (bytes - 1)))))
      v->bad = 1;
  }
  return take(v, n);
}
static const u8 alg[] =
    "\x06\x07\x2a\x86\x48\xce\x3d\x02\x01\x06\x08\x2a\x86\x48\xce\x3d\x03\x01\x07";
static const u8 es256[] = "\x30\x0a\x06\x08\x2a\x86\x48\xce\x3d\x04\x03\x02";

#endif

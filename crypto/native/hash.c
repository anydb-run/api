#include "hio_crypto.h"
#include <stdlib.h>
#ifdef _WIN32
#include <windows.h>
#elif defined(__linux__)
#include <errno.h>
#include <sys/random.h>
#endif
int hio_random(u8 *out, size_t n) {
#ifdef _WIN32
  typedef LONG(WINAPI * Gen)(void *, u8 *, ULONG, ULONG);
  HMODULE lib = LoadLibraryExW(L"bcrypt.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!lib)
    return 0;
  Gen gen = (Gen)(void *)GetProcAddress(lib, "BCryptGenRandom");
  int ok = gen && n <= 0xffffffffu && gen(NULL, out, (ULONG)n, 2) == 0;
  FreeLibrary(lib);
  return ok;
#elif defined(__linux__)
  while (n) {
    ssize_t k = getrandom(out, n, 0);
    if (k < 0 && errno == EINTR)
      continue;
    if (k <= 0)
      return 0;
    out += k;
    n -= (size_t)k;
  }
  return 1;
#else
  arc4random_buf(out, n);
  return 1;
#endif
}

int32_t hio_random_bytes(uint8_t *out, int32_t len) {
  if (len < 0) return -1;
  if (len == 0) return 0;
  return hio_random(out, (size_t)len) ? 0 : -1;
}
static u32 rot(u32 a, unsigned n) { return (a >> n) | (a << (32 - n)); }
static void compress(HioHash *h, const u8 *p) {
  static const u32 k[64] = {0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
                            0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
                            0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
                            0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
                            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
                            0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
                            0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
                            0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
                            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
                            0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
                            0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
  u32 w[64], a = h->s[0], b = h->s[1], c = h->s[2], d = h->s[3], e = h->s[4], f = h->s[5],
             g = h->s[6], v = h->s[7];
  for (int i = 0; i < 16; i++)
    w[i] = hio_be32(p + 4 * i);
  for (int i = 16; i < 64; i++) {
    u32 x = w[i - 15], y = w[i - 2];
    w[i] = w[i - 16] + w[i - 7] + (rot(x, 7) ^ rot(x, 18) ^ (x >> 3)) +
           (rot(y, 17) ^ rot(y, 19) ^ (y >> 10));
  }
  for (int i = 0; i < 64; i++) {
    u32 t = v + (rot(e, 6) ^ rot(e, 11) ^ rot(e, 25)) + ((e & f) ^ (~e & g)) + k[i] + w[i];
    u32 r = (rot(a, 2) ^ rot(a, 13) ^ rot(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    v = g;
    g = f;
    f = e;
    e = d + t;
    d = c;
    c = b;
    b = a;
    a = t + r;
  }
  h->s[0] += a;
  h->s[1] += b;
  h->s[2] += c;
  h->s[3] += d;
  h->s[4] += e;
  h->s[5] += f;
  h->s[6] += g;
  h->s[7] += v;
  hio_wipe(w, sizeof w);
}
void hio_hash_init(HioHash *h) {
  *h = (HioHash){{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c,
                  0x1f83d9ab, 0x5be0cd19},
                 0,
                 {0}};
}
void hio_hash_add(HioHash *h, const void *data, size_t n) {
  const u8 *p = data;
  while (n) {
    size_t off = h->n % 64, m = 64 - off;
    if (m > n)
      m = n;
    memcpy(h->buf + off, p, m);
    h->n += m;
    p += m;
    n -= m;
    if (off + m == 64)
      compress(h, h->buf);
  }
}
void hio_hash_sum(const HioHash *h, u8 *out) {
  HioHash x = *h;
  u8 pad[72] = {128};
  size_t n = 64 - ((h->n + 8) % 64);
  hio_put64(pad + n, h->n * 8);
  hio_hash_add(&x, pad, n + 8);
  for (int i = 0; i < 8; i++)
    hio_put32(out + 4 * i, x.s[i]);
  hio_wipe(&x, sizeof x);
}
void hio_sha(const void *d, size_t n, u8 *out) {
  HioHash h;
  hio_hash_init(&h);
  hio_hash_add(&h, d, n);
  hio_hash_sum(&h, out);
  hio_wipe(&h, sizeof h);
}
void hio_mac(const u8 *key, const void *d, size_t n, u8 *out) {
  u8 pad[64] = {0}, inner[32];
  memcpy(pad, key, 32);
  HioHash h;
  for (int i = 0; i < 64; i++)
    pad[i] ^= 0x36;
  hio_hash_init(&h);
  hio_hash_add(&h, pad, 64);
  hio_hash_add(&h, d, n);
  hio_hash_sum(&h, inner);
  for (int i = 0; i < 64; i++)
    pad[i] ^= 0x36 ^ 0x5c;
  hio_hash_init(&h);
  hio_hash_add(&h, pad, 64);
  hio_hash_add(&h, inner, 32);
  hio_hash_sum(&h, out);
  hio_wipe(&h, sizeof h);
  hio_wipe(pad, 64);
  hio_wipe(inner, 32);
}
// TLS 1.3 labels here expand to at most one SHA-256 block.
void hio_label(const u8 *key, const char *label, const u8 *hash, u8 *out, size_t n) {
  u8 b[96] = {0}, tmp[32];
  size_t len = strlen(label);
  if (n > 32 || len > 48)
    abort();
  b[1] = (u8)n;
  b[2] = 6 + len;
  memcpy(b + 3, "tls13 ", 6);
  memcpy(b + 9, label, len);
  size_t at = 9 + len;
  b[at++] = hash ? 32 : 0;
  if (hash) {
    memcpy(b + at, hash, 32);
    at += 32;
  }
  b[at++] = 1;
  hio_mac(key, b, at, tmp);
  memcpy(out, tmp, n);
  hio_wipe(tmp, 32);
}

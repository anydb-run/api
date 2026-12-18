// Verification only. RSA with odd public exponent, 2048/3072/4096 bits.
// No private exponent, padding creation or private-key parsing in this module.
static int compare_words(const u32 *a, const u32 *b, int n) {
  for (int i = n - 1; i >= 0; i--)
    if (a[i] != b[i])
      return a[i] > b[i] ? 1 : -1;
  return 0;
}
static void rsa_multiply(u32 *out, const u32 *a, const u32 *b, const u32 *mod, int n, u32 inv) {
  u32 v[258] = {0};
  for (int i = 0; i < n; i++) {
    u64 c = 0;
    for (int j = 0; j < n; j++) {
      c += (u64)a[i] * b[j] + v[i + j];
      v[i + j] = (u32)c;
      c >>= 32;
    }
    v[i + n] = c;
  }
  for (int i = 0; i < n; i++) {
    u32 m = v[i] * inv;
    u64 c = 0;
    for (int j = 0; j < n; j++) {
      c += (u64)m * mod[j] + v[i + j];
      v[i + j] = (u32)c;
      c >>= 32;
    }
    for (int j = i + n; c; j++) {
      c += v[j];
      v[j] = (u32)c;
      c >>= 32;
    }
  }
  memcpy(out, v + n, n * 4);
  if (v[2 * n] || compare_words(out, mod, n) >= 0) {
    u64 borrow = 0;
    for (int j = 0; j < n; j++) {
      u64 r = (u64)out[j] - mod[j] - borrow;
      out[j] = r;
      borrow = r >> 63;
    }
  }
}
static int rsa_verify(const u8 *mod, size_t size, u32 exponent, View signature, const u8 *hash,
                      unsigned digest_size, int pss) {
  if (exponent < 3 || !(exponent & 1) || (size != 256 && size != 384 && size != 512) ||
      signature.n != size || !(mod[0] & 128) || !(mod[size - 1] & 1))
    return 0;
  int n = (int)size / 4;
  u32 m[128], x[128], a[128];
  for (int i = 0; i < n; i++) {
    m[i] = hio_be32(mod + size - 4 * i - 4);
    x[i] = hio_be32(signature.p + size - 4 * i - 4);
  }
  if (compare_words(x, m, n) >= 0)
    return 0;
  u32 inv = 1;
  for (int i = 0; i < 5; i++)
    inv *= 2 - m[0] * inv;
  memcpy(a, x, size);
  for (int i = 0; i < 32 * n; i++) {
    u32 c = 0;
    for (int j = 0; j < n; j++) {
      u32 top = a[j] >> 31;
      a[j] = (a[j] << 1) | c;
      c = top;
    }
    if (c || compare_words(a, m, n) >= 0) {
      u64 borrow = 0;
      for (int j = 0; j < n; j++) {
        u64 r = (u64)a[j] - m[j] - borrow;
        a[j] = r;
        borrow = r >> 63;
      }
    }
  }
  u32 base[128];
  memcpy(base, a, size);
  u32 bit = 1u << 31;
  while (!(exponent & bit))
    bit >>= 1;
  for (bit >>= 1; bit; bit >>= 1) {
    rsa_multiply(a, a, a, m, n, -inv);
    if (exponent & bit)
      rsa_multiply(a, a, base, m, n, -inv);
  }
  u32 one[128] = {1};
  rsa_multiply(a, a, one, m, n, -inv);
  u8 em[512];
  for (int i = 0; i < n; i++)
    hio_put32(em + size - 4 * i - 4, a[i]);
  if (!pss) {
    u8 digest_info[] =
        "\x30\x31\x30\x0d\x06\x09\x60\x86\x48\x01\x65\x03\x04\x02\x01\x05\x00\x04\x20";
    size_t sep = size - 20 - digest_size;
    digest_info[1] = 17 + digest_size;
    digest_info[14] = digest_size == 32 ? 1 : digest_size == 48 ? 2 : 3;
    digest_info[18] = digest_size;
    if (em[0] || em[1] != 1 || em[sep])
      return 0;
    for (size_t i = 2; i < sep; i++)
      if (em[i] != 255)
        return 0;
    return !memcmp(em + sep + 1, digest_info, 19) &&
           hio_equal(em + size - digest_size, hash, digest_size);
  }
  unsigned d = digest_size;
  if ((d != 32 && d != 48 && d != 64) || em[size - 1] != 0xbc || em[0] & 128)
    return 0;
  u8 seed[68], digest[64], msg[136] = {0};
  size_t len = size - 1 - d;
  memcpy(seed, em + len, d);
  for (size_t i = 0; i < len; i += d) {
    hio_put32(seed + d, i / d);
    digest_bytes(d, seed, d + 4, digest);
    for (size_t j = 0; j < d && j + i < len; j++)
      em[i + j] ^= digest[j];
  }
  em[0] &= 127;
  for (size_t i = 0; i < len - d - 1; i++)
    if (em[i])
      return 0;
  if (em[len - d - 1] != 1)
    return 0;
  memcpy(msg + 8, hash, d);
  memcpy(msg + 8 + d, em + len - d, d);
  digest_bytes(d, msg, 8 + 2 * d, digest);
  return hio_equal(digest, seed, d);
}
// Accept only explicit SHA-2, MGF1 with the same hash and a digest-sized salt.
static int pss_size(View params) {
  View seq = der(&params, 48), hash = der(&seq, 0xa0), mask = der(&seq, 0xa1),
       salt = der(&seq, 0xa2);
  View mgf = der(&mask, 48), id = der(&mgf, 6);
  if (!done(params) || !done(seq) || !done(mask) ||
      !same(id, "\x2a\x86\x48\x86\xf7\x0d\x01\x01\x08", 9) || !same(hash, mgf.p, mgf.n))
    return 0;
  View alg = der(&hash, 48), oid = der(&alg, 6);
  if (!done(hash) || (!done(alg) && !same(alg, "\x05\x00", 2)) || oid.n != 9 ||
      memcmp(oid.p, "\x60\x86\x48\x01\x65\x03\x04\x02", 8) || oid.p[8] < 1 || oid.p[8] > 3)
    return 0;
  int d = 16 + 16 * oid.p[8];
  View n = der(&salt, 2);
  return done(salt) && n.n == 1 && n.p[0] == d ? d : 0;
}

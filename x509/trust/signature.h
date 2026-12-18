#include "../sha512.h"
#include "rsa.h"
int hio_p384_verify(const u8 *, const u8 *, const u8 *);
int hio_p521_verify(const u8 *, const u8 *, const u8 *);
static int verify_ec(View sig, const PeerKey *pk, const u8 *hash, size_t n) {
  unsigned width = (pk->size - 1) / 2;
  if (width != 32 && width != 48 && width != 66)
    return 0;
  View seq = der(&sig, 48);
  u8 raw[132] = {0}, z[66] = {0};
  for (unsigned i = 0; i < 2; i++) {
    View x = der(&seq, 2);
    if (!x.n || (x.p[0] & 128))
      return 0;
    if (x.n > 1 && x.p[0] == 0) {
      if (!(x.p[1] & 128))
        return 0;
      take(&x, 1);
    }
    if (x.n > width)
      return 0;
    memcpy(raw + width * (i + 1) - x.n, x.p, x.n);
  }
  if (!done(seq) || !done(sig))
    return 0;
  if (n > width)
    n = width;
  memcpy(z + width - n, hash, n);
  if (width == 32)
    return hio_p256_verify(raw, pk->bytes, z);
  if (width == 48)
    return hio_p384_verify(raw, pk->bytes, z);
  return hio_p521_verify(raw, pk->bytes, z);
}
typedef struct {
  unsigned scheme, width, digest;
} Signature;
// TLS 1.3 CertificateVerify schemes. RSA here is rsa_pss_rsae only.
static const Signature *signature(unsigned scheme) {
  static const Signature all[] = {{0x403, 65, 32}, {0x503, 97, 48}, {0x603, 133, 64},
                                  {0x804, 0, 32},  {0x805, 0, 48},  {0x806, 0, 64}};
  for (unsigned i = 0; i < sizeof all / sizeof *all; i++)
    if (all[i].scheme == scheme)
      return all + i;
  return NULL;
}
int hio_signature_hash(unsigned scheme, View message, u8 *hash) {
  const Signature *s = signature(scheme);
  if (!s || message.bad)
    return 0;
  digest_bytes(s->digest, message.p, message.n, hash);
  return 1;
}
int hio_peer_signature(const PeerKey *key, unsigned scheme, View sig, const u8 *hash) {
  const Signature *s = signature(scheme);
  if (!s || sig.bad)
    return 0;
  if (s->width)
    return key->size == s->width && verify_ec(sig, key, hash, s->digest);
  return rsa_verify(key->bytes, key->size, key->exponent, sig, hash, s->digest, 1);
}
static int issued_by(const Cert *child, const Cert *parent) {
  if (!same(child->issuer, parent->subject.p, parent->subject.n))
    return 0;
  View alg = child->algorithm, oid = der(&alg, 6);
  int ec = oid.n == 8 && !memcmp(oid.p, "\x2a\x86\x48\xce\x3d\x04\x03", 7) && done(alg);
  int rsa = oid.n == 9 && !memcmp(oid.p, "\x2a\x86\x48\x86\xf7\x0d\x01\x01", 8) &&
            (!alg.n || same(alg, "\x05\x00", 2));
  if (same(oid, "\x2a\x86\x48\x86\xf7\x0d\x01\x01\x0a", 9)) {
    int d = pss_size(alg);
    if (!d)
      return 0;
    u8 digest[64];
    digest_bytes(d, child->tbs.p, child->tbs.n, digest);
    return rsa_verify(parent->key.bytes, parent->key.size, parent->key.exponent, child->signature,
                      digest, d, 1);
  }
  if (!ec && !rsa)
    return 0;
  int id = ec ? oid.p[7] - 2 : oid.p[8] - 11;
  if (id < 0 || id > 2)
    return 0;
  unsigned n = 32 + 16 * id;
  u8 hash[64];
  digest_bytes(n, child->tbs.p, child->tbs.n, hash);
  const PeerKey *key = &parent->key;
  if (ec)
    return verify_ec(child->signature, key, hash, n);
  return rsa_verify(key->bytes, key->size, key->exponent, child->signature, hash, n, 0);
}

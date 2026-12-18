#include "../x509.h"
#include "platform.h"
#include "validity.h"
// Bounded, leaf-first verifier for explicit PEM bundles and Linux system roots.
// Reject unsupported critical extensions and constrained issuers that cannot
// be evaluated here. Trust anchors are always taken from the local store.
typedef struct {
  View raw, tbs, issuer, subject, extensions, signature, algorithm;
  int64_t not_before, not_after;
  PeerKey key;
} Cert;
static int parse_cert(View raw, Cert *c) {
  *c = (Cert){.raw = raw};
  View outer = der(&raw, 48), body = outer, t = der(&outer, 48);
  if (!done(raw) || !t.n)
    return 0;
  c->tbs = view(body.p, body.n - outer.n);
  if (*t.p == 0xa0)
    der(&t, 0xa0);
  der(&t, 2);
  c->algorithm = der(&t, 48);
  c->issuer = der(&t, 48);
  if (!validity(der(&t, 48), &c->not_before, &c->not_after))
    return 0;
  c->subject = der(&t, 48);
  View spki = der(&t, 48), algo = der(&spki, 48), key = der(&spki, 3);
  if (!done(spki) || num(&key, 1) != 0 || !key.n)
    return 0;
  if (same(algo, alg, sizeof alg - 1) && key.n == 65 && key.p[0] == 4) {
    c->key.size = 65;
    memcpy(c->key.bytes, key.p, 65);
  } else if ((same(algo, "\x06\x07\x2a\x86\x48\xce\x3d\x02\x01\x06\x05\x2b\x81\x04\x00\x22", 16) &&
              key.n == 97) ||
             (same(algo, "\x06\x07\x2a\x86\x48\xce\x3d\x02\x01\x06\x05\x2b\x81\x04\x00\x23", 16) &&
              key.n == 133)) {
    if (key.p[0] != 4)
      return 0;
    c->key.size = key.n;
    memcpy(c->key.bytes, key.p, key.n);
  } else if (same(algo, "\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00", 13)) {
    View fields = der(&key, 48), mod = der(&fields, 2), exponent = der(&fields, 2);
    if (!done(key) || !done(fields) || !exponent.n || exponent.n > 4 || exponent.p[0] & 128 ||
        num(&mod, 1) || !mod.n || !(mod.p[0] & 128) ||
        (mod.n != 256 && mod.n != 384 && mod.n != 512))
      return 0;
    c->key.exponent = num(&exponent, exponent.n);
    if (c->key.exponent < 3 || !(c->key.exponent & 1))
      return 0;
    c->key.size = mod.n;
    memcpy(c->key.bytes, mod.p, mod.n);
  } else
    return 0;
  if (t.n) {
    View ex = der(&t, 0xa3);
    c->extensions = der(&ex, 48);
    if (!done(ex))
      return 0;
  }
  View signature_alg = der(&outer, 48);
  c->signature = der(&outer, 3);
  return done(t) && done(outer) && same(signature_alg, c->algorithm.p, c->algorithm.n) &&
         num(&c->signature, 1) == 0 && c->signature.n;
}
int hio_cert_info(View raw, PeerKey *out, int64_t *not_before, int64_t *not_after) {
  Cert cert;
  if (!parse_cert(raw, &cert))
    return 0;
  *out = cert.key;
  *not_before = cert.not_before;
  *not_after = cert.not_after;
  return 1;
}

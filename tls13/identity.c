#include "../x509/encoding.h"
#include "der.h"
int hio_sign_der(Buf *out, const u8 *sk, const u8 *hash) {
  u8 sig[64];
  if (!hio_p256_sign(sig, sk, hash))
    return 0;
  integer(out, sig, 32);
  integer(out, sig + 32, 32);
  wrap(out, 48);
  return !out->bad;
}
void hio_identity_free(Identity *id) {
  if (id) {
    clear_buf(&id->chain);
    hio_wipe(id, sizeof *id);
    free(id);
  }
}
Identity *hio_identity_pem(const char *c, const char *k) {
  Buf leaf = {0}, priv = {0};
  PeerKey parsed;
  u8 check[65];
  Identity *id = NULL;
  int64_t start, end;
  const char *rest = pem(c, "CERTIFICATE", &leaf);
  if (!rest || !hio_cert_info(view(leaf.p, leaf.n), &parsed, &start, &end) || parsed.size != 65)
    goto fail;
  int p8 = strstr(k, "-----BEGIN PRIVATE KEY-----") != NULL;
  if (!pem(k, p8 ? "PRIVATE KEY" : "EC PRIVATE KEY", &priv))
    goto fail;
  View tmp = view(priv.p, priv.n), v = der(&tmp, 48);
  der(&v, 2);
  if (p8) {
    if (!same(der(&v, 48), alg, sizeof alg - 1))
      goto fail;
    tmp = der(&v, 4);
    v = der(&tmp, 48);
    der(&v, 2);
  }
  View secret = der(&v, 4);
  if (secret.n != 32 || !hio_p256_pub(check, secret.p) || !hio_equal(parsed.bytes, check, 65))
    goto fail;
  id = calloc(1, sizeof *id);
  if (!id)
    goto fail;
  id->not_before = start;
  id->not_after = end;
  memcpy(id->key, secret.p, 32);
  do {
    put(&id->chain, leaf.n, 3);
    append(&id->chain, leaf.p, leaf.n);
    put(&id->chain, 0, 2);
    clear_buf(&leaf);
    if (!strstr(rest, "-----BEGIN CERTIFICATE"))
      break;
    rest = pem(rest, "CERTIFICATE", &leaf);
    if (!rest || !hio_cert_info(view(leaf.p, leaf.n), &parsed, &start, &end)) {
      id->chain.bad = 1;
      break;
    }
    if (start > id->not_before)
      id->not_before = start;
    if (end < id->not_after)
      id->not_after = end;
  } while (!id->chain.bad && id->chain.n <= 60000);
  if (id->chain.bad || id->chain.n > 60000) {
    hio_identity_free(id);
    id = NULL;
  }
fail:
  clear_buf(&leaf);
  clear_buf(&priv);
  return id;
}

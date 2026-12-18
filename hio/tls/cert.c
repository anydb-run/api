#include <moonbit.h>
#include "../../crypto/native/hio_crypto.h"

// Keep a digest in the worker cache, never another copy of the PEM key.
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_pem_digest(const u8 *chain, int cn, const u8 *key, int kn) {
  moonbit_bytes_t out = moonbit_make_bytes(32, 0);
  HioHash hash;
  u8 lengths[8];
  hio_put32(lengths, cn);
  hio_put32(lengths + 4, kn);
  hio_hash_init(&hash);
  hio_hash_add(&hash, lengths, sizeof lengths);
  hio_hash_add(&hash, chain, cn);
  hio_hash_add(&hash, key, kn);
  hio_hash_sum(&hash, out);
  hio_wipe(&hash, sizeof hash);
  return out;
}

MOONBIT_FFI_EXPORT int hio_cert_advance(int span) {
  u32 random;
  return hio_random((u8 *)&random, sizeof random) ? (int)(((u64)random * span) >> 32) : 0;
}

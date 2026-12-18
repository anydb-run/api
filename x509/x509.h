#ifndef ANYDB_X509_H
#define ANYDB_X509_H
#include "wire.h"
typedef struct {
  u8 bytes[512];
  unsigned size;
  u32 exponent;
} PeerKey;
typedef struct TrustStore TrustStore;
TrustStore *hio_retain_trust(void *handle);
void hio_release_trust(TrustStore *);
int hio_verify_chain(View list, const char *host, const TrustStore *, int verify, PeerKey *pk);
int hio_signature_hash(unsigned scheme, View message, u8 *hash);
int hio_peer_signature(const PeerKey *, unsigned scheme, View sig, const u8 *hash);
// Parse metadata only. Both validity bounds are inclusive UTC Unix seconds.
int hio_cert_info(View raw, PeerKey *out, int64_t *not_before, int64_t *not_after);
// Match the leaf SAN only. The caller owns validity and trust policy.
int hio_cert_matches_name(View raw, const char *host);
#endif

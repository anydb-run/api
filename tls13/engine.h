#ifndef ANYDB_TLS_ENGINE_H
#define ANYDB_TLS_ENGINE_H
#include "../x509/x509.h"
typedef struct {
  Buf chain;
  u8 key[32];
  int64_t not_before, not_after;
} Identity;
Identity *hio_identity_pem(const char *cert, const char *key);
// Borrowed only during a synchronous server flight on the owning worker.
Identity *hio_current_identity(void *cache);
int hio_is_dynamic(void *cache);
int hio_normalize_sni(View host, char name[254]);
// Full ClientHello handshake message, including the type and length.
int hio_client_sni(View hello, char name[254]);
void hio_identity_free(Identity *);
int hio_sign_der(Buf *, const u8 sk[32], const u8 hash[32]);
typedef struct {
  u8 secret[32], iv[12];
  HioAes aes;
  u64 seq;
} Traffic;
typedef struct {
  HioHash transcript;
  PeerKey peer_pk;
  u8 secret[32], ephemeral[32];
  Traffic hs_tx, hs_rx, tx, rx;
  int h2, quic, hybrid;
  const char *quic_alpn; // borrowed from the listener during the handshake
  u8 kem_key[2400];
} Handshake;
void hio_next_keys(Traffic *out, const Traffic *old, int quic);
void hio_keys(Traffic *t, const u8 secret[32], int quic);
int hio_server_flight(Handshake *h, Identity *id, View hello, int h2, View params,
                      View *peer_params, Buf *sh, Buf *flight);
int hio_check_finished(Handshake *h, View msg);
void hio_client_hello(Handshake *h, const char *sni, Buf *msg);
int hio_client_step(Handshake *h, int stage, View msg, int verify, const char *host,
                    const TrustStore *ca, Buf *finished);
#endif

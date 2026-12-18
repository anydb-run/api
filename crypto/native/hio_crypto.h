#ifndef HIO_CRYPTO_H
#define HIO_CRYPTO_H
#include <stddef.h>
#include <stdint.h>
#include <string.h>
typedef uint8_t u8;
typedef uint32_t u32;
typedef uint64_t u64;
static inline u32 hio_be32(const u8 *p) {
  return ((u32)p[0] << 24) | ((u32)p[1] << 16) | ((u32)p[2] << 8) | p[3];
}
static inline void hio_put32(u8 *p, u32 v) {
  p[0] = v >> 24;
  p[1] = v >> 16;
  p[2] = v >> 8;
  p[3] = v;
}
static inline void hio_put64(u8 *p, u64 v) {
  hio_put32(p, v >> 32);
  hio_put32(p + 4, v);
}
static inline void hio_wipe(void *p, size_t n) {
  volatile u8 *b = p;
  while (n--)
    *b++ = 0;
}
static inline int hio_equal(const u8 *a, const u8 *b, size_t n) {
  unsigned diff = 0;
  for (size_t i = 0; i < n; i++)
    diff |= a[i] ^ b[i];
  return diff == 0;
}
int hio_random(u8 *, size_t);
typedef struct {
  u32 s[8];
  u64 n;
  u8 buf[64];
} HioHash;
void hio_hash_init(HioHash *);
void hio_hash_add(HioHash *, const void *, size_t);
void hio_hash_sum(const HioHash *, u8 out[32]);
void hio_sha(const void *, size_t, u8 out[32]);
void hio_mac(const u8 key[32], const void *, size_t, u8 out[32]);
void hio_label(const u8 key[32], const char *label, const u8 *hash, u8 *out, size_t n);

typedef struct {
  u8 rk[176];
  u64 h[8];
  int accel;
} HioAes;
void hio_aes_init(HioAes *, const u8 key[16]);
void hio_block(const HioAes *, const u8 in[16], u8 out[16]);
void hio_seal(const HioAes *, const u8 iv[12], const u8 *aad, size_t an, u8 *buf, size_t n);
int hio_open(const HioAes *, const u8 iv[12], const u8 *aad, size_t an, u8 *buf, size_t n);
int hio_accel(void);
int hio_x25519(u8 out[32], const u8 sk[32], const u8 pk[32]);
int hio_p256_pub(u8 out[65], const u8 sk[32]);
int hio_p256_sign(u8 sig[64], const u8 sk[32], const u8 hash[32]);
int hio_p256_verify(const u8 sig[64], const u8 pk[65], const u8 hash[32]);
int hio_kem_keygen(u8 *ek, u8 *dk);
int hio_kem_encap(const u8 *ek, u8 *ct, u8 *ss);
void hio_kem_decap(const u8 *dk, const u8 *ct, u8 *ss);
#endif

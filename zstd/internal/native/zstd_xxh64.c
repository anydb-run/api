#include "zstd_internal.h"

#define XXH_PRIME1 0x9E3779B185EBCA87ULL
#define XXH_PRIME2 0xC2B2AE3D27D4EB4FULL
#define XXH_PRIME3 0x165667B19E3779F9ULL
#define XXH_PRIME4 0x85EBCA77C2B2AE63ULL
#define XXH_PRIME5 0x27D4EB2F165667C5ULL

static inline uint64_t xxh_round(uint64_t acc, uint64_t input) {
  acc += input * XXH_PRIME2;
  acc = zstd_rotl64(acc, 31);
  return acc * XXH_PRIME1;
}

static inline uint64_t xxh_merge_round(uint64_t acc, uint64_t val) {
  acc ^= xxh_round(0, val);
  return acc * XXH_PRIME1 + XXH_PRIME4;
}

static inline uint64_t xxh_avalanche(uint64_t h) {
  h ^= h >> 33;
  h *= XXH_PRIME2;
  h ^= h >> 29;
  h *= XXH_PRIME3;
  return h ^ (h >> 32);
}

void zstd_xxh64_init(ZstdXxh64 *s, uint64_t seed) {
  s->lanes[0] = seed + XXH_PRIME1 + XXH_PRIME2;
  s->lanes[1] = seed + XXH_PRIME2;
  s->lanes[2] = seed;
  s->lanes[3] = seed - XXH_PRIME1;
  s->pending_len = 0;
  s->total = 0;
  s->seed = seed;
}

void zstd_xxh64_update(ZstdXxh64 *s, const uint8_t *data, size_t len) {
  if (len == 0) return;
  s->total += (uint64_t)len;
  const uint8_t *p = data;
  size_t rem = len;

  if (s->pending_len > 0) {
    size_t take = 32 - s->pending_len;
    if (take > rem) take = rem;
    memcpy(s->pending + s->pending_len, p, take);
    s->pending_len += take;
    p += take;
    rem -= take;
    if (s->pending_len < 32) return;
    s->lanes[0] = xxh_round(s->lanes[0], zstd_read_le64(s->pending));
    s->lanes[1] = xxh_round(s->lanes[1], zstd_read_le64(s->pending + 8));
    s->lanes[2] = xxh_round(s->lanes[2], zstd_read_le64(s->pending + 16));
    s->lanes[3] = xxh_round(s->lanes[3], zstd_read_le64(s->pending + 24));
    s->pending_len = 0;
  }

  uint64_t v1 = s->lanes[0];
  uint64_t v2 = s->lanes[1];
  uint64_t v3 = s->lanes[2];
  uint64_t v4 = s->lanes[3];
  while (rem >= 32) {
    v1 = xxh_round(v1, zstd_read_le64(p));
    v2 = xxh_round(v2, zstd_read_le64(p + 8));
    v3 = xxh_round(v3, zstd_read_le64(p + 16));
    v4 = xxh_round(v4, zstd_read_le64(p + 24));
    p += 32;
    rem -= 32;
  }
  s->lanes[0] = v1;
  s->lanes[1] = v2;
  s->lanes[2] = v3;
  s->lanes[3] = v4;

  if (rem > 0) {
    memcpy(s->pending, p, rem);
    s->pending_len = rem;
  }
}

static uint64_t xxh_finalize(uint64_t h, const uint8_t *tail, size_t len) {
  size_t pos = 0;
  while (pos + 8 <= len) {
    h ^= xxh_round(0, zstd_read_le64(tail + pos));
    h = zstd_rotl64(h, 27) * XXH_PRIME1 + XXH_PRIME4;
    pos += 8;
  }
  if (pos + 4 <= len) {
    h ^= (uint64_t)zstd_read_le32(tail + pos) * XXH_PRIME1;
    h = zstd_rotl64(h, 23) * XXH_PRIME2 + XXH_PRIME3;
    pos += 4;
  }
  while (pos < len) {
    h ^= (uint64_t)tail[pos] * XXH_PRIME5;
    h = zstd_rotl64(h, 11) * XXH_PRIME1;
    pos++;
  }
  return xxh_avalanche(h);
}

uint64_t zstd_xxh64_digest(const ZstdXxh64 *s) {
  uint64_t h;
  if (s->total >= 32) {
    uint64_t v1 = s->lanes[0], v2 = s->lanes[1], v3 = s->lanes[2], v4 = s->lanes[3];
    h = zstd_rotl64(v1, 1) + zstd_rotl64(v2, 7) + zstd_rotl64(v3, 12) + zstd_rotl64(v4, 18);
    h = xxh_merge_round(h, v1);
    h = xxh_merge_round(h, v2);
    h = xxh_merge_round(h, v3);
    h = xxh_merge_round(h, v4);
  } else {
    h = s->seed + XXH_PRIME5;
  }
  h += s->total;
  return xxh_finalize(h, s->pending, s->pending_len);
}

uint64_t zstd_xxh64_oneshot(const uint8_t *data, size_t len, uint64_t seed) {
  if (len < 32) {
    return xxh_finalize(seed + XXH_PRIME5 + (uint64_t)len, data, len);
  }
  const uint8_t *p = data;
  const uint8_t *end = data + len;
  uint64_t v1 = seed + XXH_PRIME1 + XXH_PRIME2;
  uint64_t v2 = seed + XXH_PRIME2;
  uint64_t v3 = seed;
  uint64_t v4 = seed - XXH_PRIME1;
  do {
    v1 = xxh_round(v1, zstd_read_le64(p));
    v2 = xxh_round(v2, zstd_read_le64(p + 8));
    v3 = xxh_round(v3, zstd_read_le64(p + 16));
    v4 = xxh_round(v4, zstd_read_le64(p + 24));
    p += 32;
  } while (p + 32 <= end);
  uint64_t h = zstd_rotl64(v1, 1) + zstd_rotl64(v2, 7) + zstd_rotl64(v3, 12) + zstd_rotl64(v4, 18);
  h = xxh_merge_round(h, v1);
  h = xxh_merge_round(h, v2);
  h = xxh_merge_round(h, v3);
  h = xxh_merge_round(h, v4);
  h += (uint64_t)len;
  return xxh_finalize(h, p, (size_t)(end - p));
}

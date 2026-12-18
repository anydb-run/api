// SK_REUSEPORT receives data starting at the UDP header. Bounded byte
// accesses keep the parser independent of IP version and alignment.
#include <linux/bpf.h>

static void *(*lookup)(void *, const void *) = (void *)BPF_FUNC_map_lookup_elem;
static long (*select_socket)(struct sk_reuseport_md *, void *, void *,
                             __u64) = (void *)BPF_FUNC_sk_select_reuseport;
static long (*load_bytes)(struct sk_reuseport_md *, __u32, void *,
                          __u32) = (void *)BPF_FUNC_skb_load_bytes;

// The loader replaces these two LD_IMM64 constants with map descriptors.
#define ACTIVE ((void *)0x48494f0000000001ULL)
#define SOCKETS ((void *)0x48494f0000000002ULL)

__attribute__((section("sk_reuseport"), used)) int route(struct sk_reuseport_md *ctx) {
  unsigned char *p = (void *)(long)ctx->data;
  unsigned char *end = (void *)(long)ctx->data_end;
  __u32 slot, zero = 0;
  if (ctx->len < 8 + 11)
    return SK_DROP;
  // GSO may leave only the UDP header in the linear portion of the skb.
  // Keep established short-header traffic on the direct-read fast path.
  unsigned char h[8];
  if (p + 16 <= end)
    __builtin_memcpy(h, p + 8, sizeof h);
  else if (load_bytes(ctx, 8, h, sizeof h))
    return SK_DROP;
  if (!(h[0] & 0x40))
    return SK_DROP;
  int fresh = 0;
  if (h[0] & 0x80) {
    if (h[1] || h[2] || h[3] || h[4] != 1)
      return SK_DROP;
    if ((h[0] & 0x30) == 0) {
      // A client-generated original DCID can have the same length as ours.
      // Only a token-bearing Initial can carry our Retry routing prefix.
      if (ctx->len < 1208 || h[5] < 8 || h[5] > 20)
        return SK_DROP;
      unsigned char scid, len[8];
      unsigned off = 8 + 6 + h[5];
      if (load_bytes(ctx, off, &scid, 1) || scid > 20)
        return SK_DROP;
      if (load_bytes(ctx, off + 1 + scid, len, sizeof len))
        return SK_DROP;
      // QUIC permits a non-minimal varint encoding of zero.
      unsigned n = 1U << (*len >> 6);
      unsigned bits = *len & 63;
#pragma clang loop unroll(full)
      for (int i = 1; i < 8; i++) {
        if (i < n) {
          bits |= len[i];
        }
      }
      fresh = !bits;
    } else if ((h[0] & 0x30) != 0x20) {
      return SK_DROP; // This endpoint does not negotiate 0-RTT.
    }
    if (!fresh && h[5] != 10)
      return SK_DROP;
    slot = ((__u32)h[6] << 8) | h[7];
  } else {
    slot = ((__u32)h[1] << 8) | h[2];
  }
  if (fresh) {
    __u32 *config = lookup(ACTIVE, &zero);
    if (!config)
      return SK_DROP;
    __u32 word = *config, count = word & 0xffff;
    if (!count)
      return SK_DROP;
    slot = (word >> 16) + ctx->hash % count;
  }
  // Never fall through to kernel index selection on a stale/unknown slot.
  return select_socket(ctx, SOCKETS, &slot, 0) == 0 ? SK_PASS : SK_DROP;
}

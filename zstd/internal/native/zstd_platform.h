#ifndef ANYDB_ZSTD_PLATFORM_H
#define ANYDB_ZSTD_PLATFORM_H
#include <stdint.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__) || defined(_M_X64)
#define ZSTD_X64 1
#include <immintrin.h>
#endif

#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
// Keep wide vectors behind the CPUID and OSXSAVE check. The rest of the
// translation unit must remain usable on baseline x64 processors.
#define ZSTD_TARGET(x) __declspec(noinline)
typedef volatile long ZstdAtomic;
static inline int zstd_load(ZstdAtomic *p) {
#if defined(_M_X64)
  long value = *p;
  _ReadWriteBarrier();
  return value;
#else
  return _InterlockedCompareExchange(p, 0, 0);
#endif
}
static inline void zstd_publish(ZstdAtomic *p, int value) {
  _InterlockedExchange(p, value);
}
static inline int zstd_claim(ZstdAtomic *p) {
  return _InterlockedCompareExchange(p, 1, 0) == 0;
}
static inline uint32_t zstd_highbit32(uint32_t x) {
  unsigned long index;
  _BitScanReverse(&index, x | 1U);
  return index;
}
static inline uint32_t zstd_ctz32(uint32_t x) {
  unsigned long index;
  return _BitScanForward(&index, x) ? index : 32;
}
static inline uint32_t zstd_ctz64(uint64_t x) {
  unsigned long index;
  return _BitScanForward64(&index, x) ? index : 64;
}
#else
#define ZSTD_TARGET(x) __attribute__((target(x)))
typedef int ZstdAtomic;
static inline int zstd_load(ZstdAtomic *p) {
  return __atomic_load_n(p, __ATOMIC_ACQUIRE);
}
static inline void zstd_publish(ZstdAtomic *p, int value) {
  __atomic_store_n(p, value, __ATOMIC_RELEASE);
}
static inline int zstd_claim(ZstdAtomic *p) {
  int expected = 0;
  return __atomic_compare_exchange_n(p, &expected, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED);
}
static inline uint32_t zstd_highbit32(uint32_t x) {
  return (uint32_t)(31 - __builtin_clz(x | 1U));
}
static inline uint32_t zstd_ctz32(uint32_t x) {
  return (uint32_t)__builtin_ctz(x);
}
static inline uint32_t zstd_ctz64(uint64_t x) {
  return (uint32_t)__builtin_ctzll(x);
}
#endif

// 0 uninitialized, 1 initializing, 2 published. Only the winner builds
// the immutable entropy table. A normal lookup requires one acquire load.
static inline int zstd_begin_once(ZstdAtomic *state) {
  if (zstd_load(state) == 2) return 0;
  if (zstd_claim(state)) return 1;
  while (zstd_load(state) != 2) {
#if defined(ZSTD_X64)
    _mm_pause();
#endif
  }
  return 0;
}
#endif

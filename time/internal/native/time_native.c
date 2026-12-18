#include <moonbit.h>
#include <stdint.h>

#if !defined(__GNUC__) && !defined(__clang__)
#ifndef __builtin_expect
#define __builtin_expect(x, v) (x)
#endif
#endif

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

static LARGE_INTEGER g_qpc_freq = {0};

static inline uint64_t qpc_freq(void) {
  int64_t f = g_qpc_freq.QuadPart;
  if (__builtin_expect(f == 0, 0)) {
    QueryPerformanceFrequency(&g_qpc_freq);
    f = g_qpc_freq.QuadPart;
  }
  return (uint64_t)f;
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_mono_ns(void) {
  return (int64_t)GetTickCount64() * 1000000LL;
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_ns(void) {
  uint64_t f = qpc_freq();
  LARGE_INTEGER cnt;
  if (!QueryPerformanceCounter(&cnt) || f == 0ULL) return 0;
  uint64_t q = (uint64_t)cnt.QuadPart;
  uint64_t sec = q / f;
  uint64_t rem = q % f;
  return (int64_t)(sec * 1000000000ULL + (rem * 1000000000ULL) / f);
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_us(void) {
  uint64_t f = qpc_freq();
  LARGE_INTEGER cnt;
  if (!QueryPerformanceCounter(&cnt) || f == 0ULL) return 0;
  uint64_t q = (uint64_t)cnt.QuadPart;
  uint64_t sec = q / f;
  uint64_t rem = q % f;
  return (int64_t)(sec * 1000000ULL + (rem * 1000000ULL) / f);
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_wall_ms(void) {
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  ULARGE_INTEGER uli;
  uli.LowPart = ft.dwLowDateTime;
  uli.HighPart = ft.dwHighDateTime;
  const uint64_t EPOCH_DIFF = 116444736000000000ULL;
  if (uli.QuadPart < EPOCH_DIFF) return 0;
  return (int64_t)((uli.QuadPart - EPOCH_DIFF) / 10000ULL);
}

#elif defined(__APPLE__)
#include <mach/mach_time.h>
#include <time.h>

static inline uint64_t apple_mach_ns(void) {
  static mach_timebase_info_data_t tb = {0, 0};
  if (__builtin_expect(tb.denom == 0, 0)) {
    (void)mach_timebase_info(&tb);
  }
  uint64_t t = mach_absolute_time();
  if (tb.denom == 0) return t;
  return (uint64_t)((__uint128_t)t * tb.numer / tb.denom);
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_mono_ns(void) {
#ifdef CLOCK_UPTIME_RAW_APPROX
  uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW_APPROX);
  if (ns != 0ULL) return (int64_t)ns;
#endif
#ifdef CLOCK_UPTIME_RAW
  uint64_t ns2 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  if (ns2 != 0ULL) return (int64_t)ns2;
#endif
  return (int64_t)apple_mach_ns();
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_ns(void) {
#ifdef CLOCK_UPTIME_RAW
  uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  if (ns != 0ULL) return (int64_t)ns;
#endif
  return (int64_t)apple_mach_ns();
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_us(void) {
  return anydb_time_mono_ns() / 1000LL;
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_wall_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

#else
#include <time.h>

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_mono_ns(void) {
  struct timespec ts;
#ifdef CLOCK_MONOTONIC_COARSE
  if (clock_gettime(CLOCK_MONOTONIC_COARSE, &ts) == 0) {
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
  }
#endif
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_mono_us(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000LL);
}

MOONBIT_FFI_EXPORT
int64_t anydb_time_coarse_wall_ms(void) {
  struct timespec ts;
#ifdef CLOCK_REALTIME_COARSE
  if (clock_gettime(CLOCK_REALTIME_COARSE, &ts) == 0) {
    return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
  }
#endif
  if (clock_gettime(CLOCK_REALTIME, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}
#endif

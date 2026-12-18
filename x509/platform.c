#include "trust/platform.h"
// A native policy backend receives borrowed DER and the reference name.
// A bundle backend instead selects a path for the portable path builder.
#if defined(__APPLE__)
#include "trust/apple.h"
#elif defined(_WIN32)
#include "trust/windows.h"
#elif defined(__linux__)
#include "trust/linux.h"
#define BUNDLE_POLICY
#else
#define BUNDLE_POLICY
const char *hio_default_bundle(void) { return ""; }
#endif
#ifdef BUNDLE_POLICY
int hio_system_trust(const Chain *chain, const char *host) {
  (void)chain;
  (void)host;
  return 0;
}
#else
const char *hio_default_bundle(void) { return NULL; }
#endif

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
int hio_address(const char *host, u8 *address) {
  HMODULE lib = LoadLibraryExW(L"ws2_32.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!lib)
    return 0;
  int(WSAAPI * parse)(int, const char *, void *) = (void *)GetProcAddress(lib, "inet_pton");
  int n = parse && parse(AF_INET, host, address) == 1    ? 4
          : parse && parse(AF_INET6, host, address) == 1 ? 16
                                                         : 0;
  FreeLibrary(lib);
  return n;
}
int hio_utc(struct tm *utc, time_t now) { return gmtime_s(utc, &now) == 0; }
#else
#include <arpa/inet.h>
int hio_address(const char *host, u8 *address) {
  if (inet_pton(AF_INET, host, address) == 1)
    return 4;
  return inet_pton(AF_INET6, host, address) == 1 ? 16 : 0;
}
int hio_utc(struct tm *utc, time_t now) { return gmtime_r(&now, utc) != NULL; }
#endif

int hio_file_unchanged(const struct stat *a, const struct stat *b) {
  if (a->st_ino != b->st_ino || a->st_dev != b->st_dev || a->st_mtime != b->st_mtime ||
      a->st_ctime != b->st_ctime || a->st_size != b->st_size)
    return 0;
#if defined(__APPLE__)
  return a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec &&
         a->st_ctimespec.tv_nsec == b->st_ctimespec.tv_nsec;
#elif defined(__linux__)
  return a->st_mtim.tv_nsec == b->st_mtim.tv_nsec && a->st_ctim.tv_nsec == b->st_ctim.tv_nsec;
#else
  return 0;
#endif
}

#ifndef ANYDB_TRUST_PLATFORM_H
#define ANYDB_TRUST_PLATFORM_H
#include "../wire.h"
#include <sys/stat.h>
#include <time.h>
int hio_address(const char *host, u8 *address);
int hio_utc(struct tm *utc, time_t now);
int hio_file_unchanged(const struct stat *old, const struct stat *current);
#define MAX_CHAIN 10
typedef struct {
  View cert[MAX_CHAIN];
  int len;
} Chain;
int hio_system_trust(const Chain *, const char *);
const char *hio_default_bundle(void);
#endif

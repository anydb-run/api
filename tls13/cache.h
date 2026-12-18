#ifndef ANYDB_TLS_CACHE_H
#define ANYDB_TLS_CACHE_H
#include "../x509/trust/platform.h"
#include "engine.h"
typedef struct {
  Identity *id;
  struct stat cert, key;
  int from_files, dynamic;
} Cache;
int hio_install_identity(Cache *c, Identity *next);
#endif

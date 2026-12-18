#include "cache.h"
#include "../x509/encoding.h"
#include <moonbit.h>

static Identity *hio_identity(const char *cert, const char *key) {
  char *c = readfile(cert), *k = readfile(key);
  Identity *id = c && k ? hio_identity_pem(c, k) : NULL;
  if (k)
    hio_wipe(k, strlen(k));
  free(c);
  free(k);
  return id;
}
static int same_pair(Cache *c, const struct stat *cert, const struct stat *key) {
  return c->from_files && hio_file_unchanged(&c->cert, cert) && hio_file_unchanged(&c->key, key);
}
MOONBIT_FFI_EXPORT int tls13_same_files(Cache *c, const char *cert, const char *key) {
  struct stat a, b;
  return c->from_files && !stat(cert, &a) && !stat(key, &b) && same_pair(c, &a, &b) &&
         hio_current_identity(c) != NULL;
}
MOONBIT_FFI_EXPORT int tls13_load_files(Cache *c, const char *cert, const char *key) {
  struct stat a, b;
  if (stat(cert, &a) || stat(key, &b))
    return 0;
  if (same_pair(c, &a, &b))
    return hio_current_identity(c) != NULL;
  if (!hio_install_identity(c, hio_identity(cert, key)))
    return 0;
  c->cert = a;
  c->key = b;
  c->from_files = 1;
  return 1;
}

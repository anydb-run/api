#include "cache.h"
#include <moonbit.h>

static char *pem_text(const u8 *p, int len) {
  if (len <= 0 || len >= 1048576 || memchr(p, 0, len))
    return NULL;
  char *s = malloc((size_t)len + 1);
  if (s) {
    memcpy(s, p, len);
    s[len] = 0;
  }
  return s;
}
MOONBIT_FFI_EXPORT int tls13_load_pem(Cache *c, const u8 *cert, int cn, const u8 *key, int kn) {
  char *chain = pem_text(cert, cn), *secret = pem_text(key, kn);
  Identity *next = chain && secret ? hio_identity_pem(chain, secret) : NULL;
  if (secret)
    hio_wipe(secret, kn);
  free(secret);
  free(chain);
  if (!hio_install_identity(c, next))
    return 0;
  c->from_files = 0;
  return 1;
}

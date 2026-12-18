#ifndef ANYDB_X509_DNS_H
#define ANYDB_X509_DNS_H
#include "wire.h"

// Validate a concrete ASCII DNS host, optionally copying it in lowercase.
// SNI excludes address literals, including numeric shorthand.
static inline int hio_dns_host(View host, char *name, int sni) {
  if (host.bad || !host.n || host.n > 253)
    return 0;
  unsigned label = 0;
  int numeric = 1;
  for (size_t i = 0; i < host.n; i++) {
    u8 c = host.p[i];
    if (c >= 'A' && c <= 'Z')
      c += 'a' - 'A';
    if (c == '.') {
      if (!label || host.p[i - 1] == '-')
        return 0;
      label = 0;
      numeric = 1;
    } else {
      if (!(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9') && !(c == '-' && label))
        return 0;
      if (++label > 63)
        return 0;
      numeric &= c >= '0' && c <= '9';
    }
    if (name)
      name[i] = (char)c;
  }
  if (!label || (sni && numeric) || host.p[host.n - 1] == '-')
    return 0;
  if (name)
    name[host.n] = 0;
  return 1;
}
#endif

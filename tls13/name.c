#include "cache.h"
#include <moonbit.h>

MOONBIT_FFI_EXPORT int tls13_matches_name(Cache *ctx, const char *host) {
  if (!ctx->id)
    return 0;
  // The stored chain is a TLS CertificateEntry list, leaf first.
  View list = view(ctx->id->chain.p, ctx->id->chain.n);
  return hio_cert_matches_name(vec(&list, 3), host);
}

#include <sys/stat.h>
// Use the first configured distribution bundle. An explicit path replaces
// the defaults and failure never widens trust.
const char *hio_default_bundle(void) {
  const char *file = getenv("SSL_CERT_FILE");
  if (file && *file)
    return file;
  static const char *paths[] = {"/etc/ssl/certs/ca-certificates.crt",
                                "/etc/pki/tls/certs/ca-bundle.crt",
                                "/etc/ssl/ca-bundle.pem",
                                "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
                                "/etc/ssl/cert.pem",
                                "/etc/ca-certificates/extracted/tls-ca-bundle.pem"};
  struct stat st;
  for (unsigned i = 0; i < sizeof(paths) / sizeof(paths[0]); i++)
    if (!stat(paths[i], &st) && S_ISREG(st.st_mode))
      return paths[i];
  return "";
}

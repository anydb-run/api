#define WIN32_LEAN_AND_MEAN
#include <windows.h>
// wincrypt.h uses the Win32 types declared above.
#include <wincrypt.h>
int hio_system_trust(const Chain *chain, const char *host) {
  WCHAR name[256];
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, host, -1, name, 256))
    return 0;
  HMODULE lib = LoadLibraryExW(L"crypt32.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!lib)
    return 0;
  int ok = 0;
#define LOAD(f)                                                                                    \
  __typeof__(&f) os_##f = (__typeof__(&f))(void *)GetProcAddress(lib, #f);                         \
  if (!os_##f)                                                                                     \
  goto end
  LOAD(CertOpenStore);
  LOAD(CertCloseStore);
  LOAD(CertAddEncodedCertificateToStore);
  LOAD(CertFreeCertificateContext);
  LOAD(CertGetCertificateChain);
  LOAD(CertFreeCertificateChain);
  LOAD(CertVerifyCertificateChainPolicy);
#undef LOAD
  HCERTSTORE store =
      os_CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, CERT_STORE_CREATE_NEW_FLAG, NULL);
  if (!store)
    goto end;
  PCCERT_CONTEXT leaf = NULL;
  PCCERT_CHAIN_CONTEXT ctx = NULL;
  for (int i = 0; i < chain->len; i++) {
    View v = chain->cert[i];
    if (!os_CertAddEncodedCertificateToStore(store, X509_ASN_ENCODING, v.p, (DWORD)v.n,
                                             CERT_STORE_ADD_ALWAYS, i ? NULL : &leaf))
      goto release;
  }
  CERT_CHAIN_PARA cp = {0};
  cp.cbSize = sizeof cp;
  char *usage = szOID_PKIX_KP_SERVER_AUTH;
  cp.RequestedUsage.dwType = USAGE_MATCH_TYPE_AND;
  cp.RequestedUsage.Usage.cUsageIdentifier = 1;
  cp.RequestedUsage.Usage.rgpszUsageIdentifier = &usage;
  if (!os_CertGetCertificateChain(NULL, leaf, NULL, store, &cp,
                                  CERT_CHAIN_CACHE_ONLY_URL_RETRIEVAL |
                                      CERT_CHAIN_DISABLE_AUTH_ROOT_AUTO_UPDATE,
                                  NULL, &ctx))
    goto release;
  SSL_EXTRA_CERT_CHAIN_POLICY_PARA ssl = {0};
  ssl.cbSize = sizeof ssl;
  ssl.dwAuthType = AUTHTYPE_SERVER;
  ssl.pwszServerName = name;
  CERT_CHAIN_POLICY_PARA policy = {0};
  policy.cbSize = sizeof policy;
  policy.pvExtraPolicyPara = &ssl;
  CERT_CHAIN_POLICY_STATUS status = {0};
  status.cbSize = sizeof status;
  ok = ctx->TrustStatus.dwErrorStatus == CERT_TRUST_NO_ERROR &&
       os_CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL, ctx, &policy, &status) &&
       status.dwError == 0;
release:
  if (ctx)
    os_CertFreeCertificateChain(ctx);
  if (leaf)
    os_CertFreeCertificateContext(leaf);
  os_CertCloseStore(store, 0);
end:
  FreeLibrary(lib);
  return ok;
}

#include <Security/Security.h>
#include <dlfcn.h>
#include <pthread.h>
// Resolve the OS trust APIs once without framework flags in downstream
// MoonBit programs. No network fetching on the event-loop thread.
#define APPLE_API(X)                                                                               \
  X(CFRelease)                                                                                     \
  X(CFDataCreate)                                                                                  \
  X(CFArrayCreate) X(CFStringCreateWithCString) X(SecCertificateCreateWithData)                    \
      X(SecPolicyCreateSSL) X(SecTrustCreateWithCertificates) X(SecTrustSetNetworkFetchAllowed)    \
          X(SecTrustEvaluateWithError)
#define PTR(name) static __typeof__(&name) os_##name;
APPLE_API(PTR)
#undef PTR
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int loaded;
static void init_security(void) {
  void *lib =
      dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LOCAL | RTLD_NOW);
  if (!lib)
    return;
#define RESOLVE(name)                                                                              \
  if (!(os_##name = (__typeof__(&name))dlsym(lib, #name)))                                         \
    return;
  APPLE_API(RESOLVE)
#undef RESOLVE
  loaded = 1;
}
int hio_system_trust(const Chain *chain, const char *host) {
  pthread_once(&once, init_security);
  if (!loaded)
    return 0;
  const void *certs[MAX_CHAIN] = {0};
  CFStringRef name = os_CFStringCreateWithCString(NULL, host, kCFStringEncodingUTF8);
  SecPolicyRef policy = name ? os_SecPolicyCreateSSL(true, name) : NULL;
  SecTrustRef trust = NULL;
  CFArrayRef array = NULL;
  int ok = 0;
  if (!policy)
    goto end;
  for (int i = 0; i < chain->len; i++) {
    View v = chain->cert[i];
    CFDataRef data = os_CFDataCreate(NULL, v.p, v.n);
    if (!data)
      goto end;
    certs[i] = os_SecCertificateCreateWithData(NULL, data);
    os_CFRelease(data);
    if (!certs[i])
      goto end;
  }
  array = os_CFArrayCreate(NULL, certs, chain->len, NULL);
  ok = array && os_SecTrustCreateWithCertificates(array, policy, &trust) == errSecSuccess &&
       os_SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess &&
       os_SecTrustEvaluateWithError(trust, NULL);
end:
  if (trust)
    os_CFRelease(trust);
  if (array)
    os_CFRelease(array);
  if (policy)
    os_CFRelease(policy);
  if (name)
    os_CFRelease(name);
  for (int i = 0; i < chain->len; i++)
    if (certs[i])
      os_CFRelease(certs[i]);
  return ok;
}

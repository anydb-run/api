// Compile with -Dtime=simulated_clock for all translation units. See quic/USAGE.md.
#include "../cache.h"
#include <assert.h>
#include <stdio.h>
extern int tls13_load_files(Cache *, const char *, const char *);
extern int tls13_cert(const char *, const char *, const char *);

static time_t clock_value = 1700000000;
time_t simulated_clock(time_t *out) {
  if (out)
    *out = clock_value;
  return clock_value;
}

int main(void) {
  const char *cert = "_build/expiry.pem", *key = "_build/expiry.key";
  Cache active = {0}, fresh = {0};
  assert(tls13_cert(cert, key, "localhost"));
  assert(tls13_load_files(&active, cert, key));
  Identity *original = active.id;
  clock_value = original->not_before - 1;
  assert(!hio_current_identity(&active));
  assert(!tls13_load_files(&fresh, cert, key) && !fresh.id);
  clock_value++;
  assert(hio_current_identity(&active) == original);
  clock_value = original->not_after - 1;
  assert(hio_current_identity(&active) == original);
  clock_value++;
  assert(!hio_current_identity(&active));
  assert(!tls13_load_files(&active, cert, key));
  assert(!tls13_load_files(&fresh, cert, key) && !fresh.id);
  assert(active.id == original);
  assert(tls13_cert(cert, key, "localhost"));
  assert(tls13_load_files(&active, cert, key));
  assert(hio_current_identity(&active) && active.id->not_after > clock_value);
  hio_identity_free(active.id);
  remove(cert);
  remove(key);
  return 0;
}

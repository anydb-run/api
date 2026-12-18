#include "trust/chain.h"
#include "trust/policy.h"
#include "trust/signature.h"
#include <moonbit.h>
#include <sys/stat.h>
#include <time.h>

typedef struct Anchor {
  struct Anchor *next;
  Buf bytes;
  Cert cert;
} Anchor;
struct TrustStore {
  unsigned refs;
  int count, skipped;
  char *path;
  struct stat stamp;
  Anchor *roots[256];
};
typedef struct {
  TrustStore *store;
} Handle;
static unsigned bucket(View subject) {
  u8 hash[32];
  hio_sha(subject.p, subject.n, hash);
  return hash[0];
}
TrustStore *hio_retain_trust(void *handle) {
  TrustStore *s = ((Handle *)handle)->store;
  if (s)
    s->refs++;
  return s;
}
void hio_release_trust(TrustStore *s) {
  if (!s || --s->refs)
    return;
  for (unsigned i = 0; i < 256; i++)
    while (s->roots[i]) {
      Anchor *a = s->roots[i];
      s->roots[i] = a->next;
      clear_buf(&a->bytes);
      free(a);
    }
  free(s->path);
  free(s);
}
static void release_store(void *p) { hio_release_trust(((Handle *)p)->store); }
static int add_root(TrustStore *s, Buf *b) {
  Cert cert;
  if (!parse_cert(view(b->p, b->n), &cert)) {
    s->skipped++;
    return 1;
  }
  unsigned i = bucket(cert.subject);
  for (Anchor *a = s->roots[i]; a; a = a->next)
    if (same(cert.raw, a->bytes.p, a->bytes.n))
      return 1;
  Anchor *a = calloc(1, sizeof *a);
  if (!a)
    return 0;
  a->bytes = *b;
  *b = (Buf){0};
  a->cert = cert;
  a->next = s->roots[i];
  s->roots[i] = a;
  s->count++;
  return 1;
}
static int parse_bundle(TrustStore *s, const char *data) {
  const char *p = data;
  while (p && (p = strstr(p, "-----BEGIN CERTIFICATE-----"))) {
    Buf b = {0};
    p = pem(p, "CERTIFICATE", &b);
    int ok = p && add_root(s, &b);
    clear_buf(&b);
    if (!ok)
      return 0;
  }
  return s->count > 0;
}
static TrustStore *make_store(const char *path, const char *memory) {
  TrustStore *s = calloc(1, sizeof *s);
  if (!s)
    return NULL;
  s->refs = 1;
  if (!path)
    return s;
  s->path = malloc(strlen(path) + 1);
  if (!s->path || (!memory && stat(path, &s->stamp))) {
    hio_release_trust(s);
    return NULL;
  }
  strcpy(s->path, path);
  char *file = memory ? NULL : readfile(path);
  int ok = parse_bundle(s, memory ? memory : file);
  free(file);
  if (!ok) {
    hio_release_trust(s);
    return NULL;
  }
  return s;
}
static TrustStore *load_store(const char *path) { return make_store(path, NULL); }
MOONBIT_FFI_EXPORT void *x509_load(const char *path, int source) {
  Handle *h = moonbit_make_external_object(release_store, sizeof *h);
  h->store = source == 2 ? NULL : load_store(source ? hio_default_bundle() : path);
  return h;
}
MOONBIT_FFI_EXPORT void *x509_pem(const char *bundle) {
  Handle *h = moonbit_make_external_object(release_store, sizeof *h);
  h->store = make_store("", bundle);
  return h;
}
MOONBIT_FFI_EXPORT int x509_current(Handle *h) {
  TrustStore *s = h->store;
  if (!s)
    return 0;
  const char *path = hio_default_bundle();
  if (!path)
    return !s->path;
  struct stat st;
  if (!s->path || strcmp(path, s->path) || stat(path, &st))
    return 0;
  return hio_file_unchanged(&s->stamp, &st);
}
MOONBIT_FFI_EXPORT int x509_count(Handle *h) {
  return !h->store ? -2 : !h->store->path ? -1 : h->store->count;
}
MOONBIT_FFI_EXPORT int x509_skipped(Handle *h) { return h->store ? h->store->skipped : 0; }
static int anchored(const TrustStore *s, const Cert *child, const char *host, int depth) {
  for (Anchor *a = s->roots[bucket(child->subject)]; a; a = a->next)
    if (same(child->raw, a->bytes.p, a->bytes.n))
      return 1;
  for (Anchor *a = s->roots[bucket(child->issuer)]; a; a = a->next)
    if (issued_by(child, &a->cert) && permitted(&a->cert, host, depth + 1))
      return 1;
  return 0;
}
static int check_path(const TrustStore *s, const Chain *chain, const char *host, Cert *leaf) {
  if (!s || !host || !*host)
    return 0;
  if (!s->path)
    return hio_system_trust(chain, host);
  if (!permitted(leaf, host, 0))
    return 0;
  if (anchored(s, leaf, host, 0))
    return 1;
  if (chain->len < 2)
    return 0;
  // RFC 8446 allows redundant and unordered intermediates. A breadth-first
  // search reaches each CA at its shallowest depth. Never import a trust
  // anchor from the peer. Unsupported path constraints fail in permitted().
  Cert cert[MAX_CHAIN];
  int usable[MAX_CHAIN] = {0}, queue[MAX_CHAIN] = {0}, depth[MAX_CHAIN] = {0};
  int head = 0, tail = 1, budget = 24;
  cert[0] = *leaf;
  for (int i = 1; i < chain->len; i++)
    usable[i] = parse_cert(chain->cert[i], &cert[i]);
  while (head < tail) {
    int child = queue[head++], d = depth[child] + 1;
    for (int i = 1; i < chain->len; i++) {
      Cert *parent = &cert[i];
      if (!usable[i] || !same(cert[child].issuer, parent->subject.p, parent->subject.n))
        continue;
      if (!permitted(parent, host, d)) {
        usable[i] = 0;
        continue;
      }
      if (!budget--)
        return 0;
      if (!issued_by(&cert[child], parent))
        continue;
      if (anchored(s, parent, host, d))
        return 1;
      usable[i] = 0;
      depth[i] = d;
      queue[tail++] = i;
    }
  }
  return 0;
}
int hio_verify_chain(View list, const char *host, const TrustStore *s, int verify, PeerKey *pk) {
  Chain chain = {0};
  while (list.n && !list.bad) {
    if (chain.len == MAX_CHAIN)
      return 0;
    View crt = vec(&list, 3);
    if (!crt.n)
      return 0;
    chain.cert[chain.len++] = crt;
    vec(&list, 2);
  }
  Cert leaf;
  if (!done(list) || !chain.len || !parse_cert(chain.cert[0], &leaf))
    return 0;
  if (verify && !check_path(s, &chain, host, &leaf))
    return 0;
  *pk = leaf.key;
  return 1;
}
MOONBIT_FFI_EXPORT int x509_verify(Handle *h, const char *host, const u8 *wire, int len) {
  PeerKey key;
  return len > 0 && hio_verify_chain(view(wire, len), host, h->store, 1, &key);
}
MOONBIT_FFI_EXPORT int x509_chain_limit(void) { return MAX_CHAIN; }

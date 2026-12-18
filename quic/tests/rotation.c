// Link with quic/{frames,stream,recovery,packet,path}.c tls13/{handshake,identity}.c
// x509/store.c crypto/native/backend.c and dead-code elimination.
#include "../transport.h"
#include <assert.h>

// Replace only the worker-local lookup. The record flight is signed by TLS.
static unsigned lookups;
static char dynamic;
int hio_is_dynamic(void *context) { return context == &dynamic; }
Identity *hio_current_identity(void *context) {
  assert(!hio_is_dynamic(context));
  lookups++;
  return *(Identity **)context;
}

static Conn *connection(Listener *listener) {
  Conn *c = calloc(1, sizeof *c);
  assert(c);
  c->owner = listener;
  return c;
}
static int feed(Conn *c, const Buf *hello, unsigned start, unsigned end) {
  Buf frame = {0};
  var(&frame, 6);
  var(&frame, start);
  var(&frame, end - start);
  append(&frame, hello->p + start, end - start);
  assert(!frame.bad);
  int ok = quic_frames(c, INITIAL, view(frame.p, frame.n), 1, &(Arrival){0});
  clear_buf(&frame);
  return ok;
}
static void check_certificate(Conn *c, const char *marker) {
  assert(c->phase == 1 && c->last->level == HANDSHAKE);
  View frame = view(c->last->data, c->last->n);
  assert(integer(&frame) == 6 && integer(&frame) == 0);
  View flight = blob(&frame);
  assert(done(frame) && num(&flight, 1) == 8);
  vec(&flight, 3); // EncryptedExtensions
  assert(num(&flight, 1) == 11);
  View cert = vec(&flight, 3);
  assert(num(&cert, 1) == 0 && same(vec(&cert, 3), marker, 1) && done(cert));
}
static Buf client_hello(const char *name) {
  Handshake client = {0};
  Buf hello = {0};
  hio_client_hello(&client, name, &hello);
  assert(!hello.bad);
  // Extend the existing ClientHello with h3 and an empty initial source CID.
  View fields = view(hello.p, hello.n);
  take(&fields, 4 + 2 + 32); // message header, legacy version, random
  vec(&fields, 1); // session ID
  vec(&fields, 2); // cipher suites
  vec(&fields, 1); // compression methods
  assert(!fields.bad);
  size_t extensions = hello.n - fields.n;
  LIT(&hello, "\x00\x10\x00\x05\x00\x03\x02h3\x00\x39\x00\x02\x0f\x00");
  end(&hello, extensions, 2);
  end(&hello, 1, 3);
  assert(!hello.bad);
  return hello;
}
static void test_dynamic(Listener *listener, Identity *active) {
  listener->context = &dynamic;
  Buf hello = client_hello("TeSt.Example");
  Conn *waiting = connection(listener), *ready = connection(listener);
  assert(feed(waiting, &hello, 0, 100) && !quic_take_sni(waiting));
  assert(feed(waiting, &hello, 100, hello.n) && !waiting->first);
  assert(!strcmp(quic_take_sni(waiting), "test.example"));
  // Replayed CRYPTO frames cannot issue another lookup or mutate the message.
  assert(feed(waiting, &hello, 0, hello.n) && !quic_take_sni(waiting));
  assert(!waiting->crypto[INITIAL].head && waiting->message[INITIAL].n == hello.n);
  assert(feed(ready, &hello, 0, hello.n));
  assert(quic_take_sni(ready) && quic_resume_sni(ready, &active, 10));
  assert(!ready->message[INITIAL].p && !quic_resume_sni(ready, &active, 11));
  check_certificate(ready, "B");
  assert(!waiting->first && !quic_resume_sni(waiting, &active, HANDSHAKE_TIMEOUT_MS));
  assert(waiting->closed && !waiting->message[INITIAL].p && !waiting->first);
  quic_dispose(ready);
  quic_dispose(waiting);
  Conn *closed = connection(listener);
  assert(feed(closed, &hello, 0, hello.n) && quic_take_sni(closed));
  closed->closed = 1;
  assert(!quic_resume_sni(closed, &active, 1) && !closed->first);
  quic_dispose(closed);
  clear_buf(&hello);
}
int main(void) {
  Buf hello = client_hello("");
  Identity a = {.chain = {(u8 *)"A", 1, 1, 0, 1}, .key = {[31] = 1}};
  Identity b = {.chain = {(u8 *)"B", 1, 1, 0, 1}, .key = {[31] = 2}};
  Identity *active = &a;
  Listener listener = {.context = &active, .alpn = "h3"};
  Conn *first = connection(&listener), *next = connection(&listener);
  assert(feed(first, &hello, 0, hello.n));
  assert(feed(next, &hello, 0, 100) && lookups == 1);
  active = &b;
  hio_wipe(&a, sizeof a);
  assert(feed(next, &hello, 100, hello.n) && lookups == 2);
  active = NULL;
  Conn *expired = connection(&listener);
  assert(!feed(expired, &hello, 0, hello.n) && !expired->first && lookups == 3);
  check_certificate(first, "A");
  check_certificate(next, "B");
  quic_dispose(first);
  quic_dispose(next);
  quic_dispose(expired);
  test_dynamic(&listener, &b);
  Conn *missing = connection(&listener);
  assert(!feed(missing, &hello, 0, hello.n) && !missing->first);
  assert(lookups == 4);
  quic_dispose(missing);
  quic_pool_clear(&listener);
  clear_buf(&hello);
  return 0;
}

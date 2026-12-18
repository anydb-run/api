// Compile directly on Linux or macOS with a C11 compiler.
#ifdef __linux__
#define _GNU_SOURCE
#include <sys/socket.h>
#include <assert.h>
#include <errno.h>
enum { LIVE, PARTIAL, BLOCKED, TOO_BIG, UNSUPPORTED };
static int mode, calls;
static int batch_send(int fd, struct mmsghdr *msg, unsigned count, int flags) {
  calls++;
  switch (mode) {
  case PARTIAL:
    assert(count == 2 && msg[0].msg_hdr.msg_iovlen == 3);
    return 1;
  case BLOCKED:
    errno = EAGAIN;
    return -1;
  case TOO_BIG:
    errno = EMSGSIZE;
    return -1;
  case UNSUPPORTED:
    if (calls == 1) {
      assert(msg[0].msg_hdr.msg_control);
      errno = EOPNOTSUPP;
      return -1;
    }
    assert(count == 5 && !msg[0].msg_hdr.msg_control);
    return 5;
  default:
    return sendmmsg(fd, msg, count, flags);
  }
}
#define sendmmsg batch_send
#endif
#include "../udp.h"
#include <assert.h>
#include <poll.h>

static int next_datagram(Udp *u, Address *a, u8 **data) {
  int n = udp_next(u, a, data);
  if (n >= 0)
    return n;
  struct pollfd p = {.fd = u->fd, .events = POLLIN};
  assert(poll(&p, 1, 500) == 1);
  return udp_next(u, a, data);
}

static Address address(Udp *u) {
  Address a = {0};
  a.len = sizeof a.addr;
  assert(!getsockname(u->fd, (struct sockaddr *)&a.addr, &a.len));
  return a;
}
static void receive(Udp *u, Address *from, unsigned n, int byte) {
  u8 scratch[MAX_UDP + 1], *data = scratch;
  Address peer;
  int size = next_datagram(u, &peer, &data);
  assert(size == (int)n);
  assert(peer.len == from->len && !memcmp(&peer.addr, &from->addr, peer.len));
  for (unsigned i = 0; i < n; i++)
    assert(data[i] == byte);
}
#ifdef __linux__
static void errors(Udp *u, Address *a) {
  for (unsigned i = 0; i < 5; i++)
    u->tx[i].n = i == 2 ? 30 : 1200;
  u->gso_disabled = 0;
  calls = 0;
  mode = PARTIAL;
  assert(udp_send_batch(u, a, 5) == 3 && calls == 1);
  calls = 0;
  mode = BLOCKED;
  assert(!udp_send_batch(u, a, 5) && calls == 1);
  calls = 0;
  mode = TOO_BIG;
  assert(udp_send_batch(u, a, 5) == -1 && calls == 2);
  calls = 0;
  mode = UNSUPPORTED;
  assert(udp_send_batch(u, a, 5) == 5 && calls == 2 && u->gso_disabled);
  mode = LIVE;
}
#endif
static void run(const char *host) {
  Udp sender = {0}, receiver = {0};
  assert(udp_open(&sender, host, 0, 0, 1));
  assert(udp_open(&receiver, host, 0, 0, 1));
  Address target = address(&receiver), source = address(&sender);
  char ip[INET6_ADDRSTRLEN];
  udp_peer(&sender, &target, ip);
  assert(!strcmp(ip, host));
  assert(udp_port(&receiver) > 0 && clock_ms());
  u8 scratch[MAX_UDP + 1] = {0}, *data = scratch;
  Address peer;
  assert(udp_next(&receiver, &peer, &data) < 0);
  assert(udp_send(&sender, &target, scratch, sizeof scratch) == 1);
  assert(udp_send(&sender, &target, scratch, 1) == 1);
  int n = next_datagram(&receiver, &peer, &data);
  assert(!n || n > MAX_UDP);
  receive(&receiver, &source, 1, 0);
#ifdef __linux__
  assert(receiver.rx);
  for (unsigned round = 0; round < 40; round++) {
    for (unsigned i = 0; i < UDP_BATCH; i++) {
      UdpPayload *p = &sender.tx[i];
      p->n = round % 3 == 0 ? MAX_UDP : round % 3 == 1 ? (i % 5 == 4 ? 230 : 1197) : 900 + 21 * i;
      memset(p->data, (int)(i + round), p->n);
    }
    if (round == 20)
      sender.gso_disabled = 1;
    calls = 0;
    assert(udp_send_batch(&sender, &target, UDP_BATCH) == UDP_BATCH);
    assert(calls == 1);
    for (unsigned i = 0; i < UDP_BATCH; i++)
      receive(&receiver, &source, sender.tx[i].n, i + round);
    assert(udp_next(&receiver, &peer, &data) < 0);
  }
  errors(&sender, &target);
#endif
  udp_close(&receiver);
  udp_close(&sender);
}
int main(void) {
  run("127.0.0.1");
  run("::1");
  puts("UDP datagram tests passed");
  return 0;
}

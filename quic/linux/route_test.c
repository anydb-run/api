// Run only with a dedicated test router on 127.0.0.1. Payloads exercise
// kernel routing in isolation. They do not need a QUIC stack or TLS keys.
#define _GNU_SOURCE
#include "control.h"
#include <assert.h>
#include <poll.h>
#include <stdlib.h>
typedef struct {
  int fd, lease;
  unsigned slot;
} Udp;
#include "worker.h"
static struct sockaddr_storage local;
static int sender;
static Udp sockets[4];

static int deliver(int type, unsigned slot, int token) {
  unsigned char packet[1200] = {0};
  packet[0] = type;
  unsigned offset = type & 128 ? 6 : 1;
  if (type & 128) {
    packet[4] = 1;
    packet[5] = 10;
    packet[16] = 0;     // zero-length source CID
    packet[17] = token; // Initial token length
  }
  packet[offset] = slot >> 8;
  packet[offset + 1] = slot;
  size_t n = type == 0xc0 ? sizeof packet : 64;
  assert(sendto(sender, packet, n, 0, (struct sockaddr *)&local, sizeof(struct sockaddr_in)) ==
         (ssize_t)n);
  struct pollfd fds[4];
  for (int i = 0; i < 4; i++)
    fds[i] = (struct pollfd){.fd = sockets[i].fd, .events = POLLIN};
  int count = poll(fds, 4, 200);
  if (!count)
    return -1;
  assert(count == 1);
  for (int i = 0; i < 4; i++)
    if (fds[i].revents & POLLIN) {
      unsigned char received[1200];
      assert(recv(fds[i].fd, received, sizeof received, 0) == (ssize_t)n);
      assert(!memcmp(packet, received, n));
      return i;
    }
  abort();
}
static void leave(int i) {
  close(sockets[i].fd);
  sockets[i].fd = -1;
  close(sockets[i].lease - 1);
}
int main(int argc, char **argv) {
  assert(argc == 2);
  int port = atoi(argv[1]);
  assert(port > 0 && port <= 65535);
  struct sockaddr_in addr = {
      .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK), .sin_port = htons(port)};
  memcpy(&local, &addr, sizeof addr);
  for (int i = 0; i < 4; i++)
    sockets[i].fd = -1;
  sender = socket(AF_INET, SOCK_DGRAM, 0);
  assert(sender >= 0);
  // Single-worker generations let the test wait for each publication inline.
  assert(join_router(&sockets[0], (struct sockaddr *)&local, 0, 1));
  unsigned old = sockets[0].slot;
  assert(deliver(0xc0, 0, 0) == 0);
  assert(join_router(&sockets[1], (struct sockaddr *)&local, 0, 1));
  unsigned next = sockets[1].slot;
  assert(next != old);
  assert(deliver(0xc0, old, 0) == 1);
  assert(deliver(0xc0, old, 0x40) == 1);
  assert(deliver(0xc0, old, 28) == 0);
  assert(deliver(0xe0, old, 0) == 0);
  assert(deliver(0x40, old, 0) == 0);
  assert(deliver(0x40, next, 0) == 1);
  int other = socket(AF_INET, SOCK_DGRAM, 0);
  assert(other >= 0);
  close(sender);
  sender = other;
  assert(deliver(0x40, old, 0) == 0);
  leave(0);
  assert(deliver(0x40, old, 0) == -1);
  assert(deliver(0x40, next, 0) == 1);
  leave(1);
  close(sender);
  puts("PASS Initial, Retry, Handshake, short CID, source-port change, stale slot and drain");
}

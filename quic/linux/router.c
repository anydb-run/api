// One controller per local address and UDP port. It owns the BPF maps
// and passes a distinct SO_REUSEPORT socket to each unprivileged worker.
// Packets never enter this process.
#define _GNU_SOURCE
#include "control.h"
#include "loader.h"
#include <errno.h>
#include <netdb.h>
#include <poll.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/time.h>

typedef struct {
  uint32_t group, count, live, ready;
  enum { EMPTY, JOINING, ACTIVE, DRAINING } state;
} Bank;
static Bank banks[HIO_BANKS];
static struct pollfd watches[HIO_SLOTS + 1];
static unsigned char ready[HIO_SLOTS];
static int active = -1, sockets, config;
static struct addrinfo *address;
static uid_t worker_uid;

static void die(const char *op) {
  perror(op);
  exit(1);
}
static int open_udp(void) {
  int fd = socket(address->ai_family, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0), one = 1;
  if (fd < 0)
    return -1;
  if (setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, sizeof one) ||
      bind(fd, address->ai_addr, address->ai_addrlen)) {
    close(fd);
    return -1;
  }
  return fd;
}
static int give_socket(int control, int fd, uint32_t slot) {
  union {
    struct cmsghdr align;
    char data[CMSG_SPACE(sizeof(int))];
  } ancillary = {0};
  struct iovec iov = {&slot, sizeof slot};
  struct msghdr msg = {.msg_iov = &iov,
                       .msg_iovlen = 1,
                       .msg_control = ancillary.data,
                       .msg_controllen = sizeof ancillary.data};
  struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
  c->cmsg_level = SOL_SOCKET;
  c->cmsg_type = SCM_RIGHTS;
  c->cmsg_len = CMSG_LEN(sizeof fd);
  memcpy(CMSG_DATA(c), &fd, sizeof fd);
  return sendmsg(control, &msg, MSG_NOSIGNAL) == sizeof slot;
}
static int join(int fd) {
  struct ucred cred;
  socklen_t size = sizeof cred;
  if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &cred, &size) || cred.uid != worker_uid)
    return 0;
  struct timeval t = {.tv_sec = 1};
  if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t))
    return 0;
  HioJoin req;
  if (recv(fd, &req, sizeof req, MSG_TRUNC) != sizeof req || !req.group || !req.count ||
      req.count > HIO_BANK_SIZE || req.index >= req.count)
    return 0;
  int bank = -1;
  for (int i = 0; i < HIO_BANKS; i++) {
    if (banks[i].state == JOINING) {
      if (banks[i].group != req.group || banks[i].count != req.count)
        return 0;
      bank = i;
      break;
    }
    if (banks[i].state == EMPTY)
      bank = i;
  }
  if (bank < 0)
    return 0;
  unsigned slot = bank * HIO_BANK_SIZE + req.index;
  if (watches[slot].fd >= 0)
    return 0;
  int udp = open_udp();
  if (udp < 0)
    return 0;
  int ok = !update(sockets, slot, udp) && give_socket(fd, udp, slot);
  close(udp);
  if (!ok)
    return 0;
  Bank *b = &banks[bank];
  b->group = req.group;
  b->count = req.count;
  b->state = JOINING;
  b->live++;
  watches[slot] = (struct pollfd){.fd = fd, .events = POLLIN};
  fprintf(stderr, "join group=%u pid=%d slot=%u\n", req.group, cred.pid, slot);
  return 1;
}
static void publish(int i) {
  Bank *b = &banks[i];
  // Publish a single aligned 32-bit value, so no packet sees a mixed
  // generation/count pair. A worker only acknowledges after receiving its fd.
  if (update(config, 0, ((unsigned)i * HIO_BANK_SIZE << 16) | b->count))
    die("publish");
  if (active >= 0)
    banks[active].state = DRAINING;
  b->state = ACTIVE;
  active = i;
  fprintf(stderr, "active group=%u bank=%d count=%u\n", b->group, i, b->count);
  for (unsigned j = 0; j < b->count; j++)
    (void)send(watches[i * HIO_BANK_SIZE + j].fd, "A", 1, MSG_NOSIGNAL | MSG_DONTWAIT);
}
static void event(int slot) {
  int i = slot / HIO_BANK_SIZE;
  Bank *b = &banks[i];
  char mark;
  if (!(watches[slot].revents & (POLLERR | POLLHUP | POLLNVAL)) &&
      recv(watches[slot].fd, &mark, 1, MSG_DONTWAIT | MSG_TRUNC) == 1 && mark == 'R' &&
      !ready[slot] && b->state == JOINING) {
    ready[slot] = 1;
    if (++b->ready == b->count)
      publish(i);
    return;
  }
  close(watches[slot].fd);
  watches[slot].fd = -1;
  if (ready[slot])
    b->ready--;
  ready[slot] = 0;
  // A dead worker must never receive fresh traffic. Pick a live worker
  // until the supervisor brings up a complete replacement generation.
  if (active == i) {
    int survivor = -1;
    for (unsigned j = 0; j < b->count; j++) {
      int k = i * HIO_BANK_SIZE + j;
      if (watches[k].fd >= 0) {
        survivor = k;
        break;
      }
    }
    if (update(config, 0, survivor < 0 ? 0 : ((unsigned)survivor << 16) | 1))
      die("withdraw");
    if (survivor < 0)
      active = -1;
  }
  fprintf(stderr, "leave group=%u slot=%d\n", b->group, slot);
  if (!--b->live)
    *b = (Bank){0};
}
static unsigned number(const char *s, unsigned max) {
  char *end;
  errno = 0;
  unsigned long n = strtoul(s, &end, 10);
  if (errno || !s[0] || *end || n > max) {
    fprintf(stderr, "invalid numeric argument\n");
    exit(2);
  }
  return (unsigned)n;
}
int main(int argc, char **argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: %s NUMERIC_IP PORT WORKER_UID\n", argv[0]);
    return 2;
  }
  if (!number(argv[2], 65535))
    return 2;
  worker_uid = number(argv[3], UINT32_MAX - 1);
  struct addrinfo hint = {.ai_socktype = SOCK_DGRAM, .ai_flags = AI_NUMERICHOST | AI_NUMERICSERV};
  if (getaddrinfo(argv[1], argv[2], &hint, &address))
    return 2;
  struct sockaddr_un name;
  socklen_t n = hio_router_name(&name, address->ai_addr, worker_uid);
  int control = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
  if (!n || control < 0 || bind(control, (struct sockaddr *)&name, n))
    die("control bind");
  config = new_map(BPF_MAP_TYPE_ARRAY, 1);
  if (config < 0)
    die("active map");
  sockets = new_map(BPF_MAP_TYPE_REUSEPORT_SOCKARRAY, HIO_SLOTS);
  if (sockets < 0)
    die("socket map");
  int program = load_program(config, sockets);
  if (program < 0)
    die("BPF_PROG_LOAD");
  // Keep the group alive even while no generation is running.
  int anchor = open_udp();
  if (anchor < 0)
    die("UDP bind");
  if (setsockopt(anchor, SOL_SOCKET, SO_ATTACH_REUSEPORT_EBPF, &program, sizeof program))
    die("attach");
  close(program);
  if (listen(control, HIO_BANK_SIZE))
    die("listen");
  for (int i = 0; i < HIO_SLOTS; i++)
    watches[i].fd = -1;
  watches[HIO_SLOTS] = (struct pollfd){.fd = control, .events = POLLIN};
  fprintf(stderr, "ready %s:%s uid=%u\n", argv[1], argv[2], worker_uid);
  for (;;) {
    if (poll(watches, HIO_SLOTS + 1, -1) < 0) {
      if (errno == EINTR)
        continue;
      die("poll");
    }
    for (int i = 0; i < HIO_SLOTS; i++)
      if (watches[i].revents)
        event(i);
    if (watches[HIO_SLOTS].revents & POLLIN) {
      int fd = accept4(control, NULL, NULL, SOCK_CLOEXEC);
      if (fd >= 0 && !join(fd))
        close(fd);
    }
  }
}

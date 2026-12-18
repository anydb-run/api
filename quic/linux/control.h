#ifndef HIO_QUIC_CONTROL_H
#define HIO_QUIC_CONTROL_H
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

enum { HIO_BANK_SIZE = 256, HIO_BANKS = 2, HIO_SLOTS = HIO_BANK_SIZE * HIO_BANKS };
typedef struct {
  uint32_t group, index, count;
} HioJoin;

// Abstract namespace, scoped to the network namespace and service uid.
// No filesystem socket or pinned BPF objects survive a clean shutdown.
static socklen_t hio_router_name(struct sockaddr_un *un, const struct sockaddr *sa, uid_t uid) {
  char text[INET6_ADDRSTRLEN];
  const struct sockaddr_in *a = (const struct sockaddr_in *)sa;
  const struct sockaddr_in6 *b = (const struct sockaddr_in6 *)sa;
  int v6 = sa->sa_family == AF_INET6;
  if (!inet_ntop(sa->sa_family, v6 ? (const void *)&b->sin6_addr : (const void *)&a->sin_addr, text,
                 sizeof text))
    return 0;
  memset(un, 0, sizeof *un);
  un->sun_family = AF_UNIX;
  int n =
      snprintf(un->sun_path + 1, sizeof un->sun_path - 1, "hio.quic.v1.%u.%s.%u.%u", (unsigned)uid,
               text, ntohs(v6 ? b->sin6_port : a->sin_port), v6 ? b->sin6_scope_id : 0);
  return n > 0 && (size_t)n < sizeof un->sun_path - 1
             ? offsetof(struct sockaddr_un, sun_path) + 1 + n
             : 0;
}
#endif

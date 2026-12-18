#ifndef ANYDB_QUIC_UDP_LINUX_H
#define ANYDB_QUIC_UDP_LINUX_H
#include <netinet/udp.h>

// Per-listener storage. The large receive slots are demand-paged. A full
// GRO result must fit, even if the caller processes one datagram per tick.
typedef union {
  struct cmsghdr align;
  u8 bytes[CMSG_SPACE(sizeof(int))];
} UdpControl;
struct UdpRx {
  struct mmsghdr msg[UDP_BATCH];
  struct iovec iov[UDP_BATCH];
  Address peer[UDP_BATCH];
  UdpControl control[UDP_BATCH];
  unsigned next, count, offset, segment;
  u8 data[UDP_BATCH][65536];
};
static inline void udp_rx_init(Udp *u) {
  UdpRx *r = calloc(1, sizeof *r);
  if (!r)
    return;
  u->rx = r;
  int on = 1;
  int gro = setsockopt(u->fd, IPPROTO_UDP, UDP_GRO, &on, sizeof on) == 0;
  for (unsigned i = 0; i < UDP_BATCH; i++) {
    r->iov[i] = (struct iovec){r->data[i], gro ? sizeof r->data[i] : MAX_UDP + 1};
    r->msg[i].msg_hdr = (struct msghdr){.msg_name = &r->peer[i].addr,
                                        .msg_namelen = sizeof r->peer[i].addr,
                                        .msg_iov = &r->iov[i],
                                        .msg_iovlen = 1,
                                        .msg_control = r->control[i].bytes,
                                        .msg_controllen = sizeof r->control[i].bytes};
  }
}
// Consume the slot in place. The returned pointer stays valid until
// the next udp_next call. Each UDP segment gets its own QUIC parser.
static inline int udp_recv_batch(Udp *u, Address *peer, u8 **data) {
  UdpRx *r = u->rx;
  if (r->next == r->count) {
    int n;
    do
      n = recvmmsg(u->fd, r->msg, UDP_BATCH, MSG_DONTWAIT, NULL);
    while (n < 0 && errno == EINTR);
    if (n <= 0)
      return -1;
    r->next = 0;
    r->count = n;
  }
  unsigned i = r->next;
  struct msghdr *m = &r->msg[i].msg_hdr;
  unsigned left = r->msg[i].msg_len - r->offset;
  if (!r->offset) {
    r->peer[i].len = m->msg_namelen;
    r->segment = left;
    if (m->msg_flags & (MSG_TRUNC | MSG_CTRUNC))
      r->segment = 0;
    else
      for (struct cmsghdr *c = CMSG_FIRSTHDR(m); c; c = CMSG_NXTHDR(m, c)) {
        if (c->cmsg_level == IPPROTO_UDP && c->cmsg_type == UDP_GRO) {
          int segment = 0;
          if (c->cmsg_len == CMSG_LEN(sizeof segment))
            memcpy(&segment, CMSG_DATA(c), sizeof segment);
          r->segment = segment > 0 ? (unsigned)segment : 0;
          break;
        }
      }
    m->msg_namelen = sizeof r->peer[i].addr;
    m->msg_controllen = sizeof r->control[i].bytes;
  }
  *peer = r->peer[i];
  *data = r->data[i] + r->offset;
  unsigned n = left < r->segment ? left : r->segment;
  if (!n || n == left) {
    r->next++;
    r->offset = 0;
  } else
    r->offset += n;
  return n <= MAX_UDP ? (int)n : 0;
}

// Group equal-size datagrams, allowing one shorter final segment. The
// per-message iov count maps a partial sendmmsg result back to packet count.
static inline int udp_send_batch(Udp *u, const Address *peer, unsigned count) {
  struct mmsghdr msg[UDP_BATCH];
  struct iovec iov[UDP_BATCH];
  UdpControl control[UDP_BATCH];
  for (unsigned i = 0; i < count; i++)
    iov[i] = (struct iovec){u->tx[i].data, u->tx[i].n};
  int gso = !u->gso_disabled;
  for (;;) {
    unsigned entries = 0;
    for (unsigned i = 0; i < count;) {
      unsigned begin = i++;
      struct msghdr *m = &msg[entries].msg_hdr;
      *m = (struct msghdr){.msg_name = (void *)&peer->addr,
                           .msg_namelen = peer->len,
                           .msg_iov = iov + begin,
                           .msg_iovlen = 1};
      if (gso && i < count && u->tx[i].n <= u->tx[begin].n) {
        uint16_t segment = u->tx[begin].n;
        while (i < count && u->tx[i].n == segment)
          i++;
        if (i < count && u->tx[i].n < segment)
          i++;
        m->msg_iovlen = i - begin;
        m->msg_control = control[entries].bytes;
        m->msg_controllen = CMSG_SPACE(sizeof segment);
        struct cmsghdr *c = CMSG_FIRSTHDR(m);
        c->cmsg_level = IPPROTO_UDP;
        c->cmsg_type = UDP_SEGMENT;
        c->cmsg_len = CMSG_LEN(sizeof segment);
        memcpy(CMSG_DATA(c), &segment, sizeof segment);
      }
      entries++;
    }
    int sent;
    do
      sent = sendmmsg(u->fd, msg, entries, MSG_DONTWAIT);
    while (sent < 0 && errno == EINTR);
    if (sent == (int)entries)
      return (int)count;
    if (sent > 0)
      return (int)(msg[sent].msg_hdr.msg_iov - iov);
    if (!sent || errno == EAGAIN || errno == EWOULDBLOCK)
      return 0;
    // Only retry a completely failed batch. If a GSO superpacket was
    // rejected, verify the path using the original datagrams before
    // reporting EMSGSIZE to QUIC.
    if (!gso || entries == count)
      return errno == EMSGSIZE ? -1 : 0;
    if (errno == ENOPROTOOPT || errno == EOPNOTSUPP || errno == EINVAL || errno == EIO)
      u->gso_disabled = 1;
    gso = 0;
  }
}
#endif

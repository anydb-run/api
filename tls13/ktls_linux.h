#include <errno.h>
#include <linux/tls.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
static int kernel_read(Session *s, u8 *out, int cap) {
  union {
    struct cmsghdr hdr;
    u8 buf[CMSG_SPACE(1)];
  } ctl = {0};
  struct iovec v = {out, (size_t)cap};
  struct msghdr m = {0};
  m.msg_iov = &v;
  m.msg_iovlen = 1;
  m.msg_control = &ctl;
  m.msg_controllen = sizeof ctl;
  ssize_t n;
  do
    n = recvmsg(s->fd, &m, MSG_DONTWAIT);
  while (n < 0 && errno == EINTR);
  if (n < 0)
    return errno == EAGAIN || errno == EWOULDBLOCK ? -1 : -3;
  if (!n)
    return 0;
  struct cmsghdr *c = CMSG_FIRSTHDR(&m);
  if (!c || c->cmsg_level != SOL_TLS || c->cmsg_type != TLS_GET_RECORD_TYPE ||
      c->cmsg_len < CMSG_LEN(1))
    return -3;
  int type = *(u8 *)CMSG_DATA(c);
  if (type == 21 && n == 2 && out[1] == 0)
    return 0;
  if (type == 22)
    return post_handshake(s, view(out, n));
  if (type != 23 || s->messages.n) {
    s->failed = 1;
    return -3;
  }
  return n;
}
static int install(int fd, Traffic *t, int mode) {
  struct tls12_crypto_info_aes_gcm_128 info = {0};
  info.info.version = TLS_1_3_VERSION;
  info.info.cipher_type = TLS_CIPHER_AES_GCM_128;
  memcpy(info.key, t->aes.rk, 16);
  memcpy(info.salt, t->iv, 4);
  memcpy(info.iv, t->iv + 4, 8);
  hio_put64(info.rec_seq, t->seq);
  int ok = setsockopt(fd, SOL_TLS, mode, &info, sizeof info) == 0;
  hio_wipe(&info, sizeof info);
  return ok;
}
MOONBIT_FFI_EXPORT int tls13_offload(Session *s, int fd) {
  if (fd < 0 || !s->ready || s->failed || s->closed || s->output.n || s->fd >= 0)
    return 0;
  if (setsockopt(fd, IPPROTO_TCP, TCP_ULP, "tls", 4) != 0)
    return 0;
  s->fd = fd;
  s->tx_kernel = install(fd, &s->tx, TLS_TX);
  if (!s->input.n)
    s->rx_kernel = install(fd, &s->rx, TLS_RX);
  if (s->tx_kernel)
    hio_wipe(&s->tx.aes, sizeof(HioAes));
  if (s->rx_kernel)
    hio_wipe(&s->rx.aes, sizeof(HioAes));
  return s->tx_kernel + 2 * s->rx_kernel;
}
// Leave application data in the socket when transitioning to kTLS RX.
MOONBIT_FFI_EXPORT int tls13_recv_handshake(Session *s, int fd) {
  if (s->failed || s->closed || s->ready || fd < 0)
    return -1;
  Buf *b = &s->input;
  size_t end = b->n < 5 ? 5 : 5 + ((unsigned)b->p[3] << 8) + b->p[4];
  if (end <= b->n || end > 16645)
    return -1;
  u8 data[16645];
  ssize_t n;
  do
    n = recv(fd, data, end - b->n, MSG_DONTWAIT);
  while (n < 0 && errno == EINTR);
  if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
    return 0;
  if (n <= 0)
    return -1;
  append(b, data, n);
  return b->bad ? -1 : 1;
}
static int kernel_rekey(Session *s, Traffic *t, int tx) {
  int ok = install(s->fd, t, tx ? TLS_TX : TLS_RX);
  hio_wipe(&t->aes, sizeof t->aes);
  return ok;
}
static int kernel_control(Session *s, u8 *msg, size_t n) {
  union {
    struct cmsghdr hdr;
    u8 data[CMSG_SPACE(1)];
  } control = {0};
  struct iovec v = {msg, n};
  struct msghdr m = {0};
  m.msg_iov = &v;
  m.msg_iovlen = 1;
  m.msg_control = &control;
  m.msg_controllen = sizeof control;
  struct cmsghdr *h = CMSG_FIRSTHDR(&m);
  h->cmsg_level = SOL_TLS;
  h->cmsg_type = TLS_SET_RECORD_TYPE;
  h->cmsg_len = CMSG_LEN(1);
  *CMSG_DATA(h) = 22;
  ssize_t sent;
  do
    sent = sendmsg(s->fd, &m, MSG_NOSIGNAL | MSG_DONTWAIT);
  while (sent < 0 && errno == EINTR);
  if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
    return 0;
  return sent == (ssize_t)n ? 1 : -1;
}

#include <moonbit.h>
#include <stdint.h>
#if defined(__linux__) || defined(__APPLE__)
#include <errno.h>
#include <sys/socket.h>
#include <sys/uio.h>
#endif

// No driver operation owns payload bytes. Return a prefix, zero for
// backpressure, or a negative errno. The caller keeps the view alive.
MOONBIT_FFI_EXPORT int32_t hio_posix_send(int32_t fd, const uint8_t *p,
                                          int32_t off, int32_t len) {
#if defined(MSG_DONTWAIT)
  int flags = MSG_DONTWAIT;
#ifdef MSG_NOSIGNAL
  flags |= MSG_NOSIGNAL;
#endif
  ssize_t n;
  do {
    n = send(fd, p + off, (size_t)len, flags);
  } while (n < 0 && errno == EINTR);
  if (n > 0) return (int32_t)n;
  if (n == 0) return -EPIPE;
  return errno == EAGAIN || errno == EWOULDBLOCK ? 0 : -errno;
#else
  (void)fd; (void)p; (void)off; (void)len;
  return -1;
#endif
}

MOONBIT_FFI_EXPORT int32_t hio_posix_try_send_parts(
    int32_t fd, uint8_t *head, int32_t ho, int32_t hn,
    uint8_t *body, int32_t bo, int32_t bn,
    uint8_t *tail, int32_t to, int32_t tn) {
#if defined(MSG_DONTWAIT)
  struct iovec iov[3];
  int n = 0;
  if (hn) iov[n++] = (struct iovec){head + ho, (size_t)hn};
  if (bn) iov[n++] = (struct iovec){body + bo, (size_t)bn};
  if (tn) iov[n++] = (struct iovec){tail + to, (size_t)tn};
  if (n) {
    struct msghdr msg = {0};
    msg.msg_iov = iov;
    msg.msg_iovlen = n;
#ifdef MSG_NOSIGNAL
    int flags = MSG_NOSIGNAL | MSG_DONTWAIT;
#else
    int flags = MSG_DONTWAIT;
#endif
    ssize_t sent = sendmsg(fd, &msg, flags);
    if (sent > 0) return (int32_t)sent;
  }
#else
  (void)fd; (void)head; (void)ho; (void)hn;
  (void)body; (void)bo; (void)bn; (void)tail; (void)to; (void)tn;
#endif
  return 0;
}

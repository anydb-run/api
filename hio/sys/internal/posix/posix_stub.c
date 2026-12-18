#define _GNU_SOURCE
#include <moonbit.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#if defined(__linux__) || defined(__APPLE__)
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static int posix_set_nonblock_cloexec(int fd) {
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0) return -1;
  if (fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0) return -1;
  int fd_flags = fcntl(fd, F_GETFD, 0);
  if (fd_flags < 0) return -1;
  if (fcntl(fd, F_SETFD, fd_flags | FD_CLOEXEC) != 0) return -1;
  return 0;
}

static moonbit_bytes_t posix_make_cstr_bytes(const char *s) {
  if (!s) return moonbit_make_bytes(0, 0);
  int32_t len = (int32_t)strlen(s);
  moonbit_bytes_t b = moonbit_make_bytes(len, 0);
  if (len > 0) memcpy(b, s, (size_t)len);
  return b;
}

/* ---------- Signals ---------- */

static int g_posix_sig_pipe[2] = { -1, -1 };
static volatile sig_atomic_t g_posix_sig_ready = 0;

static void posix_sig_handler(int signo) {
  uint8_t code = 0;
  if (signo == SIGTERM) code = 1;
  else if (signo == SIGINT) code = 2;
  else if (signo == SIGUSR2) code = 3;
  else if (signo == SIGHUP) code = 4;
  if (code != 0 && g_posix_sig_pipe[1] >= 0) {
    int saved = errno;
    ssize_t unused = write(g_posix_sig_pipe[1], &code, 1);
    (void)unused;
    errno = saved;
  }
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_signal_init(void) {
  (void)signal(SIGPIPE, SIG_IGN);
  if (g_posix_sig_ready) return 0;
#ifdef __linux__
  if (pipe2(g_posix_sig_pipe, O_NONBLOCK | O_CLOEXEC) != 0) return -1;
#else
  if (pipe(g_posix_sig_pipe) != 0) return -1;
  if (posix_set_nonblock_cloexec(g_posix_sig_pipe[0]) != 0 ||
      posix_set_nonblock_cloexec(g_posix_sig_pipe[1]) != 0) {
    close(g_posix_sig_pipe[0]);
    close(g_posix_sig_pipe[1]);
    g_posix_sig_pipe[0] = -1;
    g_posix_sig_pipe[1] = -1;
    return -1;
  }
#endif
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = posix_sig_handler;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESTART;
  (void)sigaction(SIGTERM, &sa, NULL);
  (void)sigaction(SIGINT, &sa, NULL);
  (void)sigaction(SIGUSR2, &sa, NULL);
  (void)sigaction(SIGHUP, &sa, NULL);
  g_posix_sig_ready = 1;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_signal_poll(void) {
  if (g_posix_sig_pipe[0] < 0) return 0;
  uint8_t code = 0;
  ssize_t n = read(g_posix_sig_pipe[0], &code, 1);
  return n == 1 ? (int32_t)code : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_signal_fd(void) {
  return (int32_t)g_posix_sig_pipe[0];
}

/* ---------- SCM_RIGHTS UDS Handover ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_bind(const uint8_t *path, int32_t path_len) {
  struct sockaddr_un addr;
  if (path_len <= 0 || path_len >= (int32_t)sizeof(addr.sun_path)) return -1;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  memcpy(addr.sun_path, path, (size_t)path_len);
  addr.sun_path[path_len] = '\0';
  (void)unlink(addr.sun_path);
#ifdef SOCK_NONBLOCK
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (fd < 0) return -1;
#else
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  if (posix_set_nonblock_cloexec(fd) != 0) {
    close(fd);
    return -1;
  }
#endif
  if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
    close(fd);
    return -1;
  }
  return (int32_t)fd;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_accept_send_fd(int32_t uds_fd, int32_t listen_fd) {
#ifdef __linux__
  int cfd = accept4(uds_fd, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);
  if (cfd < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return -1;
    return -2;
  }
#else
  int cfd = accept(uds_fd, NULL, NULL);
  if (cfd < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return -1;
    return -2;
  }
  if (posix_set_nonblock_cloexec(cfd) != 0) {
    close(cfd);
    return -2;
  }
#endif
#ifdef SO_NOSIGPIPE
  int one = 1;
  (void)setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
  char payload = 'F';
  struct iovec iov = { &payload, 1 };
  union {
    char buf[CMSG_SPACE(sizeof(int))];
    struct cmsghdr align;
  } ctrl;
  memset(&ctrl, 0, sizeof(ctrl));
  struct msghdr msg;
  memset(&msg, 0, sizeof(msg));
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = ctrl.buf;
  msg.msg_controllen = sizeof(ctrl.buf);
  struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
  cmsg->cmsg_level = SOL_SOCKET;
  cmsg->cmsg_type = SCM_RIGHTS;
  cmsg->cmsg_len = CMSG_LEN(sizeof(int));
  int sfd = (int)listen_fd;
  memcpy(CMSG_DATA(cmsg), &sfd, sizeof(int));
#ifdef MSG_NOSIGNAL
  ssize_t sent = sendmsg(cfd, &msg, MSG_NOSIGNAL);
#else
  ssize_t sent = sendmsg(cfd, &msg, 0);
#endif
  if (sent <= 0) {
    close(cfd);
    return -2;
  }
  return (int32_t)cfd;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_poll_ack(int32_t conn_fd) {
  char b = 0;
  ssize_t n = read(conn_fd, &b, 1);
  if (n == 1) return 1;
  if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) return 0;
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_connect(const uint8_t *path, int32_t path_len) {
  struct sockaddr_un addr;
  if (path_len <= 0 || path_len >= (int32_t)sizeof(addr.sun_path)) return -1;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  memcpy(addr.sun_path, path, (size_t)path_len);
  addr.sun_path[path_len] = '\0';
#ifdef SOCK_CLOEXEC
  int cfd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
#else
  int cfd = socket(AF_UNIX, SOCK_STREAM, 0);
#endif
  if (cfd < 0) return -1;
#ifdef SO_NOSIGPIPE
  int one = 1;
  (void)setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
  if (connect(cfd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
    close(cfd);
    return -1;
  }
  if (posix_set_nonblock_cloexec(cfd) != 0) {
    close(cfd);
    return -1;
  }
  return (int32_t)cfd;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_poll_recv_fd(int32_t cfd) {
  char payload = 0;
  struct iovec iov = { &payload, 1 };
  union {
    char buf[CMSG_SPACE(sizeof(int))];
    struct cmsghdr align;
  } ctrl;
  memset(&ctrl, 0, sizeof(ctrl));
  struct msghdr msg;
  memset(&msg, 0, sizeof(msg));
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = ctrl.buf;
  msg.msg_controllen = sizeof(ctrl.buf);
  ssize_t n = recvmsg(cfd, &msg, 0);
  if (n < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return -1;
    return -2;
  }
  if (n == 0) return -2;
  int recv_fd = -1;
  for (struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg); cmsg != NULL; cmsg = CMSG_NXTHDR(&msg, cmsg)) {
    if (cmsg->cmsg_level == SOL_SOCKET && cmsg->cmsg_type == SCM_RIGHTS &&
        cmsg->cmsg_len >= CMSG_LEN(sizeof(int))) {
      memcpy(&recv_fd, CMSG_DATA(cmsg), sizeof(int));
      break;
    }
  }
  if (recv_fd < 0 || posix_set_nonblock_cloexec(recv_fd) != 0) {
    if (recv_fd >= 0) close(recv_fd);
    return -2;
  }
  return (int32_t)recv_fd;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_uds_send_ack(int32_t conn_fd) {
  if (conn_fd < 0) return 0;
  char ack = 'A';
#ifdef MSG_NOSIGNAL
  ssize_t unused = send(conn_fd, &ack, 1, MSG_NOSIGNAL);
#else
  ssize_t unused = send(conn_fd, &ack, 1, 0);
#endif
  (void)unused;
  close(conn_fd);
  return 0;
}

/* ---------- Files / Process / sd_notify ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_posix_unlink_path(const uint8_t *path, int32_t path_len) {
  char buf[256];
  if (path_len <= 0 || path_len >= (int32_t)sizeof(buf)) return -1;
  memcpy(buf, path, (size_t)path_len);
  buf[path_len] = '\0';
  return (int32_t)unlink(buf);
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_fd_close(int32_t fd) {
  if (fd >= 0) close(fd);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_sd_notify(const uint8_t *state, int32_t state_len) {
  const char *sock_path = getenv("NOTIFY_SOCKET");
  if (!sock_path || !sock_path[0] || state_len <= 0) return 0;
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  size_t path_len = strlen(sock_path);
  if (path_len >= sizeof(addr.sun_path)) return -1;
  memcpy(addr.sun_path, sock_path, path_len);
  socklen_t addr_len = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + path_len);
  if (sock_path[0] == '@') addr.sun_path[0] = '\0';
#ifdef SOCK_CLOEXEC
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
#else
  int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
  if (fd >= 0 && posix_set_nonblock_cloexec(fd) != 0) {
    close(fd);
    return -1;
  }
#endif
  if (fd < 0) return -1;
  ssize_t sent = sendto(fd, state, (size_t)state_len, 0, (struct sockaddr *)&addr, addr_len);
  close(fd);
  return sent >= 0 ? 0 : -1;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_fork(void) {
  fflush(NULL);
  return (int32_t)fork();
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_waitpid(int32_t pid) {
  int st = 0;
  pid_t r;
  do {
    r = waitpid((pid_t)pid, &st, 0);
  } while (r < 0 && errno == EINTR);
  if (r < 0) return -1;
  if (WIFEXITED(st)) return WEXITSTATUS(st);
  if (WIFSIGNALED(st)) return 128 + WTERMSIG(st);
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_kill_pid(int32_t pid, int32_t sig) {
  return (int32_t)kill((pid_t)pid, (int)sig);
}

MOONBIT_FFI_EXPORT
void hio_posix_exit_process(int32_t code) {
  _exit((int)code);
}

/* ---------- Listen / Port ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_posix_tcp_listen(const uint8_t *host, int32_t host_len, int32_t port,
                             int32_t reuse_addr, int32_t reuse_port, int32_t nodelay,
                             int32_t snd_buf, int32_t rcv_buf, int32_t v6_only,
                             int32_t defer_accept, int32_t *err_out) {
  char host_buf[256];
  if (host_len < 0 || host_len >= (int32_t)sizeof(host_buf)) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }
  if (host_len == 0) {
    strcpy(host_buf, "0.0.0.0");
  } else {
    memcpy(host_buf, host, (size_t)host_len);
    host_buf[host_len] = '\0';
  }
  char port_buf[16];
  snprintf(port_buf, sizeof(port_buf), "%d", (int)port);

  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_flags = AI_PASSIVE;
  struct addrinfo *res = NULL;
  if (getaddrinfo(host_buf, port_buf, &hints, &res) != 0 || !res) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }

  int fd = -1;
  int last_err = EADDRNOTAVAIL;
  for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
#ifdef SOCK_NONBLOCK
    fd = socket(p->ai_family, p->ai_socktype | SOCK_NONBLOCK | SOCK_CLOEXEC, p->ai_protocol);
    if (fd < 0) {
      last_err = errno;
      continue;
    }
#else
    fd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
    if (fd < 0) {
      last_err = errno;
      continue;
    }
    if (posix_set_nonblock_cloexec(fd) != 0) {
      last_err = errno;
      close(fd);
      fd = -1;
      continue;
    }
#endif
    int one = 1;
    if (reuse_addr) (void)setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
#ifdef SO_REUSEPORT
    if (reuse_port) (void)setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, sizeof(one));
#else
    (void)reuse_port;
#endif
#ifdef SO_NOSIGPIPE
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
    if (nodelay) (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    if (snd_buf > 0) (void)setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &snd_buf, sizeof(snd_buf));
    if (rcv_buf > 0) (void)setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcv_buf, sizeof(rcv_buf));
    if (p->ai_family == AF_INET6 && v6_only >= 0) {
      int v = v6_only ? 1 : 0;
      (void)setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v, sizeof(v));
    }
#ifdef TCP_DEFER_ACCEPT
    if (defer_accept > 0) {
      (void)setsockopt(fd, IPPROTO_TCP, TCP_DEFER_ACCEPT, &defer_accept, sizeof(defer_accept));
    }
#else
    (void)defer_accept;
#endif
    if (bind(fd, p->ai_addr, p->ai_addrlen) == 0 && listen(fd, 1024) == 0) {
      break;
    }
    last_err = errno;
    close(fd);
    fd = -1;
  }
  freeaddrinfo(res);
  if (fd < 0 && err_out) *err_out = last_err;
  return (int32_t)fd;
}

MOONBIT_FFI_EXPORT
int32_t hio_posix_tcp_local_port(int32_t fd) {
  struct sockaddr_storage ss;
  socklen_t len = sizeof(ss);
  if (getsockname(fd, (struct sockaddr *)&ss, &len) != 0) return -1;
  if (ss.ss_family == AF_INET) {
    return (int32_t)ntohs(((struct sockaddr_in *)&ss)->sin_port);
  }
  if (ss.ss_family == AF_INET6) {
    return (int32_t)ntohs(((struct sockaddr_in6 *)&ss)->sin6_port);
  }
  return -1;
}

/* ---------- Errno Mapping ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_posix_errno_kind(int32_t e) {
  if (e < 0) e = -e;
  switch (e) {
    case ETIMEDOUT: return 0;
    case EINTR: return 1;
    case EAGAIN:
#if EWOULDBLOCK != EAGAIN
    case EWOULDBLOCK:
#endif
    case EINPROGRESS: return 2;
    case ENOENT: return 3;
    case EACCES:
    case EPERM: return 4;
    case ECONNREFUSED: return 5;
    case ECONNRESET: return 6;
    case ECONNABORTED: return 7;
    case EPIPE: return 8;
    case EADDRINUSE: return 9;
    case EADDRNOTAVAIL: return 10;
    case EINVAL:
    case EBADF:
    case ENOTSOCK: return 11;
    case ENOSYS:
    case EOPNOTSUPP:
#if defined(ENOTSUP) && ENOTSUP != EOPNOTSUPP
    case ENOTSUP:
#endif
      return 12;
    default: return 14;
  }
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_posix_strerror(int32_t e) {
  if (e < 0) e = -e;
  return posix_make_cstr_bytes(strerror(e));
}

#else /* non-POSIX (Windows) */

MOONBIT_FFI_EXPORT int32_t hio_posix_signal_init(void) { return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_signal_poll(void) { return 0; }
MOONBIT_FFI_EXPORT int32_t hio_posix_signal_fd(void) { return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_bind(const uint8_t *p, int32_t l) { (void)p; (void)l; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_accept_send_fd(int32_t u, int32_t f) { (void)u; (void)f; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_poll_ack(int32_t c) { (void)c; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_connect(const uint8_t *p, int32_t l) { (void)p; (void)l; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_poll_recv_fd(int32_t c) { (void)c; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_uds_send_ack(int32_t c) { (void)c; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_unlink_path(const uint8_t *p, int32_t l) { (void)p; (void)l; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_fd_close(int32_t fd) { (void)fd; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_sd_notify(const uint8_t *s, int32_t l) { (void)s; (void)l; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_fork(void) { return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_waitpid(int32_t pid) { (void)pid; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_kill_pid(int32_t pid, int32_t sig) { (void)pid; (void)sig; return -1; }
MOONBIT_FFI_EXPORT void hio_posix_exit_process(int32_t code) { (void)code; }
MOONBIT_FFI_EXPORT int32_t hio_posix_tcp_listen(const uint8_t *h, int32_t hl, int32_t p, int32_t ra, int32_t rp,
                                                int32_t nd, int32_t sb, int32_t rb, int32_t v6, int32_t da, int32_t *e) {
  (void)h; (void)hl; (void)p; (void)ra; (void)rp; (void)nd; (void)sb; (void)rb; (void)v6; (void)da;
  if (e) *e = 95; return -1;
}
MOONBIT_FFI_EXPORT int32_t hio_posix_tcp_local_port(int32_t fd) { (void)fd; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_posix_errno_kind(int32_t e) { (void)e; return 12; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_posix_strerror(int32_t e) { (void)e; return moonbit_make_bytes(0, 0); }

#endif

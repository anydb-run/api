#ifndef HIO_QUIC_WORKER_H
#define HIO_QUIC_WORKER_H
#include "control.h"
#include <sys/time.h>

// Used only during worker startup. The lease stays open until udp_close;
// all subsequent packet I/O goes directly to the worker socket.
static int join_router(Udp *u, const struct sockaddr *address, int index, int workers) {
  struct sockaddr_un name;
  socklen_t size = hio_router_name(&name, address, geteuid());
  if (!size || workers > HIO_BANK_SIZE || index < 0 || index >= workers)
    return 0;
  int control = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
  if (control < 0)
    return 0;
  int udp = -1;
  struct timeval timeout = {.tv_sec = 15};
  struct {
    pid_t pid;
    uid_t uid;
    gid_t gid;
  } cred;
  socklen_t len = sizeof cred;
  if (setsockopt(control, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) ||
      setsockopt(control, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof timeout) ||
      connect(control, (struct sockaddr *)&name, size) ||
      getsockopt(control, SOL_SOCKET, SO_PEERCRED, &cred, &len) || len != sizeof cred ||
      (cred.uid != 0 && cred.uid != geteuid()))
    goto fail;
  HioJoin req = {workers == 1 ? getpid() : getppid(), index, workers};
  if (send(control, &req, sizeof req, MSG_NOSIGNAL) != sizeof req)
    goto fail;
  uint32_t slot;
  union {
    struct cmsghdr align;
    char data[CMSG_SPACE(sizeof(int))];
  } ancillary = {0};
  struct iovec iov = {&slot, sizeof slot};
  struct msghdr msg = {.msg_iov = &iov,
                       .msg_iovlen = 1,
                       .msg_control = ancillary.data,
                       .msg_controllen = sizeof ancillary.data};
  ssize_t n = recvmsg(control, &msg, MSG_CMSG_CLOEXEC);
  struct cmsghdr *c = CMSG_FIRSTHDR(&msg);
  if (n <= 0 || !c || c->cmsg_level != SOL_SOCKET || c->cmsg_type != SCM_RIGHTS ||
      c->cmsg_len != CMSG_LEN(sizeof udp))
    goto fail;
  memcpy(&udp, CMSG_DATA(c), sizeof udp);
  char ack;
  if (n != sizeof slot || (msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC)) || slot >= HIO_SLOTS ||
      slot % HIO_BANK_SIZE != (unsigned)index || send(control, "R", 1, MSG_NOSIGNAL) != 1 ||
      recv(control, &ack, 1, 0) != 1 || ack != 'A')
    goto fail;
  u->fd = udp;
  u->lease = control + 1;
  u->slot = slot;
  return 1;
fail:
  if (udp >= 0)
    close(udp);
  close(control);
  return 0;
}
#endif

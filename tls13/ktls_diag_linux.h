// Diagnostic only. Request one TCP socket by tuple and SO_COOKIE. No
// dump, key export, cached classification or per-record system calls.
#include <stdint.h>
#include <string.h>
#include <linux/inet_diag.h>
#include <linux/rtnetlink.h>
#include <linux/sock_diag.h>
#include <linux/tls.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

static const struct rtattr *attribute(const void *p, int n, int id) {
  const struct rtattr *a = p;
  for (; RTA_OK(a, n); a = RTA_NEXT(a, n))
    if ((a->rta_type & NLA_TYPE_MASK) == id)
      return a;
  return NULL;
}
static int record_path(const struct rtattr *tls, int id) {
  const struct rtattr *attr = attribute(RTA_DATA(tls), RTA_PAYLOAD(tls), id);
  uint16_t conf;
  if (!attr || RTA_PAYLOAD(attr) != sizeof conf)
    return 0;
  memcpy(&conf, RTA_DATA(attr), sizeof conf);
  if (conf == TLS_CONF_HW || conf == TLS_CONF_HW_RECORD)
    return 2;
  return conf == TLS_CONF_SW ? 1 : 0;
}
static int parse_paths(const struct nlmsghdr *msg, unsigned size,
                       const struct inet_diag_sockid *id) {
  if (!NLMSG_OK(msg, size) || msg->nlmsg_type != SOCK_DIAG_BY_FAMILY ||
      msg->nlmsg_len < NLMSG_LENGTH(sizeof(struct inet_diag_msg)))
    return 0;
  const struct inet_diag_msg *tcp = NLMSG_DATA(msg);
  if (memcmp(tcp->id.idiag_cookie, id->idiag_cookie, sizeof id->idiag_cookie))
    return 0;
  const struct rtattr *ulp =
      attribute(tcp + 1, NLMSG_PAYLOAD(msg, sizeof *tcp), INET_DIAG_ULP_INFO);
  if (!ulp)
    return 0;
  const struct rtattr *tls = attribute(RTA_DATA(ulp), RTA_PAYLOAD(ulp), INET_ULP_INFO_TLS);
  if (!tls)
    return 0;
  return record_path(tls, TLS_INFO_TXCONF) | (record_path(tls, TLS_INFO_RXCONF) << 2);
}
static int kernel_paths(int fd) {
  struct sockaddr_storage local, remote;
  socklen_t len = sizeof local;
  if (getsockname(fd, (struct sockaddr *)&local, &len))
    return 0;
  len = sizeof remote;
  if (getpeername(fd, (struct sockaddr *)&remote, &len))
    return 0;
  uint64_t cookie;
  len = sizeof cookie;
  if (getsockopt(fd, SOL_SOCKET, SO_COOKIE, &cookie, &len) || len != sizeof cookie)
    return 0;
  struct {
    struct nlmsghdr hdr;
    struct inet_diag_req_v2 req;
  } q = {0};
  q.hdr.nlmsg_len = sizeof q;
  q.hdr.nlmsg_type = SOCK_DIAG_BY_FAMILY;
  q.hdr.nlmsg_flags = NLM_F_REQUEST;
  q.req.sdiag_family = local.ss_family;
  q.req.sdiag_protocol = IPPROTO_TCP;
  q.req.idiag_ext = 1 << (INET_DIAG_INFO - 1);
  struct inet_diag_sockid *id = &q.req.id;
  id->idiag_cookie[0] = (uint32_t)cookie;
  id->idiag_cookie[1] = cookie >> 32;
  if (local.ss_family == AF_INET) {
    const struct sockaddr_in *a = (const void *)&local, *b = (const void *)&remote;
    id->idiag_src[0] = a->sin_addr.s_addr;
    id->idiag_dst[0] = b->sin_addr.s_addr;
    id->idiag_sport = a->sin_port;
    id->idiag_dport = b->sin_port;
  } else if (local.ss_family == AF_INET6) {
    const struct sockaddr_in6 *a = (const void *)&local, *b = (const void *)&remote;
    memcpy(id->idiag_src, &a->sin6_addr, 16);
    memcpy(id->idiag_dst, &b->sin6_addr, 16);
    id->idiag_sport = a->sin6_port;
    id->idiag_dport = b->sin6_port;
    id->idiag_if = b->sin6_scope_id;
  } else
    return 0;
  int sock = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC | SOCK_NONBLOCK, NETLINK_SOCK_DIAG);
  if (sock < 0)
    return 0;
  struct sockaddr_nl kernel = {.nl_family = AF_NETLINK};
  int result = 0;
  if (sendto(sock, &q, sizeof q, 0, (struct sockaddr *)&kernel, sizeof kernel) == sizeof q) {
    union {
      struct nlmsghdr hdr;
      unsigned char data[4096];
    } reply;
    len = sizeof kernel;
    int n = recvfrom(sock, reply.data, sizeof reply.data, 0, (struct sockaddr *)&kernel, &len);
    if (n > 0 && !kernel.nl_pid)
      result = parse_paths(&reply.hdr, n, id);
  }
  close(sock);
  return result;
}

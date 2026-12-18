#ifndef ANYDB_QUIC_UDP_H
#define ANYDB_QUIC_UDP_H
#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif
#if defined(__APPLE__) && !defined(__APPLE_USE_RFC_3542)
#define __APPLE_USE_RFC_3542 1
#endif
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
typedef SOCKET Socket;
#define BAD_FD INVALID_SOCKET
#else
#include <netdb.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <time.h>
typedef int Socket;
#define BAD_FD (-1)
#endif
#include "../tls13/engine.h"
#include "pmtu.h"
#include <stdio.h>

typedef struct {
  struct sockaddr_storage addr;
  socklen_t len;
} Address;
#ifdef __linux__
#define UDP_BATCH 16
typedef struct UdpRx UdpRx;
typedef struct {
  u8 data[1536];
  unsigned n;
} UdpPayload;
#else
#define UDP_BATCH 1
#endif
typedef struct {
  Socket fd;
  int no_frag;
  int lease; // control fd + 1, zero for a dedicated UDP port
  unsigned slot;
#ifdef __linux__
  UdpPayload tx[UDP_BATCH];
  UdpRx *rx;
  int gso_disabled;
#endif
#ifdef _WIN32
  HMODULE dll;
  int started;
  int(WSAAPI *startup)(WORD, LPWSADATA);
  int(WSAAPI *cleanup)(void);
  int(WSAAPI *setsockopt)(SOCKET, int, int, const char *, int);
  int(WSAAPI *error)(void);
  SOCKET(WSAAPI *open)(int, int, int);
  int(WSAAPI *bind)(SOCKET, const struct sockaddr *, int);
  int(WSAAPI *getsockname)(SOCKET, struct sockaddr *, int *);
  int(WSAAPI *ioctl)(SOCKET, long, u_long *);
  int(WSAAPI *close)(SOCKET);
  int(WSAAPI *sendto)(SOCKET, const char *, int, int, const struct sockaddr *, int);
  int(WSAAPI *recvfrom)(SOCKET, char *, int, int, struct sockaddr *, int *);
  int(WSAAPI *getaddrinfo)(const char *, const char *, const struct addrinfo *, struct addrinfo **);
  void(WSAAPI *freeaddrinfo)(struct addrinfo *);
  const char *(WSAAPI *inet_ntop)(int, const void *, char *, size_t);
#endif
} Udp;
#ifdef __linux__
#include "linux/worker.h"
#include "udp_linux.h"
#endif
#ifdef _WIN32
#define NET(fn) u->fn
#else
#define NET(fn) fn
#endif
static u64 clock_ms(void) {
#ifdef _WIN32
  return GetTickCount64();
#else
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (u64)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
#endif
}
static void udp_close(Udp *u) {
  if (u->fd != BAD_FD)
    NET(close)(u->fd);
  u->fd = BAD_FD;
#ifdef __linux__
  free(u->rx);
  u->rx = NULL;
  if (u->lease)
    close(u->lease - 1);
  u->lease = 0;
#endif
#ifdef _WIN32
  if (u->started)
    u->cleanup();
  if (u->dll)
    FreeLibrary(u->dll);
  u->started = 0;
  u->dll = NULL;
#endif
}
// Only raise the path limit if a successful probe cannot be the result
// of IP fragmentation. Setting the policy once avoids per-packet options.
static int udp_no_frag(Udp *u, int family) {
  int v6 = family == AF_INET6, level = v6 ? IPPROTO_IPV6 : IPPROTO_IP, flag = 1;
#if defined(__linux__)
  int option = v6 ? IPV6_MTU_DISCOVER : IP_MTU_DISCOVER;
  flag = v6 ? IPV6_PMTUDISC_PROBE : IP_PMTUDISC_PROBE;
#elif defined(_WIN32)
  int option = v6 ? IPV6_DONTFRAG : IP_DONTFRAGMENT;
#elif defined(IP_DONTFRAG) && defined(IPV6_DONTFRAG)
  int option = v6 ? IPV6_DONTFRAG : IP_DONTFRAG;
#else
  return 0;
#endif
#if defined(__linux__) || defined(_WIN32) || (defined(IP_DONTFRAG) && defined(IPV6_DONTFRAG))
  return NET(setsockopt)(u->fd, level, option, (const char *)&flag, sizeof flag) == 0;
#endif
}
static int udp_open(Udp *u, const char *host, int port, int index, int workers) {
  u->fd = BAD_FD;
#ifndef __linux__
  (void)index;
  (void)workers;
#endif
#ifdef _WIN32
  u->dll = LoadLibraryExW(L"ws2_32.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!u->dll)
    return 0;
#define LINK(member, name)                                                                         \
  if (!(u->member = (void *)GetProcAddress(u->dll, #name)))                                        \
  return 0
  LINK(startup, WSAStartup);
  LINK(cleanup, WSACleanup);
  LINK(setsockopt, setsockopt);
  LINK(error, WSAGetLastError);
  LINK(open, socket);
  LINK(bind, bind);
  LINK(getsockname, getsockname);
  LINK(ioctl, ioctlsocket);
  LINK(close, closesocket);
  LINK(sendto, sendto);
  LINK(recvfrom, recvfrom);
  LINK(getaddrinfo, getaddrinfo);
  LINK(freeaddrinfo, freeaddrinfo);
  LINK(inet_ntop, inet_ntop);
#undef LINK
  WSADATA w;
  if (u->startup(MAKEWORD(2, 2), &w))
    return 0;
  u->started = 1;
#endif
  struct addrinfo hints = {0}, *ai = NULL;
  hints.ai_socktype = SOCK_DGRAM;
  hints.ai_flags = AI_PASSIVE;
  char service[16];
  snprintf(service, sizeof service, "%d", port);
  if (NET(getaddrinfo)(*host ? host : NULL, service, &hints, &ai))
    return 0;
  for (struct addrinfo *p = ai; p; p = p->ai_next) {
#ifdef __linux__
    if (workers > 1) {
      if (join_router(u, p->ai_addr, index, workers)) {
        u->no_frag = udp_no_frag(u, p->ai_family);
        break;
      }
      continue;
    }
#endif
#ifdef _WIN32
    Socket fd = u->open(p->ai_family, SOCK_DGRAM, 0);
    u_long one = 1;
    if (fd == BAD_FD)
      continue;
    int ok = u->ioctl(fd, FIONBIO, &one) == 0;
#else
    Socket fd = socket(p->ai_family, SOCK_DGRAM, 0);
    if (fd == BAD_FD)
      continue;
    int ok = fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 && fcntl(fd, F_SETFL, O_NONBLOCK) == 0;
#endif
    if (ok && NET(bind)(fd, p->ai_addr, (int)p->ai_addrlen) == 0) {
      u->fd = fd;
      u->no_frag = udp_no_frag(u, p->ai_family);
      break;
    }
    NET(close)(fd);
  }
  NET(freeaddrinfo)(ai);
#ifdef __linux__
  if (u->fd != BAD_FD)
    udp_rx_init(u);
#endif
  return u->fd != BAD_FD;
}
// The caller supplies MAX_UDP+1 writable bytes. A batch receiver returns
// a borrowed slot instead. Callers finish decoding before reading again.
static inline int udp_next(Udp *u, Address *a, u8 **buf) {
#ifdef __linux__
  if (u->rx)
    return udp_recv_batch(u, a, buf);
#endif
  memset(a, 0, sizeof *a);
  a->len = sizeof a->addr;
  return (int)NET(recvfrom)(u->fd, (char *)*buf, MAX_UDP + 1, 0, (struct sockaddr *)&a->addr,
                            &a->len);
}
static int udp_send(Udp *u, const Address *a, const u8 *p, int n) {
  if (NET(sendto)(u->fd, (const char *)p, n, 0, (const struct sockaddr *)&a->addr, a->len) == n)
    return 1;
#ifdef _WIN32
  return u->error() == WSAEMSGSIZE ? -1 : 0;
#else
  return errno == EMSGSIZE ? -1 : 0;
#endif
}
static void udp_peer(Udp *u, const Address *a, char *s) {
  (void)u;
  int f = a->addr.ss_family;
  const void *p = f == AF_INET ? (const void *)&((const struct sockaddr_in *)&a->addr)->sin_addr
                               : (const void *)&((const struct sockaddr_in6 *)&a->addr)->sin6_addr;
  NET(inet_ntop)(f, p, s, INET6_ADDRSTRLEN);
}
static int udp_port(Udp *u) {
  Address a = {0};
  a.len = sizeof a.addr;
  if (NET(getsockname)(u->fd, (struct sockaddr *)&a.addr, &a.len))
    return -1;
  const u8 *port = a.addr.ss_family == AF_INET
                       ? (const u8 *)&((struct sockaddr_in *)&a.addr)->sin_port
                       : (const u8 *)&((struct sockaddr_in6 *)&a.addr)->sin6_port;
  return port[0] * 256 + port[1];
}
#undef NET
#endif

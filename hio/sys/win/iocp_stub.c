#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <moonbit.h>

#if defined(_WIN32)

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdio.h>

MOONBIT_FFI_EXPORT
int32_t hio_win_is_host(void) {
  return 1;
}

/* ---------- Dynamic Winsock2 & Kernel32 Loading (Zero extra link flags) ---------- */

typedef int (WSAAPI *pfn_WSAStartup)(WORD, LPWSADATA);
typedef SOCKET (WSAAPI *pfn_WSASocketW)(int, int, int, LPWSAPROTOCOL_INFOW, GROUP, DWORD);
typedef int (WSAAPI *pfn_closesocket)(SOCKET);
typedef int (WSAAPI *pfn_bind)(SOCKET, const struct sockaddr *, int);
typedef int (WSAAPI *pfn_listen)(SOCKET, int);
typedef int (WSAAPI *pfn_ioctlsocket)(SOCKET, long, u_long *);
typedef int (WSAAPI *pfn_setsockopt)(SOCKET, int, int, const char *, int);
typedef int (WSAAPI *pfn_getsockopt)(SOCKET, int, int, char *, int *);
typedef int (WSAAPI *pfn_getsockname)(SOCKET, struct sockaddr *, int *);
typedef int (WSAAPI *pfn_getaddrinfo)(const char *, const char *, const struct addrinfo *, struct addrinfo **);
typedef void (WSAAPI *pfn_freeaddrinfo)(struct addrinfo *);
typedef const char *(WSAAPI *pfn_inet_ntop)(int, const void *, char *, size_t);
typedef u_short (WSAAPI *pfn_ntohs)(u_short);
typedef int (WSAAPI *pfn_WSAIoctl)(SOCKET, DWORD, LPVOID, DWORD, LPVOID, DWORD, LPDWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
typedef int (WSAAPI *pfn_WSARecv)(SOCKET, LPWSABUF, DWORD, LPDWORD, LPDWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
typedef int (WSAAPI *pfn_WSASend)(SOCKET, LPWSABUF, DWORD, LPDWORD, DWORD, LPWSAOVERLAPPED, LPWSAOVERLAPPED_COMPLETION_ROUTINE);
typedef BOOL (WSAAPI *pfn_WSAGetOverlappedResult)(SOCKET, LPWSAOVERLAPPED, LPDWORD, BOOL, LPDWORD);
typedef int (WSAAPI *pfn_WSADuplicateSocketW)(SOCKET, DWORD, LPWSAPROTOCOL_INFOW);
typedef int (WSAAPI *pfn_WSAGetLastError)(void);

typedef BOOL (PASCAL *pfn_AcceptEx)(SOCKET, SOCKET, PVOID, DWORD, DWORD, DWORD, LPDWORD, LPOVERLAPPED);
typedef BOOL (PASCAL *pfn_ConnectEx)(SOCKET, const struct sockaddr *, int, PVOID, DWORD, LPDWORD, LPOVERLAPPED);
typedef void (PASCAL *pfn_GetAcceptExSockaddrs)(PVOID, DWORD, DWORD, DWORD, struct sockaddr **, LPINT, struct sockaddr **, LPINT);

typedef BOOL (WINAPI *pfn_GetLogicalProcessorInformationEx)(LOGICAL_PROCESSOR_RELATIONSHIP, PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX, PDWORD);
typedef BOOL (WINAPI *pfn_GetProcessGroupAffinity)(HANDLE, PUSHORT, PUSHORT);
typedef BOOL (WINAPI *pfn_SetThreadGroupAffinity)(HANDLE, const GROUP_AFFINITY *, PGROUP_AFFINITY);
typedef BOOL (WINAPI *pfn_GetThreadGroupAffinity)(HANDLE, PGROUP_AFFINITY);
typedef void (WINAPI *pfn_GetCurrentProcessorNumberEx)(PPROCESSOR_NUMBER);
typedef BOOL (WINAPI *pfn_GetQueuedCompletionStatusEx)(HANDLE, LPOVERLAPPED_ENTRY, ULONG, PULONG, DWORD, BOOL);
typedef BOOL (WINAPI *pfn_CancelIoEx)(HANDLE, LPOVERLAPPED);
typedef BOOL (WINAPI *pfn_SetFileCompletionNotificationModes)(HANDLE, UCHAR);

static HMODULE g_ws2 = NULL;
static volatile LONG g_wsa_inited = 0;

static pfn_WSAStartup fn_WSAStartup = NULL;
static pfn_WSASocketW fn_WSASocketW = NULL;
static pfn_closesocket fn_closesocket = NULL;
static pfn_bind fn_bind = NULL;
static pfn_listen fn_listen = NULL;
static pfn_ioctlsocket fn_ioctlsocket = NULL;
static pfn_setsockopt fn_setsockopt = NULL;
static pfn_getsockopt fn_getsockopt = NULL;
static pfn_getsockname fn_getsockname = NULL;
static pfn_getaddrinfo fn_getaddrinfo = NULL;
static pfn_freeaddrinfo fn_freeaddrinfo = NULL;
static pfn_inet_ntop fn_inet_ntop = NULL;
static pfn_ntohs fn_ntohs = NULL;
static pfn_WSAIoctl fn_WSAIoctl = NULL;
static pfn_WSARecv fn_WSARecv = NULL;
static pfn_WSASend fn_WSASend = NULL;
static pfn_WSAGetOverlappedResult fn_WSAGetOverlappedResult = NULL;
static pfn_WSADuplicateSocketW fn_WSADuplicateSocketW = NULL;
static pfn_WSAGetLastError fn_WSAGetLastError = NULL;

static pfn_AcceptEx fn_AcceptEx = NULL;
static pfn_ConnectEx fn_ConnectEx = NULL;
static pfn_GetAcceptExSockaddrs fn_GetAcceptExSockaddrs = NULL;

static pfn_GetLogicalProcessorInformationEx fn_GetLogicalProcessorInformationEx = NULL;
static pfn_GetProcessGroupAffinity fn_GetProcessGroupAffinity = NULL;
static pfn_SetThreadGroupAffinity fn_SetThreadGroupAffinity = NULL;
static pfn_GetThreadGroupAffinity fn_GetThreadGroupAffinity = NULL;
static pfn_GetCurrentProcessorNumberEx fn_GetCurrentProcessorNumberEx = NULL;
static pfn_GetQueuedCompletionStatusEx fn_GetQueuedCompletionStatusEx = NULL;
static pfn_CancelIoEx fn_CancelIoEx = NULL;
static pfn_SetFileCompletionNotificationModes fn_SetFileCompletionNotificationModes = NULL;

static const GUID HIO_WSAID_ACCEPTEX =
    {0xb5367df1, 0xcbac, 0x11cf, {0x95, 0xca, 0x00, 0x80, 0x5f, 0x48, 0xa1, 0x92}};
static const GUID HIO_WSAID_CONNECTEX =
    {0x25a207b9, 0xddf3, 0x4660, {0x8e, 0xe9, 0x76, 0xe5, 0x8c, 0x74, 0x06, 0x3e}};
static const GUID HIO_WSAID_GETACCEPTEXSOCKADDRS =
    {0xb5367df2, 0xcbac, 0x11cf, {0x95, 0xca, 0x00, 0x80, 0x5f, 0x48, 0xa1, 0x92}};

#ifndef SO_UPDATE_ACCEPT_CONTEXT
#define SO_UPDATE_ACCEPT_CONTEXT 0x700B
#endif
#ifndef SO_UPDATE_CONNECT_CONTEXT
#define SO_UPDATE_CONNECT_CONTEXT 0x7010
#endif
#ifndef SIO_GET_EXTENSION_FUNCTION_POINTER
#define SIO_GET_EXTENSION_FUNCTION_POINTER 0xC8000006
#endif
#ifndef FILE_SKIP_COMPLETION_PORT_ON_SUCCESS
#define FILE_SKIP_COMPLETION_PORT_ON_SUCCESS 0x1
#endif
#ifndef FILE_SKIP_SET_EVENT_ON_HANDLE
#define FILE_SKIP_SET_EVENT_ON_HANDLE 0x2
#endif

static void ensure_kernel32_loaded(void) {
  static volatile LONG loaded = 0;
  if (InterlockedCompareExchange(&loaded, 0, 0) != 0) return;
  HMODULE k32 = GetModuleHandleA("kernel32.dll");
  if (k32) {
    fn_GetLogicalProcessorInformationEx = (pfn_GetLogicalProcessorInformationEx)(void *)GetProcAddress(k32, "GetLogicalProcessorInformationEx");
    fn_GetProcessGroupAffinity = (pfn_GetProcessGroupAffinity)(void *)GetProcAddress(k32, "GetProcessGroupAffinity");
    fn_SetThreadGroupAffinity = (pfn_SetThreadGroupAffinity)(void *)GetProcAddress(k32, "SetThreadGroupAffinity");
    fn_GetThreadGroupAffinity = (pfn_GetThreadGroupAffinity)(void *)GetProcAddress(k32, "GetThreadGroupAffinity");
    fn_GetCurrentProcessorNumberEx = (pfn_GetCurrentProcessorNumberEx)(void *)GetProcAddress(k32, "GetCurrentProcessorNumberEx");
    fn_GetQueuedCompletionStatusEx = (pfn_GetQueuedCompletionStatusEx)(void *)GetProcAddress(k32, "GetQueuedCompletionStatusEx");
    fn_CancelIoEx = (pfn_CancelIoEx)(void *)GetProcAddress(k32, "CancelIoEx");
    fn_SetFileCompletionNotificationModes = (pfn_SetFileCompletionNotificationModes)(void *)GetProcAddress(k32, "SetFileCompletionNotificationModes");
  }
  InterlockedExchange(&loaded, 1);
}

static int ensure_wsa_loaded(void) {
  ensure_kernel32_loaded();
  if (InterlockedCompareExchange(&g_wsa_inited, 0, 0) == 2) return 0;
  if (!g_ws2) {
    g_ws2 = LoadLibraryA("ws2_32.dll");
    if (!g_ws2) return -1;
    fn_WSAStartup = (pfn_WSAStartup)(void *)GetProcAddress(g_ws2, "WSAStartup");
    fn_WSASocketW = (pfn_WSASocketW)(void *)GetProcAddress(g_ws2, "WSASocketW");
    fn_closesocket = (pfn_closesocket)(void *)GetProcAddress(g_ws2, "closesocket");
    fn_bind = (pfn_bind)(void *)GetProcAddress(g_ws2, "bind");
    fn_listen = (pfn_listen)(void *)GetProcAddress(g_ws2, "listen");
    fn_ioctlsocket = (pfn_ioctlsocket)(void *)GetProcAddress(g_ws2, "ioctlsocket");
    fn_setsockopt = (pfn_setsockopt)(void *)GetProcAddress(g_ws2, "setsockopt");
    fn_getsockopt = (pfn_getsockopt)(void *)GetProcAddress(g_ws2, "getsockopt");
    fn_getsockname = (pfn_getsockname)(void *)GetProcAddress(g_ws2, "getsockname");
    fn_getaddrinfo = (pfn_getaddrinfo)(void *)GetProcAddress(g_ws2, "getaddrinfo");
    fn_freeaddrinfo = (pfn_freeaddrinfo)(void *)GetProcAddress(g_ws2, "freeaddrinfo");
    fn_inet_ntop = (pfn_inet_ntop)(void *)GetProcAddress(g_ws2, "inet_ntop");
    fn_ntohs = (pfn_ntohs)(void *)GetProcAddress(g_ws2, "ntohs");
    fn_WSAIoctl = (pfn_WSAIoctl)(void *)GetProcAddress(g_ws2, "WSAIoctl");
    fn_WSARecv = (pfn_WSARecv)(void *)GetProcAddress(g_ws2, "WSARecv");
    fn_WSASend = (pfn_WSASend)(void *)GetProcAddress(g_ws2, "WSASend");
    fn_WSAGetOverlappedResult = (pfn_WSAGetOverlappedResult)(void *)GetProcAddress(g_ws2, "WSAGetOverlappedResult");
    fn_WSADuplicateSocketW = (pfn_WSADuplicateSocketW)(void *)GetProcAddress(g_ws2, "WSADuplicateSocketW");
    fn_WSAGetLastError = (pfn_WSAGetLastError)(void *)GetProcAddress(g_ws2, "WSAGetLastError");
  }
  if (!fn_WSAStartup || !fn_WSASocketW || !fn_closesocket || !fn_WSAIoctl) return -1;
  WSADATA wd;
  if (fn_WSAStartup(MAKEWORD(2, 2), &wd) != 0) return -1;

  if (!fn_AcceptEx || !fn_ConnectEx || !fn_GetAcceptExSockaddrs) {
    SOCKET tmp = fn_WSASocketW(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
    if (tmp != INVALID_SOCKET) {
      DWORD bytes = 0;
      (void)fn_WSAIoctl(tmp, SIO_GET_EXTENSION_FUNCTION_POINTER,
                        (LPVOID)&HIO_WSAID_ACCEPTEX, sizeof(HIO_WSAID_ACCEPTEX),
                        &fn_AcceptEx, sizeof(fn_AcceptEx), &bytes, NULL, NULL);
      (void)fn_WSAIoctl(tmp, SIO_GET_EXTENSION_FUNCTION_POINTER,
                        (LPVOID)&HIO_WSAID_CONNECTEX, sizeof(HIO_WSAID_CONNECTEX),
                        &fn_ConnectEx, sizeof(fn_ConnectEx), &bytes, NULL, NULL);
      (void)fn_WSAIoctl(tmp, SIO_GET_EXTENSION_FUNCTION_POINTER,
                        (LPVOID)&HIO_WSAID_GETACCEPTEXSOCKADDRS, sizeof(HIO_WSAID_GETACCEPTEXSOCKADDRS),
                        &fn_GetAcceptExSockaddrs, sizeof(fn_GetAcceptExSockaddrs), &bytes, NULL, NULL);
      fn_closesocket(tmp);
    }
  }
  InterlockedExchange(&g_wsa_inited, 2);
  return 0;
}

static moonbit_bytes_t make_cstr_bytes(const char *s) {
  if (!s) return moonbit_make_bytes(0, 0);
  int32_t len = (int32_t)strlen(s);
  moonbit_bytes_t b = moonbit_make_bytes(len, 0);
  if (len > 0) memcpy(b, s, (size_t)len);
  return b;
}

/* ---------- Clock ---------- */

static int64_t hio_win_mono_now_ns(void) {
  static LARGE_INTEGER freq = {0};
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  LARGE_INTEGER cnt;
  if (!QueryPerformanceCounter(&cnt) || freq.QuadPart == 0) return 0;
  uint64_t q = (uint64_t)cnt.QuadPart;
  uint64_t f = (uint64_t)freq.QuadPart;
  uint64_t sec = q / f;
  uint64_t rem = q % f;
  return (int64_t)(sec * 1000000000ULL + (rem * 1000000000ULL) / f);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_arch_name(void) {
#if defined(_M_ARM64) || defined(__aarch64__)
  return make_cstr_bytes("aarch64");
#elif defined(_M_X64) || defined(__x86_64__)
  return make_cstr_bytes("x86_64");
#else
  return make_cstr_bytes("x86");
#endif
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_os_version(void) {
  return make_cstr_bytes("windows");
}

/* ---------- Topology & CPU Pinning ---------- */

#define HIO_WIN_MAX_CPUS 1024

typedef struct {
  int32_t id;
  int32_t kind; /* 0 = Perf, 1 = Eff */
  int32_t numa;
  int32_t smt_group;
} HioWinCpuEntry;

static int probe_win_cpus(HioWinCpuEntry *out, int cap) {
  ensure_kernel32_loaded();
  if (fn_GetLogicalProcessorInformationEx) {
    DWORD len = 0;
    (void)fn_GetLogicalProcessorInformationEx(RelationProcessorCore, NULL, &len);
    if (len > 0) {
      uint8_t *buf = (uint8_t *)malloc(len);
      if (buf && fn_GetLogicalProcessorInformationEx(RelationProcessorCore,
                                                    (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)buf,
                                                    &len)) {
        /* First pass: max efficiency class */
        BYTE max_eff = 0;
        DWORD off = 0;
        while (off + sizeof(DWORD) * 2 <= len) {
          PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX rec =
              (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)(buf + off);
          if (rec->Size == 0 || off + rec->Size > len) break;
          if (rec->Relationship == RelationProcessorCore) {
            if (rec->Processor.EfficiencyClass > max_eff) {
              max_eff = rec->Processor.EfficiencyClass;
            }
          }
          off += rec->Size;
        }

        /* Query NUMA nodes if available */
        int32_t numa_map[64][64];
        memset(numa_map, 0, sizeof(numa_map));
        DWORD nlen = 0;
        (void)fn_GetLogicalProcessorInformationEx(RelationNumaNode, NULL, &nlen);
        if (nlen > 0) {
          uint8_t *nbuf = (uint8_t *)malloc(nlen);
          if (nbuf && fn_GetLogicalProcessorInformationEx(RelationNumaNode,
                                                         (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)nbuf,
                                                         &nlen)) {
            DWORD noff = 0;
            while (noff + sizeof(DWORD) * 2 <= nlen) {
              PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX nrec =
                  (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)(nbuf + noff);
              if (nrec->Size == 0 || noff + nrec->Size > nlen) break;
              if (nrec->Relationship == RelationNumaNode) {
                WORD grp = nrec->NumaNode.GroupMask.Group;
                KAFFINITY mask = nrec->NumaNode.GroupMask.Mask;
                if (grp < 64) {
                  for (int bit = 0; bit < 64; bit++) {
                    if (mask & ((KAFFINITY)1 << bit)) {
                      numa_map[grp][bit] = (int32_t)nrec->NumaNode.NodeNumber;
                    }
                  }
                }
              }
              noff += nrec->Size;
            }
          }
          free(nbuf);
        }

        /* Process filter: GetProcessAffinityMask / GetProcessGroupAffinity */
        DWORD_PTR proc_mask = 0, sys_mask = 0;
        BOOL has_single_mask = GetProcessAffinityMask(GetCurrentProcess(), &proc_mask, &sys_mask);
        USHORT grp_arr[64];
        USHORT grp_cnt = 64;
        BOOL has_grps = fn_GetProcessGroupAffinity &&
                        fn_GetProcessGroupAffinity(GetCurrentProcess(), &grp_cnt, grp_arr);

        int cnt = 0;
        int smt_idx = 0;
        off = 0;
        while (off + sizeof(DWORD) * 2 <= len) {
          PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX rec =
              (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)(buf + off);
          if (rec->Size == 0 || off + rec->Size > len) break;
          if (rec->Relationship == RelationProcessorCore) {
            int32_t kind = (rec->Processor.EfficiencyClass == max_eff) ? 0 : 1;
            int core_smt = smt_idx++;
            for (WORD g = 0; g < rec->Processor.GroupCount; g++) {
              GROUP_AFFINITY ga = rec->Processor.GroupMask[g];
              int grp_ok = 1;
              if (has_grps) {
                grp_ok = 0;
                for (USHORT gi = 0; gi < grp_cnt; gi++) {
                  if (grp_arr[gi] == ga.Group) { grp_ok = 1; break; }
                }
              }
              if (!grp_ok) continue;
              for (int bit = 0; bit < 64; bit++) {
                if (ga.Mask & ((KAFFINITY)1 << bit)) {
                  if (has_single_mask && grp_cnt <= 1 && ga.Group == 0 &&
                      !(proc_mask & ((DWORD_PTR)1 << bit))) {
                    continue;
                  }
                  int32_t cpu_id = ((int32_t)ga.Group << 6) | (int32_t)bit;
                  if (cnt < cap) {
                    out[cnt].id = cpu_id;
                    out[cnt].kind = kind;
                    out[cnt].numa = (ga.Group < 64) ? numa_map[ga.Group][bit] : 0;
                    out[cnt].smt_group = core_smt;
                  }
                  cnt++;
                }
              }
            }
          }
          off += rec->Size;
        }
        free(buf);
        if (cnt > 0) return cnt;
      }
      free(buf);
    }
  }

  SYSTEM_INFO si;
  GetSystemInfo(&si);
  int n = (int)si.dwNumberOfProcessors;
  if (n <= 0) n = 1;
  int out_cnt = n < cap ? n : cap;
  for (int i = 0; i < out_cnt; i++) {
    out[i].id = (int32_t)i;
    out[i].kind = 0;
    out[i].numa = 0;
    out[i].smt_group = (int32_t)i;
  }
  return n;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_cpu_count(void) {
  int n = probe_win_cpus(NULL, 0);
  return n > 0 ? (int32_t)n : 1;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_probe_topo_count(void) {
  return (int32_t)probe_win_cpus(NULL, 0);
}

MOONBIT_FFI_EXPORT
int32_t hio_win_probe_topo_fill(int32_t *ids, int32_t *kinds, int32_t *numas,
                                int32_t *smts, int32_t cap) {
  if (cap <= 0) return 0;
  HioWinCpuEntry *tmp = (HioWinCpuEntry *)calloc((size_t)cap, sizeof(HioWinCpuEntry));
  if (!tmp) return 0;
  int total = probe_win_cpus(tmp, (int)cap);
  int n = total < (int)cap ? total : (int)cap;
  for (int i = 0; i < n; i++) {
    ids[i] = tmp[i].id;
    kinds[i] = tmp[i].kind;
    numas[i] = tmp[i].numa;
    smts[i] = tmp[i].smt_group;
  }
  free(tmp);
  return (int32_t)n;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_pin_current(int32_t cpu_id) {
  if (cpu_id < 0) return 0;
  ensure_kernel32_loaded();
  WORD group = (WORD)(cpu_id >> 6);
  int bit = cpu_id & 63;
  KAFFINITY mask = ((KAFFINITY)1) << bit;
  if (fn_SetThreadGroupAffinity) {
    GROUP_AFFINITY ga;
    memset(&ga, 0, sizeof(ga));
    ga.Mask = mask;
    ga.Group = group;
    return fn_SetThreadGroupAffinity(GetCurrentThread(), &ga, NULL) != 0 ? 1 : 0;
  }
  if (group == 0) {
    return SetThreadAffinityMask(GetCurrentThread(), (DWORD_PTR)mask) != 0 ? 1 : 0;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_pin_verify(int32_t cpu_id) {
  if (cpu_id < 0) return 0;
  ensure_kernel32_loaded();
  WORD group = (WORD)(cpu_id >> 6);
  int bit = cpu_id & 63;
  KAFFINITY mask = ((KAFFINITY)1) << bit;
  if (fn_GetThreadGroupAffinity) {
    GROUP_AFFINITY ga;
    memset(&ga, 0, sizeof(ga));
    if (fn_GetThreadGroupAffinity(GetCurrentThread(), &ga) != 0) {
      if (ga.Group == group && ga.Mask == mask) return 1;
      return 0;
    }
  }
  if (fn_GetCurrentProcessorNumberEx) {
    PROCESSOR_NUMBER pn;
    memset(&pn, 0, sizeof(pn));
    fn_GetCurrentProcessorNumberEx(&pn);
    return (pn.Group == group && pn.Number == (BYTE)bit) ? 1 : 0;
  }
  return 0;
}

/* ---------- RemoteWake (PostQueuedCompletionStatus) ---------- */

#define HIO_WIN_IO_KEY   1ULL
#define HIO_WIN_WAKE_KEY 2ULL

typedef struct {
  volatile LONG refcnt;
  volatile LONG closed;
  HANDLE iocp;
} HioWinWake;

typedef struct {
  HioWinWake *w;
} MbWinWake;

static void wake_release_raw(HioWinWake *w) {
  if (!w) return;
  if (InterlockedDecrement(&w->refcnt) == 0) {
    free(w);
  }
}

static void mb_win_wake_finalize(void *ptr) {
  MbWinWake *mw = (MbWinWake *)ptr;
  if (mw && mw->w) {
    wake_release_raw(mw->w);
    mw->w = NULL;
  }
}

static void wake_trigger_raw(HioWinWake *w) {
  if (!w) return;
  if (InterlockedCompareExchange(&w->closed, 0, 0) != 0) return;
  (void)PostQueuedCompletionStatus(w->iocp, 0, (ULONG_PTR)HIO_WIN_WAKE_KEY, NULL);
}

/* ---------- Op Slots & IOCP Driver ---------- */

#define HIO_WARM_OP_FLOOR 64
#define HIO_IMM_CAP 16384

#define HIO_OP_ACCEPT  2
#define HIO_OP_CONNECT 3
#define HIO_OP_RECV    4
#define HIO_OP_SEND    5

typedef struct HioWinOp {
  OVERLAPPED ov; /* MUST be first field */
  uint64_t op_id;
  int32_t slot_idx;
  uint32_t gen;
  int32_t kind;
  SOCKET sock;
  SOCKET accept_sock;
  int32_t family;
  WSABUF wsabuf;
  uint8_t *buf;
  int32_t cap;
  int32_t len;
  uint8_t addr_buf[256];
  char peer_ip[64];
  DWORD flags;
  int32_t res;
  int32_t wsa_err;
  int32_t in_flight;
  int32_t cancelled;
  int32_t close_sock_on_cancel;
  int32_t consumed;
  struct HioWinOp *next_free;
  struct HioWinOp *prev_active;
  struct HioWinOp *next_active;
} HioWinOp;

typedef struct {
  HANDLE iocp;
  HioWinWake *wake;
  int32_t in_flight_count;
  int32_t leaked_slots;
  int closed;

  HioWinOp **slots;
  int32_t slots_len;
  int32_t slots_cap;
  int32_t *free_slots;
  int32_t free_slots_len;
  int32_t free_slots_cap;

  HioWinOp *free_head;
  int32_t free_count;
  HioWinOp *active_head;

  HioWinOp **reap_items;
  int32_t reap_len;
  int32_t reap_cap;

  uint8_t imm_buf[HIO_IMM_CAP];
} HioWinDriver;

static volatile LONG g_win_leaked_slots = 0;

static HioWinOp *op_alloc(HioWinDriver *drv, int32_t buf_cap) {
  HioWinOp *op = drv->free_head;
  if (op) {
    drv->free_head = op->next_free;
    op->next_free = NULL;
    if (drv->free_count > 0) drv->free_count--;
  } else {
    op = (HioWinOp *)calloc(1, sizeof(HioWinOp));
    if (!op) return NULL;
    int32_t slot = -1;
    if (drv->free_slots_len > 0) {
      slot = drv->free_slots[--drv->free_slots_len];
    } else {
      if (drv->slots_len >= drv->slots_cap) {
        int32_t ncap = drv->slots_cap == 0 ? 64 : drv->slots_cap * 2;
        HioWinOp **narr = (HioWinOp **)realloc(drv->slots, (size_t)ncap * sizeof(HioWinOp *));
        if (!narr) {
          free(op);
          return NULL;
        }
        drv->slots = narr;
        drv->slots_cap = ncap;
      }
      slot = drv->slots_len++;
    }
    op->slot_idx = slot;
    op->gen = 0;
    drv->slots[slot] = op;
  }
  if (buf_cap > op->cap) {
    uint8_t *nb = (uint8_t *)realloc(op->buf, (size_t)buf_cap);
    if (!nb) {
      op->next_free = drv->free_head;
      drv->free_head = op;
      drv->free_count++;
      return NULL;
    }
    op->buf = nb;
    op->cap = buf_cap;
  }
  memset(&op->ov, 0, sizeof(op->ov));
  op->gen = (op->gen >= 0x7FFFFFFFU) ? 1U : (op->gen + 1U);
  op->op_id = ((uint64_t)op->gen << 32) | (uint32_t)op->slot_idx;
  op->kind = 0;
  op->sock = INVALID_SOCKET;
  op->accept_sock = INVALID_SOCKET;
  op->family = AF_INET;
  op->wsabuf.buf = (CHAR *)op->buf;
  op->wsabuf.len = 0;
  op->len = 0;
  op->flags = 0;
  op->res = 0;
  op->wsa_err = 0;
  op->in_flight = 0;
  op->cancelled = 0;
  op->close_sock_on_cancel = 0;
  op->consumed = 0;
  op->peer_ip[0] = '\0';
  op->prev_active = NULL;
  op->next_active = NULL;
  return op;
}

static void op_recycle(HioWinDriver *drv, HioWinOp *op) {
  if (!op) return;
  if (op->cap > 65536) {
    free(op->buf);
    op->buf = NULL;
    op->cap = 0;
  }
  op->gen = (op->gen >= 0x7FFFFFFFU) ? 1U : (op->gen + 1U);
  op->op_id = 0;
  op->in_flight = 0;
  op->cancelled = 0;
  op->close_sock_on_cancel = 0;
  op->consumed = 0;
  op->sock = INVALID_SOCKET;
  op->accept_sock = INVALID_SOCKET;
  op->next_free = drv->free_head;
  drv->free_head = op;
  drv->free_count++;
}

static void active_add(HioWinDriver *drv, HioWinOp *op) {
  op->prev_active = NULL;
  op->next_active = drv->active_head;
  if (drv->active_head) drv->active_head->prev_active = op;
  drv->active_head = op;
}

static void active_remove(HioWinDriver *drv, HioWinOp *target) {
  if (target->prev_active) target->prev_active->next_active = target->next_active;
  else if (drv->active_head == target) drv->active_head = target->next_active;
  if (target->next_active) target->next_active->prev_active = target->prev_active;
  target->prev_active = NULL;
  target->next_active = NULL;
}

static HioWinOp *active_find_by_id(HioWinDriver *drv, uint64_t op_id, int *out_reap) {
  if (op_id == 0) return NULL;
  int32_t slot = (int32_t)(uint32_t)(op_id & 0xFFFFFFFFULL);
  uint32_t gen = (uint32_t)(op_id >> 32);
  if (slot < 0 || slot >= drv->slots_len) return NULL;
  HioWinOp *op = drv->slots[slot];
  if (!op || op->gen != gen || op->op_id != op_id) return NULL;
  if (out_reap) *out_reap = op->in_flight ? 0 : 1;
  return op;
}

static int reap_push(HioWinDriver *drv, HioWinOp *op) {
  if (drv->reap_len >= drv->reap_cap) {
    int32_t ncap = drv->reap_cap == 0 ? 64 : drv->reap_cap * 2;
    HioWinOp **narr = (HioWinOp **)realloc(drv->reap_items, (size_t)ncap * sizeof(HioWinOp *));
    if (!narr) return -1;
    drv->reap_items = narr;
    drv->reap_cap = ncap;
  }
  drv->reap_items[drv->reap_len++] = op;
  return 0;
}

static void associate_socket_iocp(HioWinDriver *drv, SOCKET s) {
  (void)CreateIoCompletionPort((HANDLE)s, drv->iocp, (ULONG_PTR)HIO_WIN_IO_KEY, 0);
}

static void finish_overlapped_entry(HioWinDriver *drv, OVERLAPPED_ENTRY *ent) {
  if (ent->lpCompletionKey == (ULONG_PTR)HIO_WIN_WAKE_KEY || ent->lpOverlapped == NULL) {
    return;
  }
  HioWinOp *op = (HioWinOp *)ent->lpOverlapped;
  active_remove(drv, op);
  op->in_flight = 0;
  if (drv->in_flight_count > 0) drv->in_flight_count--;

  DWORD transferred = 0;
  DWORD flags = 0;
  BOOL ok;
  int wsa_err = 0;
  if (ent->lpOverlapped->Internal == 0 &&
      (op->kind == HIO_OP_RECV || op->kind == HIO_OP_SEND)) {
    ok = TRUE;
    transferred = ent->dwNumberOfBytesTransferred;
  } else {
    ok = fn_WSAGetOverlappedResult(op->sock, &op->ov, &transferred, FALSE, &flags);
    wsa_err = ok ? 0 : fn_WSAGetLastError();
  }

  if (op->cancelled) {
    if (op->kind == HIO_OP_ACCEPT && op->accept_sock != INVALID_SOCKET) {
      fn_closesocket(op->accept_sock);
      op->accept_sock = INVALID_SOCKET;
    }
    if (op->close_sock_on_cancel && op->sock != INVALID_SOCKET) {
      fn_closesocket(op->sock);
      op->sock = INVALID_SOCKET;
    }
    op_recycle(drv, op);
    return;
  }

  if (ok) {
    if (op->kind == HIO_OP_ACCEPT) {
      SOCKET cs = op->accept_sock;
      SOCKET ls = op->sock;
      (void)fn_setsockopt(cs, SOL_SOCKET, SO_UPDATE_ACCEPT_CONTEXT, (const char *)&ls, (int)sizeof(ls));
      int one = 1;
      (void)fn_setsockopt(cs, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, (int)sizeof(one));
      associate_socket_iocp(drv, cs);

      if (fn_GetAcceptExSockaddrs) {
        struct sockaddr *loc = NULL, *rem = NULL;
        INT loc_len = 0, rem_len = 0;
        int slen = (int)(sizeof(struct sockaddr_storage) + 16);
        fn_GetAcceptExSockaddrs(op->addr_buf, 0, (DWORD)slen, (DWORD)slen,
                                &loc, &loc_len, &rem, &rem_len);
        if (rem && fn_inet_ntop) {
          if (rem->sa_family == AF_INET) {
            fn_inet_ntop(AF_INET, &((struct sockaddr_in *)rem)->sin_addr,
                         op->peer_ip, sizeof(op->peer_ip));
          } else if (rem->sa_family == AF_INET6) {
            fn_inet_ntop(AF_INET6, &((struct sockaddr_in6 *)rem)->sin6_addr,
                         op->peer_ip, sizeof(op->peer_ip));
          }
        }
      }
      op->res = 0;
      op->wsa_err = 0;
    } else if (op->kind == HIO_OP_CONNECT) {
      (void)fn_setsockopt(op->sock, SOL_SOCKET, SO_UPDATE_CONNECT_CONTEXT, NULL, 0);
      int one = 1;
      (void)fn_setsockopt(op->sock, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, (int)sizeof(one));
      op->res = 0;
      op->wsa_err = 0;
    } else {
      op->res = (int32_t)transferred;
      op->wsa_err = 0;
    }
  } else {
    if (op->kind == HIO_OP_ACCEPT && op->accept_sock != INVALID_SOCKET) {
      fn_closesocket(op->accept_sock);
      op->accept_sock = INVALID_SOCKET;
    }
    op->res = -1;
    op->wsa_err = (int32_t)wsa_err;
  }
  reap_push(drv, op);
}

MOONBIT_FFI_EXPORT
void *hio_win_driver_new(int32_t *err_out) {
  if (ensure_wsa_loaded() != 0) {
    if (err_out) *err_out = (int32_t)GetLastError();
    return NULL;
  }
  HANDLE iocp = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 1);
  if (!iocp) {
    if (err_out) *err_out = (int32_t)GetLastError();
    return NULL;
  }
  HioWinDriver *drv = (HioWinDriver *)calloc(1, sizeof(HioWinDriver));
  HioWinWake *w = (HioWinWake *)calloc(1, sizeof(HioWinWake));
  if (!drv || !w) {
    free(drv);
    free(w);
    CloseHandle(iocp);
    if (err_out) *err_out = ERROR_OUTOFMEMORY;
    return NULL;
  }
  w->refcnt = 1;
  w->closed = 0;
  w->iocp = iocp;
  drv->iocp = iocp;
  drv->wake = w;
  return drv;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_driver_is_null(void *ptr) {
  return ptr == NULL ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_driver_in_flight(void *ptr) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  return drv ? drv->in_flight_count : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_driver_leaked_slots(void *ptr) {
  if (!ptr) return (int32_t)InterlockedCompareExchange(&g_win_leaked_slots, 0, 0);
  HioWinDriver *drv = (HioWinDriver *)ptr;
  return drv->leaked_slots;
}

MOONBIT_FFI_EXPORT
void *hio_win_wake_get(void *ptr) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  MbWinWake *mw = (MbWinWake *)moonbit_make_external_object(
      mb_win_wake_finalize, sizeof(MbWinWake));
  if (drv && drv->wake) {
    InterlockedIncrement(&drv->wake->refcnt);
    mw->w = drv->wake;
  } else {
    mw->w = NULL;
  }
  return mw;
}

MOONBIT_FFI_EXPORT
void hio_win_wake_trigger(void *mb_wake) {
  MbWinWake *mw = (MbWinWake *)mb_wake;
  if (mw && mw->w) wake_trigger_raw(mw->w);
}

typedef struct {
  HioWinWake *w;
  int32_t delay_ms;
} WinWakeThreadArg;

static DWORD WINAPI win_wake_thread_main(LPVOID arg) {
  WinWakeThreadArg *a = (WinWakeThreadArg *)arg;
  if (a->delay_ms > 0) Sleep((DWORD)a->delay_ms);
  wake_trigger_raw(a->w);
  wake_release_raw(a->w);
  free(a);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_wake_spawn_test_thread(void *mb_wake, int32_t delay_ms) {
  MbWinWake *mw = (MbWinWake *)mb_wake;
  if (!mw || !mw->w) return -1;
  WinWakeThreadArg *a = (WinWakeThreadArg *)malloc(sizeof(WinWakeThreadArg));
  if (!a) return -1;
  InterlockedIncrement(&mw->w->refcnt);
  a->w = mw->w;
  a->delay_ms = delay_ms;
  HANDLE th = CreateThread(NULL, 0, win_wake_thread_main, a, 0, NULL);
  if (!th) {
    wake_release_raw(a->w);
    free(a);
    return -1;
  }
  CloseHandle(th);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_driver_wait(void *ptr, int32_t timeout_ms, int32_t *err_out) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || drv->closed) {
    if (err_out) *err_out = ERROR_INVALID_HANDLE;
    return -1;
  }
  if (drv->reap_len > 0) return drv->reap_len;

  DWORD wait_ms = (timeout_ms < 0) ? INFINITE : (DWORD)timeout_ms;
  OVERLAPPED_ENTRY entries[128];
  ULONG removed = 0;

  if (fn_GetQueuedCompletionStatusEx) {
    BOOL ok = fn_GetQueuedCompletionStatusEx(drv->iocp, entries, 128, &removed, wait_ms, FALSE);
    if (!ok) {
      DWORD e = GetLastError();
      if (e == WAIT_TIMEOUT) return 0;
      if (err_out) *err_out = (int32_t)e;
      return -1;
    }
    for (ULONG i = 0; i < removed; i++) {
      finish_overlapped_entry(drv, &entries[i]);
    }
  } else {
    DWORD bytes = 0;
    ULONG_PTR key = 0;
    LPOVERLAPPED ov = NULL;
    BOOL ok = GetQueuedCompletionStatus(drv->iocp, &bytes, &key, &ov, wait_ms);
    if (!ok && ov == NULL) {
      DWORD e = GetLastError();
      if (e == WAIT_TIMEOUT) return 0;
      if (err_out) *err_out = (int32_t)e;
      return -1;
    }
    OVERLAPPED_ENTRY ent;
    memset(&ent, 0, sizeof(ent));
    ent.lpCompletionKey = key;
    ent.lpOverlapped = ov;
    ent.dwNumberOfBytesTransferred = bytes;
    finish_overlapped_entry(drv, &ent);
  }
  return drv->reap_len;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_driver_reap_batch(void *ptr, int32_t offset, int64_t *ids_out,
                                  int32_t *res_out, int32_t *err_out, int32_t max_n) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || offset < 0 || offset >= drv->reap_len || max_n <= 0) return 0;
  int32_t avail = drv->reap_len - offset;
  int32_t n = avail < max_n ? avail : max_n;
  for (int32_t i = 0; i < n; i++) {
    HioWinOp *op = drv->reap_items[offset + i];
    ids_out[i] = (int64_t)op->op_id;
    res_out[i] = op->res;
    err_out[i] = op->wsa_err;
    op->consumed = 1;
  }
  return n;
}

MOONBIT_FFI_EXPORT
void hio_win_driver_reap_unconsume(void *ptr, int32_t idx) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return;
  drv->reap_items[idx]->consumed = 0;
}

MOONBIT_FFI_EXPORT
int64_t hio_win_driver_reap_socket(void *ptr, int32_t idx) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return -1;
  return (int64_t)drv->reap_items[idx]->accept_sock;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_driver_reap_peer(void *ptr, int32_t idx) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  return make_cstr_bytes(drv->reap_items[idx]->peer_ip);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_driver_reap_bytes(void *ptr, int32_t idx) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  HioWinOp *op = drv->reap_items[idx];
  if (op->res <= 0 || !op->buf) return moonbit_make_bytes(0, 0);
  int32_t n = op->res;
  if (n > op->cap) n = op->cap;
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, op->buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
void hio_win_driver_reap_release(void *ptr) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv) return;
  for (int32_t i = 0; i < drv->reap_len; i++) {
    HioWinOp *op = drv->reap_items[i];
    if (op->cancelled || !op->consumed) {
      if (op->kind == HIO_OP_ACCEPT && op->accept_sock != INVALID_SOCKET) {
        fn_closesocket(op->accept_sock);
        op->accept_sock = INVALID_SOCKET;
      } else if (op->kind == HIO_OP_CONNECT && op->sock != INVALID_SOCKET) {
        fn_closesocket(op->sock);
        op->sock = INVALID_SOCKET;
      }
    }
    op_recycle(drv, op);
  }
  drv->reap_len = 0;
}

MOONBIT_FFI_EXPORT
void hio_win_driver_reclaim(void *ptr) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv) return;
  HioWinOp *kept_head = NULL;
  int32_t kept = 0;
  HioWinOp *p = drv->free_head;
  while (p) {
    HioWinOp *next = p->next_free;
    if (kept < HIO_WARM_OP_FLOOR) {
      p->next_free = kept_head;
      kept_head = p;
      kept++;
    } else {
      if (p->slot_idx >= 0 && p->slot_idx < drv->slots_len) {
        drv->slots[p->slot_idx] = NULL;
        if (drv->free_slots_len >= drv->free_slots_cap) {
          int32_t ncap = drv->free_slots_cap == 0 ? 64 : drv->free_slots_cap * 2;
          int32_t *narr = (int32_t *)realloc(drv->free_slots, (size_t)ncap * sizeof(int32_t));
          if (narr) {
            drv->free_slots = narr;
            drv->free_slots_cap = ncap;
          }
        }
        if (drv->free_slots_len < drv->free_slots_cap) {
          drv->free_slots[drv->free_slots_len++] = p->slot_idx;
        }
      }
      free(p->buf);
      free(p);
    }
    p = next;
  }
  drv->free_head = kept_head;
  drv->free_count = kept;
}

MOONBIT_FFI_EXPORT
void hio_win_driver_close(void *ptr) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || drv->closed) return;
  drv->closed = 1;
  if (drv->wake) InterlockedExchange(&drv->wake->closed, 1);

  hio_win_driver_reap_release(drv);

  /* Cancel any remaining in-flight OVERLAPPED operations */
  for (HioWinOp *p = drv->active_head; p != NULL; p = p->next_active) {
    p->cancelled = 1;
    if (p->kind == HIO_OP_CONNECT) p->close_sock_on_cancel = 1;
    if (fn_CancelIoEx && p->sock != INVALID_SOCKET) {
      (void)fn_CancelIoEx((HANDLE)p->sock, &p->ov);
    } else if (p->sock != INVALID_SOCKET) {
      (void)CancelIo((HANDLE)p->sock);
    }
  }

  /* Drain completions up to 100ms before closing IOCP */
  int64_t deadline = hio_win_mono_now_ns() + 100000000LL;
  while (drv->in_flight_count > 0 && hio_win_mono_now_ns() < deadline) {
    OVERLAPPED_ENTRY entries[64];
    ULONG removed = 0;
    if (fn_GetQueuedCompletionStatusEx) {
      if (!fn_GetQueuedCompletionStatusEx(drv->iocp, entries, 64, &removed, 5, FALSE)) {
        if (GetLastError() == WAIT_TIMEOUT) continue;
        break;
      }
      for (ULONG i = 0; i < removed; i++) {
        finish_overlapped_entry(drv, &entries[i]);
      }
    } else {
      DWORD bytes = 0;
      ULONG_PTR key = 0;
      LPOVERLAPPED ov = NULL;
      if (!GetQueuedCompletionStatus(drv->iocp, &bytes, &key, &ov, 5) && ov == NULL) {
        if (GetLastError() == WAIT_TIMEOUT) continue;
        break;
      }
      OVERLAPPED_ENTRY ent;
      memset(&ent, 0, sizeof(ent));
      ent.lpCompletionKey = key;
      ent.lpOverlapped = ov;
      ent.dwNumberOfBytesTransferred = bytes;
      finish_overlapped_entry(drv, &ent);
    }
    hio_win_driver_reap_release(drv);
  }

  if (drv->in_flight_count > 0) {
    /* Never free un-reaped OVERLAPPED / WSABUF buffers */
    drv->leaked_slots += drv->in_flight_count;
    InterlockedAdd(&g_win_leaked_slots, drv->in_flight_count);
  } else {
    HioWinOp *p = drv->active_head;
    while (p) {
      HioWinOp *next = p->next_active;
      free(p->buf);
      free(p);
      p = next;
    }
    drv->active_head = NULL;
  }

  if (drv->iocp) {
    CloseHandle(drv->iocp);
    drv->iocp = NULL;
  }
  HioWinOp *fp = drv->free_head;
  while (fp) {
    HioWinOp *next = fp->next_free;
    free(fp->buf);
    free(fp);
    fp = next;
  }
  drv->free_head = NULL;
  drv->free_count = 0;
  free(drv->slots);
  drv->slots = NULL;
  free(drv->free_slots);
  drv->free_slots = NULL;
  free(drv->reap_items);
  drv->reap_items = NULL;
  if (drv->wake) {
    wake_release_raw(drv->wake);
    drv->wake = NULL;
  }
  free(drv);
}

/* ---------- Async Winsock2 Operations & Cancellation ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_win_op_cancel(void *ptr, int64_t op_id) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || drv->closed || op_id <= 0) return 0;
  int in_reap = 0;
  HioWinOp *op = active_find_by_id(drv, (uint64_t)op_id, &in_reap);
  if (!op) return 0;
  if (in_reap) {
    if (op->cancelled) return 0;
    op->cancelled = 1;
    if (op->kind == HIO_OP_ACCEPT && op->accept_sock != INVALID_SOCKET) {
      fn_closesocket(op->accept_sock);
      op->accept_sock = INVALID_SOCKET;
    } else if (op->kind == HIO_OP_CONNECT && op->sock != INVALID_SOCKET) {
      fn_closesocket(op->sock);
      op->sock = INVALID_SOCKET;
    }
    return 1;
  }
  op->cancelled = 1;
  if (op->kind == HIO_OP_CONNECT) {
    op->close_sock_on_cancel = 1;
  }
  if (fn_CancelIoEx && op->sock != INVALID_SOCKET) {
    (void)fn_CancelIoEx((HANDLE)op->sock, &op->ov);
  } else if (op->sock != INVALID_SOCKET) {
    (void)CancelIo((HANDLE)op->sock);
  }
  /* NEVER free or recycle `op` here! Reaped in GetQueuedCompletionStatusEx */
  return 1;
}

MOONBIT_FFI_EXPORT
void hio_win_associate_listen_sock(void *ptr, int64_t sock_i64) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  SOCKET s = (SOCKET)sock_i64;
  if (!drv || drv->closed || s == INVALID_SOCKET) return;
  associate_socket_iocp(drv, s);
}

MOONBIT_FFI_EXPORT
int32_t hio_win_associate_client_sock(void *ptr, int64_t sock_i64) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  SOCKET s = (SOCKET)sock_i64;
  if (!drv || drv->closed || s == INVALID_SOCKET) return 0;
  associate_socket_iocp(drv, s);
  if (fn_ioctlsocket) {
    u_long nb = 1;
    (void)fn_ioctlsocket(s, FIONBIO, &nb);
  }
  if (fn_SetFileCompletionNotificationModes &&
      fn_SetFileCompletionNotificationModes(
          (HANDLE)s,
          FILE_SKIP_COMPLETION_PORT_ON_SUCCESS | FILE_SKIP_SET_EVENT_ON_HANDLE)) {
    return 1;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int64_t hio_win_op_accept(void *ptr, int64_t listen_sock_i64, int32_t family, int32_t *err_out) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  SOCKET listen_sock = (SOCKET)listen_sock_i64;
  if (!drv || drv->closed || listen_sock == INVALID_SOCKET || !fn_AcceptEx) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }

  int fam = (family == AF_INET6) ? AF_INET6 : AF_INET;
  SOCKET cs = fn_WSASocketW(fam, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
  if (cs == INVALID_SOCKET) {
    if (err_out) *err_out = fn_WSAGetLastError();
    return -1;
  }

  HioWinOp *op = op_alloc(drv, 0);
  if (!op) {
    fn_closesocket(cs);
    if (err_out) *err_out = WSA_NOT_ENOUGH_MEMORY;
    return -1;
  }
  op->kind = HIO_OP_ACCEPT;
  op->sock = listen_sock;
  op->accept_sock = cs;
  op->family = fam;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;

  DWORD bytes = 0;
  DWORD slen = (DWORD)(sizeof(struct sockaddr_storage) + 16);
  BOOL ok = fn_AcceptEx(listen_sock, cs, op->addr_buf, 0, slen, slen, &bytes, &op->ov);
  if (!ok) {
    int e = fn_WSAGetLastError();
    if (e != WSA_IO_PENDING) {
      active_remove(drv, op);
      drv->in_flight_count--;
      fn_closesocket(cs);
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_win_op_connect(void *ptr, const uint8_t *host, int32_t host_len,
                           int32_t port, int64_t *sock_out, int32_t *err_out) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || drv->closed || !fn_ConnectEx) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  char host_buf[256];
  if (host_len <= 0 || host_len >= (int32_t)sizeof(host_buf)) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  memcpy(host_buf, host, (size_t)host_len);
  host_buf[host_len] = '\0';
  char port_buf[16];
  snprintf(port_buf, sizeof(port_buf), "%d", (int)port);

  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  struct addrinfo *res = NULL;
  if (fn_getaddrinfo(host_buf, port_buf, &hints, &res) != 0 || !res) {
    if (err_out) *err_out = WSAHOST_NOT_FOUND;
    return -1;
  }

  SOCKET s = INVALID_SOCKET;
  struct sockaddr_storage ss;
  int slen = 0;
  int fam = AF_INET;
  for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
    s = fn_WSASocketW(p->ai_family, p->ai_socktype, p->ai_protocol, NULL, 0, WSA_FLAG_OVERLAPPED);
    if (s != INVALID_SOCKET) {
      fam = p->ai_family;
      memcpy(&ss, p->ai_addr, p->ai_addrlen);
      slen = (int)p->ai_addrlen;
      break;
    }
  }
  fn_freeaddrinfo(res);
  if (s == INVALID_SOCKET) {
    if (err_out) *err_out = fn_WSAGetLastError();
    return -1;
  }

  /* ConnectEx requires the socket to be bound to a local wildcard address first */
  struct sockaddr_storage bind_addr;
  memset(&bind_addr, 0, sizeof(bind_addr));
  int bind_len = 0;
  if (fam == AF_INET6) {
    struct sockaddr_in6 *b6 = (struct sockaddr_in6 *)&bind_addr;
    b6->sin6_family = AF_INET6;
    bind_len = (int)sizeof(struct sockaddr_in6);
  } else {
    struct sockaddr_in *b4 = (struct sockaddr_in *)&bind_addr;
    b4->sin_family = AF_INET;
    bind_len = (int)sizeof(struct sockaddr_in);
  }
  if (fn_bind(s, (const struct sockaddr *)&bind_addr, bind_len) != 0) {
    int e = fn_WSAGetLastError();
    fn_closesocket(s);
    if (err_out) *err_out = e;
    return -1;
  }

  associate_socket_iocp(drv, s);

  HioWinOp *op = op_alloc(drv, 0);
  if (!op) {
    fn_closesocket(s);
    if (err_out) *err_out = WSA_NOT_ENOUGH_MEMORY;
    return -1;
  }
  op->kind = HIO_OP_CONNECT;
  op->sock = s;
  op->family = fam;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;
  if (sock_out) *sock_out = (int64_t)s;

  DWORD sent = 0;
  BOOL ok = fn_ConnectEx(s, (const struct sockaddr *)&ss, slen, NULL, 0, &sent, &op->ov);
  if (!ok) {
    int e = fn_WSAGetLastError();
    if (e != WSA_IO_PENDING) {
      active_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      fn_closesocket(s);
      if (sock_out) *sock_out = -1;
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_driver_take_imm_bytes(void *ptr, int32_t n) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  if (!drv || n <= 0 || n > HIO_IMM_CAP) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, drv->imm_buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_try_send_parts(int64_t sock_i64,
                               uint8_t *head, int32_t ho, int32_t hn,
                               uint8_t *body, int32_t bo, int32_t bn,
                               uint8_t *tail, int32_t to, int32_t tn) {
  SOCKET s = (SOCKET)sock_i64;
  if (s == INVALID_SOCKET || !fn_WSASend) return 0;
  WSABUF bufs[3];
  DWORD n = 0;
  if (hn > 0) { bufs[n].len = (ULONG)hn; bufs[n].buf = (CHAR *)(head + ho); n++; }
  if (bn > 0) { bufs[n].len = (ULONG)bn; bufs[n].buf = (CHAR *)(body + bo); n++; }
  if (tn > 0) { bufs[n].len = (ULONG)tn; bufs[n].buf = (CHAR *)(tail + to); n++; }
  if (n == 0) return 0;
  DWORD sent = 0;
  int rc = fn_WSASend(s, bufs, n, &sent, 0, NULL, NULL);
  if (rc == 0 && sent > 0) return (int32_t)sent;
  return 0;
}

MOONBIT_FFI_EXPORT
int64_t hio_win_op_recv(void *ptr, int64_t sock_i64, int32_t cap, int32_t skip_ok,
                        int32_t *status_out, int32_t *err_out) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  SOCKET s = (SOCKET)sock_i64;
  if (!drv || drv->closed || s == INVALID_SOCKET || cap <= 0) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  if (cap > HIO_IMM_CAP) cap = HIO_IMM_CAP;
  HioWinOp *op = op_alloc(drv, cap);
  if (!op) {
    if (err_out) *err_out = WSA_NOT_ENOUGH_MEMORY;
    return -1;
  }
  op->kind = HIO_OP_RECV;
  op->sock = s;
  op->wsabuf.buf = (CHAR *)op->buf;
  op->wsabuf.len = (ULONG)cap;
  op->flags = 0;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;

  DWORD bytes = 0;
  int rc = fn_WSARecv(s, &op->wsabuf, 1, &bytes, &op->flags, &op->ov, NULL);
  if (rc == 0 && skip_ok) {
    if (bytes > 0) memcpy(drv->imm_buf, op->buf, (size_t)bytes);
    if (status_out) *status_out = (int32_t)bytes;
    active_remove(drv, op);
    drv->in_flight_count--;
    op_recycle(drv, op);
    return 0;
  }
  if (rc == SOCKET_ERROR) {
    int e = fn_WSAGetLastError();
    if (e != WSA_IO_PENDING) {
      active_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_win_op_send(void *ptr, int64_t sock_i64, const uint8_t *data,
                        int32_t off, int32_t len, int32_t skip_ok,
                        int32_t *status_out, int32_t *err_out) {
  HioWinDriver *drv = (HioWinDriver *)ptr;
  SOCKET s = (SOCKET)sock_i64;
  if (!drv || drv->closed || s == INVALID_SOCKET || len < 0) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  HioWinOp *op = op_alloc(drv, len > 0 ? len : 1);
  if (!op) {
    if (err_out) *err_out = WSA_NOT_ENOUGH_MEMORY;
    return -1;
  }
  if (len > 0) memcpy(op->buf, data + off, (size_t)len);
  op->kind = HIO_OP_SEND;
  op->sock = s;
  op->wsabuf.buf = (CHAR *)op->buf;
  op->wsabuf.len = (ULONG)len;
  op->len = len;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;

  DWORD bytes = 0;
  int rc = fn_WSASend(s, &op->wsabuf, 1, &bytes, 0, &op->ov, NULL);
  if (rc == 0 && skip_ok) {
    if (status_out) *status_out = (int32_t)bytes;
    active_remove(drv, op);
    drv->in_flight_count--;
    op_recycle(drv, op);
    return 0;
  }
  if (rc == SOCKET_ERROR) {
    int e = fn_WSAGetLastError();
    if (e != WSA_IO_PENDING) {
      active_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

/* ---------- TCP Listen / Local Port / Close ---------- */

MOONBIT_FFI_EXPORT
int64_t hio_win_tcp_listen(const uint8_t *host, int32_t host_len, int32_t port,
                           int32_t reuse_addr, int32_t nodelay,
                           int32_t snd_buf, int32_t rcv_buf, int32_t v6_only,
                           int32_t *family_out, int32_t *err_out) {
  if (ensure_wsa_loaded() != 0) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  char host_buf[256];
  if (host_len < 0 || host_len >= (int32_t)sizeof(host_buf)) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }
  if (host_len == 0) {
    memcpy(host_buf, "0.0.0.0", 8);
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
  if (fn_getaddrinfo(host_buf, port_buf, &hints, &res) != 0 || !res) {
    if (err_out) *err_out = WSAEINVAL;
    return -1;
  }

  SOCKET s = INVALID_SOCKET;
  int last_err = WSAEADDRNOTAVAIL;
  int chosen_fam = AF_INET;
  for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
    s = fn_WSASocketW(p->ai_family, p->ai_socktype, p->ai_protocol, NULL, 0, WSA_FLAG_OVERLAPPED);
    if (s == INVALID_SOCKET) {
      last_err = fn_WSAGetLastError();
      continue;
    }
    int one = 1;
    if (reuse_addr) (void)fn_setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&one, (int)sizeof(one));
    if (nodelay) (void)fn_setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, (int)sizeof(one));
    if (snd_buf > 0) (void)fn_setsockopt(s, SOL_SOCKET, SO_SNDBUF, (const char *)&snd_buf, (int)sizeof(snd_buf));
    if (rcv_buf > 0) (void)fn_setsockopt(s, SOL_SOCKET, SO_RCVBUF, (const char *)&rcv_buf, (int)sizeof(rcv_buf));
    if (p->ai_family == AF_INET6 && v6_only >= 0) {
      int v = v6_only ? 1 : 0;
      (void)fn_setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&v, (int)sizeof(v));
    }
    if (fn_bind(s, p->ai_addr, (int)p->ai_addrlen) == 0 && fn_listen(s, 1024) == 0) {
      chosen_fam = p->ai_family;
      break;
    }
    last_err = fn_WSAGetLastError();
    fn_closesocket(s);
    s = INVALID_SOCKET;
  }
  fn_freeaddrinfo(res);
  if (s == INVALID_SOCKET) {
    if (err_out) *err_out = last_err;
    return -1;
  }
  if (family_out) *family_out = chosen_fam;
  return (int64_t)s;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_tcp_local_port(int64_t sock_i64) {
  if (ensure_wsa_loaded() != 0 || sock_i64 < 0) return -1;
  SOCKET s = (SOCKET)sock_i64;
  struct sockaddr_storage ss;
  int len = (int)sizeof(ss);
  if (fn_getsockname(s, (struct sockaddr *)&ss, &len) != 0) return -1;
  if (ss.ss_family == AF_INET) {
    return (int32_t)fn_ntohs(((struct sockaddr_in *)&ss)->sin_port);
  }
  if (ss.ss_family == AF_INET6) {
    return (int32_t)fn_ntohs(((struct sockaddr_in6 *)&ss)->sin6_port);
  }
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_sock_family(int64_t sock_i64) {
  if (ensure_wsa_loaded() != 0 || sock_i64 < 0) return AF_INET;
  SOCKET s = (SOCKET)sock_i64;
  struct sockaddr_storage ss;
  int len = (int)sizeof(ss);
  if (fn_getsockname(s, (struct sockaddr *)&ss, &len) != 0) return AF_INET;
  return (int32_t)ss.ss_family;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_sock_close(int64_t sock_i64) {
  if (sock_i64 >= 0 && fn_closesocket) {
    fn_closesocket((SOCKET)sock_i64);
  }
  return 0;
}

/* ---------- Console Ctrl Signal Handler ---------- */

#define HIO_WIN_SIG_RING 32
static volatile LONG g_sig_ring[HIO_WIN_SIG_RING];
static volatile LONG g_sig_head = 0;
static volatile LONG g_sig_tail = 0;
static volatile LONG g_sig_inited = 0;

static BOOL WINAPI win_ctrl_handler(DWORD ctrl_type) {
  LONG code = 0;
  if (ctrl_type == CTRL_C_EVENT) code = 2; /* Int */
  else if (ctrl_type == CTRL_BREAK_EVENT || ctrl_type == CTRL_CLOSE_EVENT ||
           ctrl_type == CTRL_SHUTDOWN_EVENT) code = 1; /* Term */
  if (code != 0) {
    LONG idx = InterlockedIncrement(&g_sig_tail) - 1;
    g_sig_ring[idx & (HIO_WIN_SIG_RING - 1)] = code;
    return TRUE;
  }
  return FALSE;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_signal_init(void) {
  if (InterlockedCompareExchange(&g_sig_inited, 1, 0) == 0) {
    (void)SetConsoleCtrlHandler(win_ctrl_handler, TRUE);
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_signal_poll(void) {
  LONG head = InterlockedCompareExchange(&g_sig_head, 0, 0);
  LONG tail = InterlockedCompareExchange(&g_sig_tail, 0, 0);
  if (head >= tail) return 0;
  LONG code = g_sig_ring[head & (HIO_WIN_SIG_RING - 1)];
  InterlockedExchange(&g_sig_head, head + 1);
  return (int32_t)code;
}

/* ---------- Multi-process Worker Spawner (CreateProcessW + WSADuplicateSocketW) ---------- */

MOONBIT_FFI_EXPORT
int64_t hio_win_spawn_worker(int32_t worker_idx, int32_t cpu_id, int64_t listen_sock_i64, int32_t *pid_out) {
  if (ensure_wsa_loaded() != 0) return -1;
  wchar_t exe_path[MAX_PATH];
  DWORD n = GetModuleFileNameW(NULL, exe_path, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return -1;

  HANDLE r_pipe = NULL, w_pipe = NULL;
  SECURITY_ATTRIBUTES sa;
  memset(&sa, 0, sizeof(sa));
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;
  if (!CreatePipe(&r_pipe, &w_pipe, &sa, 0)) return -1;
  (void)SetHandleInformation(w_pipe, HANDLE_FLAG_INHERIT, 0);

  wchar_t idx_buf[32], cpu_buf[32], pipe_buf[32];
  _snwprintf(idx_buf, 32, L"%d", (int)worker_idx);
  _snwprintf(cpu_buf, 32, L"%d", (int)cpu_id);
  _snwprintf(pipe_buf, 32, L"%llu", (unsigned long long)(uintptr_t)r_pipe);

  SetEnvironmentVariableW(L"HIO_WORKER_INDEX", idx_buf);
  SetEnvironmentVariableW(L"HIO_WORKER_CPU", cpu_buf);
  SetEnvironmentVariableW(L"HIO_WORKER_PIPE", pipe_buf);

  LPWSTR cmdline = GetCommandLineW();
  wchar_t cmd_copy[4096];
  wcsncpy(cmd_copy, cmdline ? cmdline : exe_path, 4095);
  cmd_copy[4095] = L'\0';

  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  memset(&si, 0, sizeof(si));
  si.cb = sizeof(si);
  memset(&pi, 0, sizeof(pi));

  BOOL ok = CreateProcessW(exe_path, cmd_copy, NULL, NULL, TRUE,
                           CREATE_SUSPENDED, NULL, NULL, &si, &pi);

  SetEnvironmentVariableW(L"HIO_WORKER_INDEX", NULL);
  SetEnvironmentVariableW(L"HIO_WORKER_CPU", NULL);
  SetEnvironmentVariableW(L"HIO_WORKER_PIPE", NULL);
  CloseHandle(r_pipe);

  if (!ok) {
    CloseHandle(w_pipe);
    return -1;
  }

  if (listen_sock_i64 >= 0 && fn_WSADuplicateSocketW) {
    WSAPROTOCOL_INFOW pinfo;
    memset(&pinfo, 0, sizeof(pinfo));
    if (fn_WSADuplicateSocketW((SOCKET)listen_sock_i64, pi.dwProcessId, &pinfo) == 0) {
      DWORD written = 0;
      (void)WriteFile(w_pipe, &pinfo, (DWORD)sizeof(pinfo), &written, NULL);
    }
  }
  CloseHandle(w_pipe);
  (void)ResumeThread(pi.hThread);
  CloseHandle(pi.hThread);
  if (pid_out) *pid_out = (int32_t)pi.dwProcessId;
  return (int64_t)(uintptr_t)pi.hProcess;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_wait_process(int64_t proc_handle) {
  HANDLE h = (HANDLE)(uintptr_t)proc_handle;
  if (!h) return -1;
  (void)WaitForSingleObject(h, INFINITE);
  DWORD code = 1;
  (void)GetExitCodeProcess(h, &code);
  CloseHandle(h);
  return (int32_t)code;
}

MOONBIT_FFI_EXPORT
int32_t hio_win_worker_index(void) {
  wchar_t buf[32];
  DWORD n = GetEnvironmentVariableW(L"HIO_WORKER_INDEX", buf, 32);
  if (n == 0 || n >= 32) return -1;
  return (int32_t)_wtoi(buf);
}

MOONBIT_FFI_EXPORT
int32_t hio_win_worker_cpu(void) {
  wchar_t buf[32];
  DWORD n = GetEnvironmentVariableW(L"HIO_WORKER_CPU", buf, 32);
  if (n == 0 || n >= 32) return -1;
  return (int32_t)_wtoi(buf);
}

MOONBIT_FFI_EXPORT
int64_t hio_win_worker_inherit_listen_sock(void) {
  if (ensure_wsa_loaded() != 0) return -1;
  wchar_t buf[32];
  DWORD n = GetEnvironmentVariableW(L"HIO_WORKER_PIPE", buf, 32);
  if (n == 0 || n >= 32) return -1;
  HANDLE r_pipe = (HANDLE)(uintptr_t)_wcstoui64(buf, NULL, 10);
  if (!r_pipe || r_pipe == INVALID_HANDLE_VALUE) return -1;
  WSAPROTOCOL_INFOW pinfo;
  memset(&pinfo, 0, sizeof(pinfo));
  DWORD got = 0;
  BOOL ok = ReadFile(r_pipe, &pinfo, (DWORD)sizeof(pinfo), &got, NULL);
  CloseHandle(r_pipe);
  if (!ok || got != sizeof(pinfo)) return -1;
  SOCKET s = fn_WSASocketW(FROM_PROTOCOL_INFO, FROM_PROTOCOL_INFO, FROM_PROTOCOL_INFO,
                           &pinfo, 0, WSA_FLAG_OVERLAPPED);
  if (s == INVALID_SOCKET) return -1;
  return (int64_t)s;
}

MOONBIT_FFI_EXPORT
void hio_win_exit_process(int32_t code) {
  ExitProcess((UINT)code);
}

/* ---------- Error Mapping ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_win_errno_kind(int32_t e) {
  switch (e) {
    case WSAETIMEDOUT:
    case WAIT_TIMEOUT: return 0; /* TimedOut */
    case WSAEINTR:
    case ERROR_OPERATION_ABORTED: return 1; /* Interrupted */
    case WSAEWOULDBLOCK:
    case WSA_IO_PENDING: return 2; /* WouldBlock */
    case ERROR_FILE_NOT_FOUND:
    case WSAHOST_NOT_FOUND: return 3; /* NotFound */
    case WSAEACCES:
    case ERROR_ACCESS_DENIED: return 4; /* PermissionDenied */
    case WSAECONNREFUSED: return 5; /* ConnectionRefused */
    case WSAECONNRESET: return 6; /* ConnectionReset */
    case WSAECONNABORTED: return 7; /* ConnectionAborted */
    case WSAESHUTDOWN: return 8; /* BrokenPipe */
    case WSAEADDRINUSE: return 9; /* AddrInUse */
    case WSAEADDRNOTAVAIL: return 10; /* AddrNotAvailable */
    case WSAEINVAL:
    case WSAENOTSOCK:
    case ERROR_INVALID_HANDLE: return 11; /* InvalidInput */
    case WSAEOPNOTSUPP:
    case ERROR_NOT_SUPPORTED: return 12; /* Unsupported */
    default: return 14;
  }
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_win_strerror(int32_t e) {
  char buf[256];
  DWORD n = FormatMessageA(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
                           NULL, (DWORD)e, 0, buf, sizeof(buf) - 1, NULL);
  if (n == 0) {
    snprintf(buf, sizeof(buf), "win32/wsa error %d", (int)e);
    return make_cstr_bytes(buf);
  }
  while (n > 0 && (buf[n - 1] == '\r' || buf[n - 1] == '\n' || buf[n - 1] == ' ')) {
    buf[--n] = '\0';
  }
  return make_cstr_bytes(buf);
}

#else /* !defined(_WIN32) */

static void mb_win_wake_noop_finalize(void *ptr) { (void)ptr; }

MOONBIT_FFI_EXPORT int32_t hio_win_is_host(void) { return 0; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_arch_name(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_os_version(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int32_t hio_win_cpu_count(void) { return 1; }
MOONBIT_FFI_EXPORT int32_t hio_win_probe_topo_count(void) { return 0; }
MOONBIT_FFI_EXPORT int32_t hio_win_probe_topo_fill(int32_t *a, int32_t *b, int32_t *c, int32_t *d, int32_t cap) {
  (void)a; (void)b; (void)c; (void)d; (void)cap;
  return 0;
}
MOONBIT_FFI_EXPORT int32_t hio_win_pin_current(int32_t c) { (void)c; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_win_pin_verify(int32_t c) { (void)c; return 0; }
MOONBIT_FFI_EXPORT void *hio_win_driver_new(int32_t *e) { if (e) *e = 50; return NULL; }
MOONBIT_FFI_EXPORT int32_t hio_win_driver_is_null(void *p) { return p == NULL ? 1 : 0; }
MOONBIT_FFI_EXPORT int32_t hio_win_driver_in_flight(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_win_driver_leaked_slots(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT void *hio_win_wake_get(void *p) {
  (void)p;
  return moonbit_make_external_object(mb_win_wake_noop_finalize, sizeof(void *));
}
MOONBIT_FFI_EXPORT void hio_win_wake_trigger(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_win_wake_spawn_test_thread(void *p, int32_t d) { (void)p; (void)d; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_driver_wait(void *p, int32_t t, int32_t *e) { (void)p; (void)t; if (e) *e = 50; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_driver_reap_batch(void *p, int32_t o, int64_t *id, int32_t *r, int32_t *e, int32_t m) {
  (void)p; (void)o; (void)id; (void)r; (void)e; (void)m; return 0;
}
MOONBIT_FFI_EXPORT void hio_win_driver_reap_unconsume(void *p, int32_t i) { (void)p; (void)i; }
MOONBIT_FFI_EXPORT int64_t hio_win_driver_reap_socket(void *p, int32_t i) { (void)p; (void)i; return -1; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_driver_reap_peer(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_driver_reap_bytes(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT void hio_win_driver_reap_release(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_win_driver_reclaim(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_win_driver_close(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_win_op_cancel(void *p, int64_t id) { (void)p; (void)id; return 0; }
MOONBIT_FFI_EXPORT void hio_win_associate_listen_sock(void *p, int64_t s) { (void)p; (void)s; }
MOONBIT_FFI_EXPORT int32_t hio_win_associate_client_sock(void *p, int64_t s) { (void)p; (void)s; return 0; }
MOONBIT_FFI_EXPORT int64_t hio_win_op_accept(void *p, int64_t s, int32_t f, int32_t *e) { (void)p; (void)s; (void)f; if (e) *e = 50; return -1; }
MOONBIT_FFI_EXPORT int64_t hio_win_op_connect(void *p, const uint8_t *h, int32_t hl, int32_t pt, int64_t *s, int32_t *e) {
  (void)p; (void)h; (void)hl; (void)pt; (void)s; if (e) *e = 50; return -1;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_driver_take_imm_bytes(void *p, int32_t n) { (void)p; (void)n; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int32_t hio_win_try_send_parts(int64_t s, uint8_t *h, int32_t ho, int32_t hn,
                                                  uint8_t *b, int32_t bo, int32_t bn,
                                                  uint8_t *t, int32_t to, int32_t tn) {
  (void)s; (void)h; (void)ho; (void)hn; (void)b; (void)bo; (void)bn; (void)t; (void)to; (void)tn;
  return 0;
}
MOONBIT_FFI_EXPORT int64_t hio_win_op_recv(void *p, int64_t s, int32_t c, int32_t sk, int32_t *st, int32_t *e) {
  (void)p; (void)s; (void)c; (void)sk; (void)st; if (e) *e = 50; return -1;
}
MOONBIT_FFI_EXPORT int64_t hio_win_op_send(void *p, int64_t s, const uint8_t *d, int32_t o, int32_t l, int32_t sk, int32_t *st, int32_t *e) {
  (void)p; (void)s; (void)d; (void)o; (void)l; (void)sk; (void)st; if (e) *e = 50; return -1;
}
MOONBIT_FFI_EXPORT int64_t hio_win_tcp_listen(const uint8_t *h, int32_t hl, int32_t p, int32_t ra,
                                              int32_t nd, int32_t sb, int32_t rb, int32_t v6,
                                              int32_t *f, int32_t *e) {
  (void)h; (void)hl; (void)p; (void)ra; (void)nd; (void)sb; (void)rb; (void)v6; (void)f;
  if (e) *e = 50; return -1;
}
MOONBIT_FFI_EXPORT int32_t hio_win_tcp_local_port(int64_t s) { (void)s; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_sock_family(int64_t s) { (void)s; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_win_sock_close(int64_t s) { (void)s; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_signal_init(void) { return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_signal_poll(void) { return 0; }
MOONBIT_FFI_EXPORT int64_t hio_win_spawn_worker(int32_t w, int32_t c, int64_t ls, int32_t *p) {
  (void)w; (void)c; (void)ls; (void)p; return -1;
}
MOONBIT_FFI_EXPORT int32_t hio_win_wait_process(int64_t h) { (void)h; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_worker_index(void) { return -1; }
MOONBIT_FFI_EXPORT int32_t hio_win_worker_cpu(void) { return -1; }
MOONBIT_FFI_EXPORT int64_t hio_win_worker_inherit_listen_sock(void) { return -1; }
MOONBIT_FFI_EXPORT void hio_win_exit_process(int32_t code) { (void)code; }
MOONBIT_FFI_EXPORT int32_t hio_win_errno_kind(int32_t e) { (void)e; return 12; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_win_strerror(int32_t e) { (void)e; return moonbit_make_bytes(0, 0); }

#endif /* _WIN32 */

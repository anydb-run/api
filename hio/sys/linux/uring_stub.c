#if defined(__linux__) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE
#endif

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <moonbit.h>

#if defined(__linux__)

#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/io_uring.h>
#include <linux/tls.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef SOL_TLS
#define SOL_TLS 282
#endif
#ifndef TCP_ULP
#define TCP_ULP 31
#endif
#ifndef IORING_SETUP_SUBMIT_ALL
#define IORING_SETUP_SUBMIT_ALL (1U << 7)
#endif
#ifndef IORING_SETUP_COOP_TASKRUN
#define IORING_SETUP_COOP_TASKRUN (1U << 8)
#endif
#ifndef IORING_SETUP_TASKRUN_FLAG
#define IORING_SETUP_TASKRUN_FLAG (1U << 9)
#endif
#ifndef IORING_SETUP_SINGLE_ISSUER
#define IORING_SETUP_SINGLE_ISSUER (1U << 12)
#endif
#ifndef IORING_SETUP_DEFER_TASKRUN
#define IORING_SETUP_DEFER_TASKRUN (1U << 13)
#endif
#ifndef IORING_SETUP_NO_SQARRAY
#define IORING_SETUP_NO_SQARRAY (1U << 16)
#endif
#ifndef IORING_ENTER_EXT_ARG
#define IORING_ENTER_EXT_ARG (1U << 3)
#endif
#ifndef IORING_FEAT_SINGLE_MMAP
#define IORING_FEAT_SINGLE_MMAP (1U << 0)
#endif
#ifndef IORING_SQ_NEED_WAKEUP
#define IORING_SQ_NEED_WAKEUP (1U << 0)
#endif
#ifndef IORING_SQ_TASKRUN
#define IORING_SQ_TASKRUN (1U << 2)
#endif
#ifndef IOSQE_FIXED_FILE
#define IOSQE_FIXED_FILE (1U << 0)
#endif
#ifndef IOSQE_BUFFER_SELECT
#define IOSQE_BUFFER_SELECT (1U << 5)
#endif
#ifndef IORING_CQE_F_BUFFER
#define IORING_CQE_F_BUFFER (1U << 0)
#endif
#ifndef IORING_CQE_F_MORE
#define IORING_CQE_F_MORE (1U << 1)
#endif
#ifndef IORING_ACCEPT_MULTISHOT
#define IORING_ACCEPT_MULTISHOT (1U << 0)
#endif
#ifndef IORING_REGISTER_FILES
#define IORING_REGISTER_FILES 2
#endif
#ifndef IORING_UNREGISTER_FILES
#define IORING_UNREGISTER_FILES 3
#endif
#ifndef IORING_REGISTER_FILES_UPDATE
#define IORING_REGISTER_FILES_UPDATE 6
#endif
#ifndef IORING_REGISTER_PROBE
#define IORING_REGISTER_PROBE 8
#endif
#ifndef IORING_REGISTER_PBUF_RING
#define IORING_REGISTER_PBUF_RING 22
#endif
#ifndef IORING_UNREGISTER_PBUF_RING
#define IORING_UNREGISTER_PBUF_RING 23
#endif
#ifndef IO_URING_OP_SUPPORTED
#define IO_URING_OP_SUPPORTED (1U << 0)
#endif

typedef struct {
  uint64_t addr;
  uint32_t len;
  uint16_t bid;
  uint16_t resv;
} hio_buf_entry_t;

typedef struct {
  union {
    struct {
      uint64_t resv1;
      uint32_t resv2;
      uint16_t resv3;
      uint16_t tail;
    };
    hio_buf_entry_t bufs[1];
  };
} hio_buf_ring_t;

typedef struct {
  uint64_t ring_addr;
  uint32_t ring_entries;
  uint16_t bgid;
  uint16_t pad;
  uint64_t resv[3];
} hio_buf_reg_t;

typedef struct {
  uint32_t offset;
  uint32_t resv;
  uint64_t fds;
} hio_files_update_t;

typedef struct {
  uint8_t op;
  uint8_t resv;
  uint16_t flags;
  uint32_t resv2;
} hio_probe_op_t;

typedef struct {
  uint8_t last_op;
  uint8_t ops_len;
  uint16_t resv;
  uint32_t resv2[3];
  hio_probe_op_t ops[64];
} hio_probe_t;

#ifndef __NR_io_uring_setup
#if defined(__x86_64__) || defined(__aarch64__) || defined(__riscv)
#define __NR_io_uring_setup 425
#define __NR_io_uring_enter 426
#define __NR_io_uring_register 427
#endif
#endif

typedef struct {
  int64_t tv_sec;
  long long tv_nsec;
} hio_kernel_timespec_t;

typedef struct {
  uint64_t sigmask;
  uint32_t sigmask_sz;
  uint32_t min_wait_usec;
  uint64_t ts;
} hio_getevents_arg_t;

static inline int sys_io_uring_setup(uint32_t entries, struct io_uring_params *p) {
#ifdef __NR_io_uring_setup
  return (int)syscall(__NR_io_uring_setup, entries, p);
#else
  (void)entries;
  (void)p;
  errno = ENOSYS;
  return -1;
#endif
}

static inline int sys_io_uring_enter(int fd, uint32_t to_submit, uint32_t min_complete,
                                     uint32_t flags, const void *arg, size_t argsz) {
#ifdef __NR_io_uring_enter
  return (int)syscall(__NR_io_uring_enter, fd, to_submit, min_complete, flags, arg, argsz);
#else
  (void)fd;
  (void)to_submit;
  (void)min_complete;
  (void)flags;
  (void)arg;
  (void)argsz;
  errno = ENOSYS;
  return -1;
#endif
}

static inline int sys_io_uring_register(int fd, unsigned int opcode,
                                        const void *arg, unsigned int nr_args) {
#ifdef __NR_io_uring_register
  return (int)syscall(__NR_io_uring_register, fd, opcode, arg, nr_args);
#else
  (void)fd;
  (void)opcode;
  (void)arg;
  (void)nr_args;
  errno = ENOSYS;
  return -1;
#endif
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_is_host(void) {
  return 1;
}

/* ---------- Clock ---------- */

static int64_t hio_linux_mono_now_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
  return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

/* ---------- Arch & OS info ---------- */

static moonbit_bytes_t make_cstr_bytes(const char *s) {
  if (!s) return moonbit_make_bytes(0, 0);
  int32_t len = (int32_t)strlen(s);
  moonbit_bytes_t b = moonbit_make_bytes(len, 0);
  if (len > 0) memcpy(b, s, (size_t)len);
  return b;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_linux_arch_name(void) {
  struct utsname u;
  if (uname(&u) == 0) {
    return make_cstr_bytes(u.machine);
  }
#if defined(__x86_64__)
  return make_cstr_bytes("x86_64");
#elif defined(__aarch64__)
  return make_cstr_bytes("aarch64");
#else
  return make_cstr_bytes("unknown");
#endif
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_linux_os_version(void) {
  struct utsname u;
  if (uname(&u) == 0) {
    return make_cstr_bytes(u.release);
  }
  return make_cstr_bytes("linux");
}

/* ---------- Topology & CPU pinning ---------- */

static int read_small_file(const char *path, char *buf, size_t cap) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  ssize_t n = read(fd, buf, cap - 1);
  close(fd);
  if (n < 0) return -1;
  buf[n] = '\0';
  return (int)n;
}

static int parse_cpulist_contains_fn(const char *text, uint8_t *bitmap, int max_cpu) {
  const char *p = text;
  while (*p) {
    while (*p == ',' || *p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    if (!*p) break;
    char *end = NULL;
    long a = strtol(p, &end, 10);
    if (end == p) break;
    long b = a;
    if (*end == '-') {
      p = end + 1;
      b = strtol(p, &end, 10);
      if (end == p) break;
    }
    if (a < 0) a = 0;
    if (b >= max_cpu) b = max_cpu - 1;
    for (long i = a; i <= b; i++) {
      bitmap[i] = 1;
    }
    p = end;
  }
  return 0;
}

static int parse_cpulist_first(const char *text) {
  const char *p = text;
  while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
  if (*p < '0' || *p > '9') return -1;
  return atoi(p);
}

#define HIO_MAX_TOPO_CPUS 1024

typedef struct {
  int32_t id;
  int32_t kind; /* 0 = Perf, 1 = Eff */
  int32_t numa;
  int32_t smt_group;
} HioCpuEntry;

static int probe_linux_cpus(HioCpuEntry *out, int cap) {
  cpu_set_t *set = NULL;
  size_t set_sz = 0;
  int max_cpus = 1024;
  for (int sz = 1024; sz <= 8192; sz *= 2) {
    set = CPU_ALLOC(sz);
    if (!set) return 0;
    set_sz = CPU_ALLOC_SIZE(sz);
    CPU_ZERO_S(set_sz, set);
    if (sched_getaffinity(0, set_sz, set) == 0) {
      max_cpus = sz;
      break;
    }
    int err = errno;
    CPU_FREE(set);
    set = NULL;
    if (err != EINVAL) break;
  }

  int ids[HIO_MAX_TOPO_CPUS];
  int cnt = 0;
  if (set != NULL) {
    int limit = max_cpus < HIO_MAX_TOPO_CPUS ? max_cpus : HIO_MAX_TOPO_CPUS;
    for (int i = 0; i < limit; i++) {
      if (CPU_ISSET_S(i, set_sz, set)) {
        if (cnt < HIO_MAX_TOPO_CPUS) ids[cnt++] = i;
      }
    }
    CPU_FREE(set);
  }
  if (cnt == 0) {
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    if (n <= 0) n = 1;
    if (n > HIO_MAX_TOPO_CPUS) n = HIO_MAX_TOPO_CPUS;
    for (int i = 0; i < (int)n; i++) ids[cnt++] = i;
  }

  /* Atom (Eff) bitmap from /sys/devices/cpu_atom/cpus */
  uint8_t atom_map[HIO_MAX_TOPO_CPUS];
  memset(atom_map, 0, sizeof(atom_map));
  char buf[4096];
  int has_atom = 0;
  if (read_small_file("/sys/devices/cpu_atom/cpus", buf, sizeof(buf)) > 0) {
    parse_cpulist_contains_fn(buf, atom_map, HIO_MAX_TOPO_CPUS);
    has_atom = 1;
  }

  /* NUMA map from /sys/devices/system/node/nodeN/cpulist */
  int32_t numa_map[HIO_MAX_TOPO_CPUS];
  for (int i = 0; i < HIO_MAX_TOPO_CPUS; i++) numa_map[i] = 0;
  DIR *ndir = opendir("/sys/devices/system/node");
  if (ndir) {
    struct dirent *ent;
    while ((ent = readdir(ndir)) != NULL) {
      if (strncmp(ent->d_name, "node", 4) == 0 &&
          ent->d_name[4] >= '0' && ent->d_name[4] <= '9') {
        int nid = atoi(ent->d_name + 4);
        char path[256];
        snprintf(path, sizeof(path), "/sys/devices/system/node/%s/cpulist", ent->d_name);
        if (read_small_file(path, buf, sizeof(buf)) > 0) {
          uint8_t nbits[HIO_MAX_TOPO_CPUS];
          memset(nbits, 0, sizeof(nbits));
          parse_cpulist_contains_fn(buf, nbits, HIO_MAX_TOPO_CPUS);
          for (int c = 0; c < HIO_MAX_TOPO_CPUS; c++) {
            if (nbits[c]) numa_map[c] = (int32_t)nid;
          }
        }
      }
    }
    closedir(ndir);
  }

  /* Per-CPU capacity (for ARM big.LITTLE) */
  int caps[HIO_MAX_TOPO_CPUS];
  int min_cap = 0x7fffffff;
  int max_cap = -1;
  for (int i = 0; i < cnt; i++) {
    int id = ids[i];
    char path[256];
    snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpu_capacity", id);
    if (read_small_file(path, buf, sizeof(buf)) > 0) {
      int c = atoi(buf);
      caps[i] = c;
      if (c < min_cap) min_cap = c;
      if (c > max_cap) max_cap = c;
    } else {
      caps[i] = -1;
    }
  }

  int out_cnt = cnt < cap ? cnt : cap;
  for (int i = 0; i < out_cnt; i++) {
    int id = ids[i];
    int32_t kind = 0; /* Perf */
    if (has_atom && atom_map[id]) {
      kind = 1; /* Eff */
    } else if (caps[i] >= 0 && max_cap > min_cap && caps[i] < max_cap) {
      kind = 1; /* Eff */
    }

    int32_t smt_group = id;
    char path[256];
    snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/topology/thread_siblings_list", id);
    if (read_small_file(path, buf, sizeof(buf)) > 0) {
      int first = parse_cpulist_first(buf);
      if (first >= 0) smt_group = (int32_t)first;
    }

    out[i].id = (int32_t)id;
    out[i].kind = kind;
    out[i].numa = numa_map[id];
    out[i].smt_group = smt_group;
  }
  return cnt;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_cpu_count(void) {
  cpu_set_t set;
  CPU_ZERO(&set);
  if (sched_getaffinity(0, sizeof(set), &set) == 0) {
    int n = CPU_COUNT(&set);
    if (n > 0) return (int32_t)n;
  }
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  return n > 0 ? (int32_t)n : 1;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_probe_topo_count(void) {
  HioCpuEntry dummy[1];
  return (int32_t)probe_linux_cpus(dummy, 0);
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_probe_topo_fill(int32_t *ids, int32_t *kinds, int32_t *numas,
                                  int32_t *smts, int32_t cap) {
  if (cap <= 0) return 0;
  HioCpuEntry *tmp = (HioCpuEntry *)calloc((size_t)cap, sizeof(HioCpuEntry));
  if (!tmp) return 0;
  int total = probe_linux_cpus(tmp, (int)cap);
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
int32_t hio_linux_pin_current(int32_t cpu_id, int32_t numa_id) {
  (void)numa_id;
  if (cpu_id < 0 || cpu_id >= 8192) return 0;
  int alloc_cpus = cpu_id < 1024 ? 1024 : (cpu_id + 64);
  cpu_set_t *set = CPU_ALLOC(alloc_cpus);
  if (!set) return 0;
  size_t sz = CPU_ALLOC_SIZE(alloc_cpus);
  CPU_ZERO_S(sz, set);
  CPU_SET_S((int)cpu_id, sz, set);
  int rc = sched_setaffinity(0, sz, set);
  CPU_FREE(set);
  return rc == 0 ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_pin_verify(int32_t cpu_id) {
  if (cpu_id < 0 || cpu_id >= 8192) return 0;
  int alloc_cpus = cpu_id < 1024 ? 1024 : (cpu_id + 64);
  cpu_set_t *set = CPU_ALLOC(alloc_cpus);
  if (!set) return 0;
  size_t sz = CPU_ALLOC_SIZE(alloc_cpus);
  CPU_ZERO_S(sz, set);
  int rc = sched_getaffinity(0, sz, set);
  int ok = 0;
  if (rc == 0) {
    int cnt = CPU_COUNT_S(sz, set);
    if (cnt == 1 && CPU_ISSET_S((int)cpu_id, sz, set)) {
      ok = 1;
    }
  }
  CPU_FREE(set);
  return ok;
}

/* ---------- RemoteWake (eventfd, thread-safe in C) ---------- */

typedef struct {
  atomic_int refcnt;
  atomic_int closed;
  int efd;
} HioLinuxWake;

typedef struct {
  HioLinuxWake *w;
} MbLinuxWake;

static void wake_release_raw(HioLinuxWake *w) {
  if (!w) return;
  if (atomic_fetch_sub_explicit(&w->refcnt, 1, memory_order_acq_rel) == 1) {
    if (w->efd >= 0) close(w->efd);
    free(w);
  }
}

static void mb_linux_wake_finalize(void *ptr) {
  MbLinuxWake *mw = (MbLinuxWake *)ptr;
  if (mw && mw->w) {
    wake_release_raw(mw->w);
    mw->w = NULL;
  }
}

static void wake_trigger_raw(HioLinuxWake *w) {
  if (!w) return;
  if (atomic_load_explicit(&w->closed, memory_order_acquire) != 0) return;
  uint64_t val = 1ULL;
  ssize_t r;
  do {
    r = write(w->efd, &val, sizeof(val));
  } while (r < 0 && errno == EINTR);
}

/* ---------- Op Slots & Driver ---------- */

#define HIO_OP_POLL    1
#define HIO_OP_ACCEPT  2
#define HIO_OP_CONNECT 3
#define HIO_OP_RECV    4

#define HIO_TAG_CANCEL 1ULL
#define HIO_TAG_WAKE   2ULL

#define HIO_BACKEND_URING 0
#define HIO_BACKEND_EPOLL 1

#define HIO_WARM_OP_FLOOR 64
#define HIO_IMM_CAP 16384
#define HIO_PBUF_RING_N 256
#define HIO_PBUF_ENTRY_SZ 16384
#define HIO_PBUF_BGID 1
#define HIO_OP_MSHOT_ACCEPT 6

typedef struct {
  int32_t fd;
  struct sockaddr_storage addr;
  socklen_t addr_len;
} HioAcceptedFd;

struct HioLinuxOp;

typedef struct HioMshotListener {
  int32_t listen_fd;
  int armed;
  int closed;
  int ever_succeeded;
  struct HioLinuxOp *mshot_op;
  struct HioLinuxOp *waiter_head;
  struct HioLinuxOp *waiter_tail;
  HioAcceptedFd *ready;
  int32_t ready_head;
  int32_t ready_tail;
  int32_t ready_cap;
  struct HioMshotListener *next;
} HioMshotListener;

typedef struct HioLinuxOp {
  uint64_t op_id;
  int32_t slot_idx;
  uint32_t gen;
  int32_t kind;
  int32_t fd;
  int32_t events; /* 1=READ, 2=WRITE, 3=READ|WRITE */
  int32_t res;    /* >=0 result or -errno */
  int32_t cap;
  int32_t in_flight;
  int32_t cancelled;
  int32_t close_fd_on_cancel;
  int32_t consumed;
  int32_t use_pbuf;
  int32_t pbuf_bid;
  uint8_t *buf;
  struct sockaddr_storage addr;
  socklen_t addr_len;
  struct HioLinuxOp *next_free;
  struct HioLinuxOp *next_waiter;
  struct HioLinuxOp *prev_active;
  struct HioLinuxOp *next_active;
  HioMshotListener *mshot;
} HioLinuxOp;

typedef struct {
  int backend; /* HIO_BACKEND_URING or HIO_BACKEND_EPOLL */
  int ring_fd; /* io_uring fd or epoll fd */
  int setup_tier;
  int sqpoll_active;
  uint32_t setup_flags;
  uint32_t features;
  int no_sqarray;

  /* io_uring mmap regions */
  void *sq_ring_ptr;
  size_t sq_ring_sz;
  void *cq_ring_ptr;
  size_t cq_ring_sz;
  struct io_uring_sqe *sqes;
  size_t sqes_sz;
  int single_mmap;

  uint32_t *sq_head;
  uint32_t *sq_tail;
  uint32_t sq_mask;
  uint32_t sq_entries;
  uint32_t *sq_flags;
  uint32_t *sq_array;
  uint32_t pending_sq;

  uint32_t *cq_head;
  uint32_t *cq_tail;
  uint32_t cq_mask;
  struct io_uring_cqe *cqes;

  /* Provided buffer ring (bgid = 1) */
  int pbuf_ready;
  hio_buf_ring_t *pbuf_ring;
  size_t pbuf_ring_sz;
  uint8_t *pbuf_slab;

  /* Multishot accept */
  int mshot_accept_ok;
  HioMshotListener *mshot_head;

  /* Fixed fd table */
  int32_t fixed_fd_cap;
  int *fixed_fd_table;
  int32_t fixed_fd_cursor;
  int32_t *fd_to_fixed;
  int32_t fd_to_fixed_cap;

  HioLinuxWake *wake;
  uint64_t wake_drain_buf;
  int wake_armed;

  int32_t in_flight_count;
  int32_t leaked_slots;
  int closed;

  HioLinuxOp **slots;
  int32_t slots_len;
  int32_t slots_cap;
  int32_t *free_slots;
  int32_t free_slots_len;
  int32_t free_slots_cap;

  HioLinuxOp *free_head;
  int32_t free_count;
  HioLinuxOp *active_head;

  HioLinuxOp **reap_items;
  int32_t reap_len;
  int32_t reap_cap;

  uint8_t imm_buf[HIO_IMM_CAP];
} HioLinuxDriver;

static atomic_int g_linux_leaked_slots = 0;

static int set_nonblock_cloexec(int fd) {
  int fl = fcntl(fd, F_GETFL, 0);
  if (fl < 0) return -1;
  if (fcntl(fd, F_SETFL, fl | O_NONBLOCK) < 0) return -1;
  int fd_fl = fcntl(fd, F_GETFD, 0);
  if (fd_fl >= 0) (void)fcntl(fd, F_SETFD, fd_fl | FD_CLOEXEC);
  return 0;
}

static void pbuf_return_bid(HioLinuxDriver *drv, uint16_t bid) {
  if (!drv || !drv->pbuf_ready || !drv->pbuf_ring || bid >= HIO_PBUF_RING_N) return;
  uint16_t tail = drv->pbuf_ring->tail;
  uint16_t idx = tail & (HIO_PBUF_RING_N - 1);
  hio_buf_entry_t *e = &drv->pbuf_ring->bufs[idx];
  e->addr = (uint64_t)(uintptr_t)(drv->pbuf_slab + (size_t)bid * HIO_PBUF_ENTRY_SZ);
  e->len = HIO_PBUF_ENTRY_SZ;
  e->bid = bid;
  e->resv = 0;
  atomic_store_explicit((_Atomic uint16_t *)&drv->pbuf_ring->tail,
                        (uint16_t)(tail + 1), memory_order_release);
}

static void sqe_set_fd(HioLinuxDriver *drv, struct io_uring_sqe *sqe, int fd) {
  if (drv->fixed_fd_cap > 0 && fd >= 0 && fd < drv->fd_to_fixed_cap && drv->fd_to_fixed[fd] >= 0) {
    sqe->flags |= IOSQE_FIXED_FILE;
    sqe->fd = drv->fd_to_fixed[fd];
  } else {
    sqe->fd = fd;
  }
}

static HioLinuxOp *op_alloc(HioLinuxDriver *drv, int32_t buf_cap) {
  HioLinuxOp *op = drv->free_head;
  if (op) {
    drv->free_head = op->next_free;
    op->next_free = NULL;
    if (drv->free_count > 0) drv->free_count--;
  } else {
    op = (HioLinuxOp *)calloc(1, sizeof(HioLinuxOp));
    if (!op) return NULL;
    int32_t slot = -1;
    if (drv->free_slots_len > 0) {
      slot = drv->free_slots[--drv->free_slots_len];
    } else {
      if (drv->slots_len >= drv->slots_cap) {
        int32_t ncap = drv->slots_cap == 0 ? 64 : drv->slots_cap * 2;
        HioLinuxOp **narr = (HioLinuxOp **)realloc(drv->slots, (size_t)ncap * sizeof(HioLinuxOp *));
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
  op->gen = (op->gen >= 0x7FFFFFFFU) ? 1U : (op->gen + 1U);
  op->op_id = ((uint64_t)op->gen << 32) | (uint32_t)op->slot_idx;
  op->kind = 0;
  op->fd = -1;
  op->events = 0;
  op->res = 0;
  op->in_flight = 0;
  op->cancelled = 0;
  op->close_fd_on_cancel = 0;
  op->consumed = 0;
  op->use_pbuf = 0;
  op->pbuf_bid = -1;
  op->addr_len = sizeof(op->addr);
  op->next_waiter = NULL;
  op->prev_active = NULL;
  op->next_active = NULL;
  op->mshot = NULL;
  return op;
}

static void op_recycle(HioLinuxDriver *drv, HioLinuxOp *op) {
  if (!op) return;
  if (op->use_pbuf && op->pbuf_bid >= 0) {
    pbuf_return_bid(drv, (uint16_t)op->pbuf_bid);
  }
  op->use_pbuf = 0;
  op->pbuf_bid = -1;
  if (op->cap > 65536) {
    free(op->buf);
    op->buf = NULL;
    op->cap = 0;
  }
  op->gen = (op->gen >= 0x7FFFFFFFU) ? 1U : (op->gen + 1U);
  op->op_id = 0;
  op->in_flight = 0;
  op->cancelled = 0;
  op->close_fd_on_cancel = 0;
  op->consumed = 0;
  op->fd = -1;
  op->next_waiter = NULL;
  op->mshot = NULL;
  op->next_free = drv->free_head;
  drv->free_head = op;
  drv->free_count++;
}

static void active_list_add(HioLinuxDriver *drv, HioLinuxOp *op) {
  op->prev_active = NULL;
  op->next_active = drv->active_head;
  if (drv->active_head) drv->active_head->prev_active = op;
  drv->active_head = op;
}

static void active_list_remove(HioLinuxDriver *drv, HioLinuxOp *target) {
  if (target->prev_active) target->prev_active->next_active = target->next_active;
  else if (drv->active_head == target) drv->active_head = target->next_active;
  if (target->next_active) target->next_active->prev_active = target->prev_active;
  target->prev_active = NULL;
  target->next_active = NULL;
}

static HioLinuxOp *active_list_find_by_id(HioLinuxDriver *drv, uint64_t op_id, int *out_reap) {
  if (op_id == 0) return NULL;
  int32_t slot = (int32_t)(uint32_t)(op_id & 0xFFFFFFFFULL);
  uint32_t gen = (uint32_t)(op_id >> 32);
  if (slot < 0 || slot >= drv->slots_len) return NULL;
  HioLinuxOp *op = drv->slots[slot];
  if (!op || op->gen != gen || op->op_id != op_id) return NULL;
  if (out_reap) *out_reap = (op->in_flight || op->mshot != NULL) ? 0 : 1;
  return op;
}

static int reap_push(HioLinuxDriver *drv, HioLinuxOp *op) {
  if (drv->reap_len >= drv->reap_cap) {
    int32_t ncap = drv->reap_cap == 0 ? 64 : drv->reap_cap * 2;
    HioLinuxOp **narr = (HioLinuxOp **)realloc(drv->reap_items, (size_t)ncap * sizeof(HioLinuxOp *));
    if (!narr) return -1;
    drv->reap_items = narr;
    drv->reap_cap = ncap;
  }
  drv->reap_items[drv->reap_len++] = op;
  return 0;
}

/* ---------- io_uring SQE / CQE helpers ---------- */

static struct io_uring_sqe *uring_get_sqe(HioLinuxDriver *drv) {
  uint32_t head = atomic_load_explicit((_Atomic uint32_t *)drv->sq_head, memory_order_acquire);
  uint32_t tail = *drv->sq_tail;
  if (tail - head >= drv->sq_entries) {
    /* Try flushing pending SQEs first */
    if (drv->pending_sq > 0) {
      uint32_t enter_flags = 0;
      if (drv->sqpoll_active && (atomic_load_explicit((_Atomic uint32_t *)drv->sq_flags, memory_order_relaxed) & IORING_SQ_NEED_WAKEUP)) {
        enter_flags |= IORING_ENTER_SQ_WAKEUP;
      }
      int ret = sys_io_uring_enter(drv->ring_fd, drv->pending_sq, 0, enter_flags, NULL, 0);
      if (ret >= 0) {
        drv->pending_sq = 0;
      }
      head = atomic_load_explicit((_Atomic uint32_t *)drv->sq_head, memory_order_acquire);
      if (tail - head >= drv->sq_entries) {
        return NULL;
      }
    } else {
      return NULL;
    }
  }
  uint32_t idx = tail & drv->sq_mask;
  struct io_uring_sqe *sqe = &drv->sqes[idx];
  memset(sqe, 0, sizeof(*sqe));
  return sqe;
}

static void uring_submit_sqe(HioLinuxDriver *drv, struct io_uring_sqe *sqe) {
  uint32_t tail = *drv->sq_tail;
  uint32_t idx = (uint32_t)(sqe - drv->sqes);
  if (!drv->no_sqarray && drv->sq_array != NULL) {
    drv->sq_array[tail & drv->sq_mask] = idx;
  }
  atomic_store_explicit((_Atomic uint32_t *)drv->sq_tail, tail + 1, memory_order_release);
  drv->pending_sq++;
}

static void uring_arm_wake_poll(HioLinuxDriver *drv) {
  if (drv->backend != HIO_BACKEND_URING || drv->wake_armed || drv->closed) return;
  struct io_uring_sqe *sqe = uring_get_sqe(drv);
  if (!sqe) return;
  sqe->opcode = IORING_OP_POLL_ADD;
  sqe->fd = drv->wake->efd;
  sqe->poll32_events = POLLIN;
  sqe->user_data = HIO_TAG_WAKE;
  uring_submit_sqe(drv, sqe);
  drv->wake_armed = 1;
}

static int uring_flush_internal(HioLinuxDriver *drv, int32_t *err_out) {
  uint32_t to_submit = drv->pending_sq;
  if (to_submit == 0) return 0;
  uint32_t flags = 0;
  if (drv->sqpoll_active) {
    uint32_t sf = atomic_load_explicit((_Atomic uint32_t *)drv->sq_flags, memory_order_acquire);
    if (sf & IORING_SQ_NEED_WAKEUP) {
      flags |= IORING_ENTER_SQ_WAKEUP;
    } else {
      drv->pending_sq = 0;
      return (int)to_submit;
    }
  }
  int ret;
  do {
    ret = sys_io_uring_enter(drv->ring_fd, to_submit, 0, flags, NULL, 0);
  } while (ret < 0 && errno == EINTR);
  if (ret < 0) {
    if (err_out) *err_out = errno;
    return -1;
  }
  drv->pending_sq = 0;
  return ret;
}

static HioMshotListener *mshot_get_or_create(HioLinuxDriver *drv, int32_t listen_fd) {
  for (HioMshotListener *m = drv->mshot_head; m != NULL; m = m->next) {
    if (m->listen_fd == listen_fd && !m->closed) return m;
  }
  HioMshotListener *m = (HioMshotListener *)calloc(1, sizeof(HioMshotListener));
  if (!m) return NULL;
  m->listen_fd = listen_fd;
  m->next = drv->mshot_head;
  drv->mshot_head = m;
  return m;
}

static void mshot_push_ready(HioMshotListener *m, int32_t cfd) {
  int32_t count = m->ready_tail - m->ready_head;
  if (count >= m->ready_cap) {
    int32_t ncap = m->ready_cap == 0 ? 16 : m->ready_cap * 2;
    HioAcceptedFd *nr = (HioAcceptedFd *)malloc((size_t)ncap * sizeof(HioAcceptedFd));
    if (!nr) {
      close(cfd);
      return;
    }
    for (int32_t i = 0; i < count; i++) {
      nr[i] = m->ready[(m->ready_head + i) & (m->ready_cap - 1)];
    }
    free(m->ready);
    m->ready = nr;
    m->ready_head = 0;
    m->ready_tail = count;
    m->ready_cap = ncap;
  }
  int32_t idx = m->ready_tail & (m->ready_cap - 1);
  m->ready[idx].fd = cfd;
  m->ready[idx].addr_len = sizeof(m->ready[idx].addr);
  if (getpeername(cfd, (struct sockaddr *)&m->ready[idx].addr, &m->ready[idx].addr_len) != 0) {
    m->ready[idx].addr.ss_family = AF_UNSPEC;
    m->ready[idx].addr_len = 0;
  }
  m->ready_tail++;
}

static int mshot_pop_ready(HioMshotListener *m, HioAcceptedFd *out) {
  if (!m || m->ready_head == m->ready_tail) return 0;
  *out = m->ready[m->ready_head & (m->ready_cap - 1)];
  m->ready_head++;
  return 1;
}

static void mshot_enqueue_waiter(HioMshotListener *m, HioLinuxOp *op) {
  op->mshot = m;
  op->next_waiter = NULL;
  if (m->waiter_tail) {
    m->waiter_tail->next_waiter = op;
    m->waiter_tail = op;
  } else {
    m->waiter_head = op;
    m->waiter_tail = op;
  }
}

static HioLinuxOp *mshot_pop_waiter(HioMshotListener *m) {
  HioLinuxOp *w = m->waiter_head;
  if (!w) return NULL;
  m->waiter_head = w->next_waiter;
  if (!m->waiter_head) m->waiter_tail = NULL;
  w->next_waiter = NULL;
  w->mshot = NULL;
  return w;
}

static void mshot_remove_waiter(HioMshotListener *m, HioLinuxOp *target) {
  HioLinuxOp *prev = NULL;
  HioLinuxOp *cur = m->waiter_head;
  while (cur) {
    if (cur == target) {
      if (prev) prev->next_waiter = cur->next_waiter;
      else m->waiter_head = cur->next_waiter;
      if (m->waiter_tail == cur) m->waiter_tail = prev;
      cur->next_waiter = NULL;
      cur->mshot = NULL;
      return;
    }
    prev = cur;
    cur = cur->next_waiter;
  }
}

static int mshot_arm(HioLinuxDriver *drv, HioMshotListener *m) {
  if (!m || m->armed || m->closed || drv->closed) return 0;
  HioLinuxOp *mop = op_alloc(drv, 0);
  if (!mop) return -1;
  mop->kind = HIO_OP_MSHOT_ACCEPT;
  mop->fd = m->listen_fd;
  mop->events = 1;
  mop->mshot = m;
  mop->in_flight = 1;
  active_list_add(drv, mop);
  drv->in_flight_count++;
  struct io_uring_sqe *sqe = uring_get_sqe(drv);
  if (!sqe) {
    active_list_remove(drv, mop);
    drv->in_flight_count--;
    op_recycle(drv, mop);
    return -1;
  }
  sqe->opcode = IORING_OP_ACCEPT;
  sqe->fd = m->listen_fd;
  sqe->ioprio = IORING_ACCEPT_MULTISHOT;
  sqe->accept_flags = SOCK_NONBLOCK | SOCK_CLOEXEC;
  sqe->user_data = (uint64_t)(uintptr_t)mop;
  uring_submit_sqe(drv, sqe);
  m->armed = 1;
  m->mshot_op = mop;
  return 0;
}

static void submit_oneshot_accept_sqe(HioLinuxDriver *drv, HioLinuxOp *op) {
  op->in_flight = 1;
  active_list_add(drv, op);
  drv->in_flight_count++;
  struct io_uring_sqe *sqe = uring_get_sqe(drv);
  if (!sqe) {
    active_list_remove(drv, op);
    drv->in_flight_count--;
    op->in_flight = 0;
    op->res = -EBUSY;
    reap_push(drv, op);
    return;
  }
  sqe->opcode = IORING_OP_ACCEPT;
  sqe->fd = op->fd;
  sqe->addr = (uint64_t)(uintptr_t)&op->addr;
  sqe->addr2 = (uint64_t)(uintptr_t)&op->addr_len;
  sqe->accept_flags = SOCK_NONBLOCK | SOCK_CLOEXEC;
  sqe->user_data = (uint64_t)(uintptr_t)op;
  uring_submit_sqe(drv, sqe);
}

static void uring_reap_cqes(HioLinuxDriver *drv) {
  uint32_t head = *drv->cq_head;
  uint32_t tail = atomic_load_explicit((_Atomic uint32_t *)drv->cq_tail, memory_order_acquire);
  while (head != tail) {
    struct io_uring_cqe *cqe = &drv->cqes[head & drv->cq_mask];
    uint64_t udata = cqe->user_data;
    int32_t res = cqe->res;
    uint32_t cflags = cqe->flags;
    head++;

    if (udata == 0 || udata == HIO_TAG_CANCEL) {
      continue;
    }
    if (udata == HIO_TAG_WAKE) {
      uint64_t v = 0;
      ssize_t unused = read(drv->wake->efd, &v, sizeof(v));
      (void)unused;
      drv->wake_armed = 0;
      uring_arm_wake_poll(drv);
      continue;
    }

    HioLinuxOp *op = (HioLinuxOp *)(uintptr_t)udata;

    if (op->kind == HIO_OP_MSHOT_ACCEPT) {
      HioMshotListener *m = op->mshot;
      int has_more = (cflags & IORING_CQE_F_MORE) != 0;
      if (!has_more) {
        op->in_flight = 0;
        if (drv->in_flight_count > 0) drv->in_flight_count--;
        active_list_remove(drv, op);
        if (m) {
          m->armed = 0;
          if (m->mshot_op == op) m->mshot_op = NULL;
        }
        op_recycle(drv, op);
      }
      if (!m || m->closed || drv->closed) {
        if (res >= 0) close(res);
        continue;
      }
      if (res == -EINVAL && !m->ever_succeeded) {
        drv->mshot_accept_ok = 0;
        HioLinuxOp *w = mshot_pop_waiter(m);
        if (w) submit_oneshot_accept_sqe(drv, w);
        continue;
      }
      if (res >= 0) {
        m->ever_succeeded = 1;
        (void)set_nonblock_cloexec(res);
        int one = 1;
        (void)setsockopt(res, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        HioLinuxOp *w = mshot_pop_waiter(m);
        if (w) {
          w->res = res;
          w->addr_len = sizeof(w->addr);
          if (getpeername(res, (struct sockaddr *)&w->addr, &w->addr_len) != 0) {
            w->addr.ss_family = AF_UNSPEC;
            w->addr_len = 0;
          }
          reap_push(drv, w);
        } else {
          mshot_push_ready(m, res);
        }
      } else if (res != -ECANCELED) {
        HioLinuxOp *w = mshot_pop_waiter(m);
        if (w) {
          w->res = res;
          reap_push(drv, w);
        }
      }
      if (!has_more && m->waiter_head != NULL && !m->closed && drv->mshot_accept_ok) {
        (void)mshot_arm(drv, m);
      }
      continue;
    }

    op->in_flight = 0;
    if (drv->in_flight_count > 0) drv->in_flight_count--;
    active_list_remove(drv, op);

    if (op->cancelled) {
      if (op->use_pbuf && (cflags & IORING_CQE_F_BUFFER)) {
        op->pbuf_bid = (int32_t)(cflags >> 16);
      }
      if (op->kind == HIO_OP_ACCEPT && res >= 0) {
        close(res);
      } else if (op->close_fd_on_cancel && op->fd >= 0) {
        close(op->fd);
      }
      op_recycle(drv, op);
      continue;
    }

    if (op->kind == HIO_OP_RECV && op->use_pbuf && res == -ENOBUFS) {
      /* Buffer ring exhausted transiently: retry with dedicated op->buf */
      op->use_pbuf = 0;
      op->pbuf_bid = -1;
      int32_t cap = op->cap > 0 ? op->cap : 16384;
      if (!op->buf) {
        uint8_t *nb = (uint8_t *)malloc((size_t)cap);
        if (!nb) {
          op->res = -ENOMEM;
          reap_push(drv, op);
          continue;
        }
        op->buf = nb;
        op->cap = cap;
      }
      op->in_flight = 1;
      active_list_add(drv, op);
      drv->in_flight_count++;
      struct io_uring_sqe *sqe = uring_get_sqe(drv);
      if (!sqe) {
        active_list_remove(drv, op);
        drv->in_flight_count--;
        op->in_flight = 0;
        op->res = -EBUSY;
        reap_push(drv, op);
        continue;
      }
      sqe->opcode = IORING_OP_RECV;
      sqe_set_fd(drv, sqe, op->fd);
      sqe->addr = (uint64_t)(uintptr_t)op->buf;
      sqe->len = (uint32_t)cap;
      sqe->user_data = (uint64_t)(uintptr_t)op;
      uring_submit_sqe(drv, sqe);
      continue;
    }

    if (op->use_pbuf && (cflags & IORING_CQE_F_BUFFER)) {
      op->pbuf_bid = (int32_t)(cflags >> 16);
    }

    op->res = res;
    if (op->kind == HIO_OP_ACCEPT && res >= 0) {
      (void)set_nonblock_cloexec(res);
      int one = 1;
      (void)setsockopt(res, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    }
    reap_push(drv, op);
  }
  atomic_store_explicit((_Atomic uint32_t *)drv->cq_head, head, memory_order_release);
}

static int uring_has_cancelled_accept(HioLinuxDriver *drv, int listen_fd) {
  for (HioLinuxOp *p = drv->active_head; p != NULL; p = p->next_active) {
    if (p->kind == HIO_OP_ACCEPT && p->cancelled &&
        (listen_fd < 0 || p->fd == listen_fd)) {
      return 1;
    }
  }
  return 0;
}

static void uring_retire_cancelled_accepts(HioLinuxDriver *drv, int listen_fd) {
  if (!drv || drv->backend != HIO_BACKEND_URING) return;
  if (!uring_has_cancelled_accept(drv, listen_fd)) return;
  int64_t deadline = hio_linux_mono_now_ns() + 100000000LL; /* 100ms */
  while (uring_has_cancelled_accept(drv, listen_fd)) {
    if (drv->pending_sq > 0) {
      if (uring_flush_internal(drv, NULL) < 0) break;
    }
    uring_reap_cqes(drv);
    if (!uring_has_cancelled_accept(drv, listen_fd)) break;
    if (hio_linux_mono_now_ns() >= deadline) break;

    hio_kernel_timespec_t ts = { 0, 5000000LL }; /* 5ms */
    hio_getevents_arg_t arg;
    memset(&arg, 0, sizeof(arg));
    arg.ts = (uint64_t)(uintptr_t)&ts;
    uint32_t flags = IORING_ENTER_GETEVENTS | IORING_ENTER_EXT_ARG;
    if (drv->sqpoll_active) {
      uint32_t sf = atomic_load_explicit((_Atomic uint32_t *)drv->sq_flags, memory_order_acquire);
      if (sf & IORING_SQ_NEED_WAKEUP) flags |= IORING_ENTER_SQ_WAKEUP;
    }
    int ret;
    do {
      ret = sys_io_uring_enter(drv->ring_fd, 0, 1, flags, &arg, sizeof(arg));
    } while (ret < 0 && errno == EINTR);
    if (ret < 0 && errno == EINVAL) {
      struct pollfd pfd;
      pfd.fd = drv->ring_fd;
      pfd.events = POLLIN;
      pfd.revents = 0;
      int pr;
      do {
        pr = poll(&pfd, 1, 5);
      } while (pr < 0 && errno == EINTR);
      if (pr < 0) break;
    } else if (ret < 0 && errno != ETIME) {
      break;
    }
    uring_reap_cqes(drv);
  }
}

/* ---------- epoll helpers ---------- */

static int epoll_sync_fd(HioLinuxDriver *drv, int fd) {
  uint32_t mask = 0;
  for (HioLinuxOp *p = drv->active_head; p != NULL; p = p->next_active) {
    if (p->fd == fd && !p->cancelled) {
      if (p->events & 1) mask |= EPOLLIN;
      if (p->events & 2) mask |= EPOLLOUT;
    }
  }
  struct epoll_event ev;
  memset(&ev, 0, sizeof(ev));
  ev.events = mask | EPOLLERR | EPOLLHUP;
  ev.data.fd = fd;
  if (mask == 0) {
    (void)epoll_ctl(drv->ring_fd, EPOLL_CTL_DEL, fd, NULL);
    return 0;
  }
  if (epoll_ctl(drv->ring_fd, EPOLL_CTL_MOD, fd, &ev) != 0) {
    if (errno == ENOENT) {
      return epoll_ctl(drv->ring_fd, EPOLL_CTL_ADD, fd, &ev);
    }
    return -1;
  }
  return 0;
}

static int epoll_try_complete_op(HioLinuxDriver *drv, HioLinuxOp *op, uint32_t revents) {
  if (op->cancelled) return 1;
  if (op->kind == HIO_OP_POLL) {
    int32_t ready = 0;
    if (revents & (EPOLLIN | EPOLLERR | EPOLLHUP)) ready |= POLLIN;
    if (revents & (EPOLLOUT | EPOLLERR | EPOLLHUP)) ready |= POLLOUT;
    op->res = ready;
    return 1;
  }
  if (op->kind == HIO_OP_ACCEPT) {
    op->addr_len = sizeof(op->addr);
    int cfd = accept4(op->fd, (struct sockaddr *)&op->addr, &op->addr_len, SOCK_NONBLOCK | SOCK_CLOEXEC);
    if (cfd < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return 0;
      op->res = -errno;
      return 1;
    }
    int one = 1;
    (void)setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    op->res = cfd;
    return 1;
  }
  if (op->kind == HIO_OP_CONNECT) {
    int so_err = 0;
    socklen_t sl = sizeof(so_err);
    if (getsockopt(op->fd, SOL_SOCKET, SO_ERROR, &so_err, &sl) != 0) {
      op->res = -errno;
    } else {
      op->res = so_err == 0 ? 0 : -so_err;
    }
    return 1;
  }
  if (op->kind == HIO_OP_RECV) {
    ssize_t n = recv(op->fd, op->buf, (size_t)op->cap, 0);
    if (n < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return 0;
      op->res = -errno;
      return 1;
    }
    op->res = (int32_t)n;
    return 1;
  }
  return 0;
}

/* ---------- Driver Setup with Tier Degradation ---------- */

static int env_wants_epoll(void) {
  const char *v = getenv("HIO_LINUX_BACKEND");
  if (v && (strcmp(v, "epoll") == 0 || strcmp(v, "EPOLL") == 0)) return 1;
  return 0;
}

static int env_wants_uring(void) {
  const char *v = getenv("HIO_LINUX_BACKEND");
  if (v && (strcmp(v, "uring") == 0 || strcmp(v, "io_uring") == 0)) return 1;
  return 0;
}

static int try_setup_uring(HioLinuxDriver *drv, uint32_t sq_cap, uint32_t cq_mult,
                           int submit_all, int setup_tier, int poll_mode, int poll_arg,
                           int *out_errno) {
  uint32_t base_cq = sq_cap * cq_mult;
  uint32_t base = submit_all ? IORING_SETUP_SUBMIT_ALL : 0;

  uint32_t candidates[6];
  int tiers[6];
  int ncand = 0;

  if (poll_mode == 2) { /* SqPoll */
    candidates[ncand] = IORING_SETUP_SQPOLL | base;
    tiers[ncand] = 4;
    ncand++;
  }

  /* setup_tier: 0=Auto, 1=SingleIssuer, 2=Taskrun, 3=TaskrunNoSqarray, 4=Portable */
  if (setup_tier == 0 || setup_tier == 3 || setup_tier == 1) {
    if (setup_tier == 0 || setup_tier == 3) {
      candidates[ncand] = IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_DEFER_TASKRUN | IORING_SETUP_NO_SQARRAY | base;
      tiers[ncand++] = 3;
    }
    candidates[ncand] = IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_DEFER_TASKRUN | base;
    tiers[ncand++] = 1;
  }
  if (setup_tier == 0 || setup_tier == 1 || setup_tier == 2 || setup_tier == 3) {
    candidates[ncand] = IORING_SETUP_COOP_TASKRUN | IORING_SETUP_TASKRUN_FLAG | base;
    tiers[ncand++] = 2;
  }
  if (submit_all) {
    candidates[ncand] = IORING_SETUP_SUBMIT_ALL;
    tiers[ncand++] = 4;
  }
  candidates[ncand] = 0;
  tiers[ncand++] = 4;

  int ring_fd = -1;
  struct io_uring_params p;
  int chosen_tier = 4;
  int last_err = ENOSYS;

  for (int i = 0; i < ncand; i++) {
    memset(&p, 0, sizeof(p));
    p.flags = candidates[i] | IORING_SETUP_CQSIZE;
    p.cq_entries = base_cq;
    if (candidates[i] & IORING_SETUP_SQPOLL) {
      uint32_t ms = poll_arg > 0 ? (uint32_t)((poll_arg + 999) / 1000) : 1;
      p.sq_thread_idle = ms > 0 ? ms : 1;
    }
    ring_fd = sys_io_uring_setup(sq_cap, &p);
    if (ring_fd >= 0) {
      chosen_tier = tiers[i];
      break;
    }
    last_err = errno;
    if (last_err == EINVAL && (p.flags & IORING_SETUP_CQSIZE)) {
      memset(&p, 0, sizeof(p));
      p.flags = candidates[i];
      if (candidates[i] & IORING_SETUP_SQPOLL) {
        uint32_t ms = poll_arg > 0 ? (uint32_t)((poll_arg + 999) / 1000) : 1;
        p.sq_thread_idle = ms > 0 ? ms : 1;
      }
      ring_fd = sys_io_uring_setup(sq_cap, &p);
      if (ring_fd >= 0) {
        chosen_tier = tiers[i];
        break;
      }
      last_err = errno;
    }
    if (last_err == ENOSYS) break;
  }

  if (ring_fd < 0) {
    if (out_errno) *out_errno = last_err;
    return -1;
  }

  int fd_fl = fcntl(ring_fd, F_GETFD, 0);
  if (fd_fl >= 0) (void)fcntl(ring_fd, F_SETFD, fd_fl | FD_CLOEXEC);

  int no_sqarray = (p.flags & IORING_SETUP_NO_SQARRAY) ? 1 : 0;
  size_t sq_sz = (size_t)p.sq_off.flags + sizeof(uint32_t);
  if (p.sq_off.dropped + sizeof(uint32_t) > sq_sz) sq_sz = (size_t)p.sq_off.dropped + sizeof(uint32_t);
  if (!no_sqarray) {
    size_t arr_end = (size_t)p.sq_off.array + (size_t)p.sq_entries * sizeof(uint32_t);
    if (arr_end > sq_sz) sq_sz = arr_end;
  }
  size_t cq_sz = (size_t)p.cq_off.cqes + (size_t)p.cq_entries * sizeof(struct io_uring_cqe);

  int single_mmap = (p.features & IORING_FEAT_SINGLE_MMAP) ? 1 : 0;
  if (single_mmap && cq_sz > sq_sz) sq_sz = cq_sz;

  void *sq_ptr = mmap(0, sq_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE, ring_fd, IORING_OFF_SQ_RING);
  if (sq_ptr == MAP_FAILED) {
    if (out_errno) *out_errno = errno;
    close(ring_fd);
    return -1;
  }

  void *cq_ptr = sq_ptr;
  if (!single_mmap) {
    cq_ptr = mmap(0, cq_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE, ring_fd, IORING_OFF_CQ_RING);
    if (cq_ptr == MAP_FAILED) {
      if (out_errno) *out_errno = errno;
      munmap(sq_ptr, sq_sz);
      close(ring_fd);
      return -1;
    }
  }

  size_t sqes_sz = (size_t)p.sq_entries * sizeof(struct io_uring_sqe);
  struct io_uring_sqe *sqes = (struct io_uring_sqe *)mmap(
      0, sqes_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE, ring_fd, IORING_OFF_SQES);
  if (sqes == MAP_FAILED) {
    if (out_errno) *out_errno = errno;
    if (!single_mmap) munmap(cq_ptr, cq_sz);
    munmap(sq_ptr, sq_sz);
    close(ring_fd);
    return -1;
  }

  drv->backend = HIO_BACKEND_URING;
  drv->ring_fd = ring_fd;
  drv->setup_tier = chosen_tier;
  drv->sqpoll_active = (p.flags & IORING_SETUP_SQPOLL) ? 1 : 0;
  drv->setup_flags = p.flags;
  drv->features = p.features;
  drv->no_sqarray = no_sqarray;
  drv->sq_ring_ptr = sq_ptr;
  drv->sq_ring_sz = sq_sz;
  drv->cq_ring_ptr = cq_ptr;
  drv->cq_ring_sz = cq_sz;
  drv->sqes = sqes;
  drv->sqes_sz = sqes_sz;
  drv->single_mmap = single_mmap;

  drv->sq_head = (uint32_t *)((char *)sq_ptr + p.sq_off.head);
  drv->sq_tail = (uint32_t *)((char *)sq_ptr + p.sq_off.tail);
  drv->sq_mask = *(uint32_t *)((char *)sq_ptr + p.sq_off.ring_mask);
  drv->sq_entries = *(uint32_t *)((char *)sq_ptr + p.sq_off.ring_entries);
  drv->sq_flags = (uint32_t *)((char *)sq_ptr + p.sq_off.flags);
  drv->sq_array = no_sqarray ? NULL : (uint32_t *)((char *)sq_ptr + p.sq_off.array);

  drv->cq_head = (uint32_t *)((char *)cq_ptr + p.cq_off.head);
  drv->cq_tail = (uint32_t *)((char *)cq_ptr + p.cq_off.tail);
  drv->cq_mask = *(uint32_t *)((char *)cq_ptr + p.cq_off.ring_mask);
  drv->cqes = (struct io_uring_cqe *)((char *)cq_ptr + p.cq_off.cqes);

  /* Probe multishot accept and setup provided buffer ring (graceful fallback on older kernels) */
  drv->mshot_accept_ok = 0;
  hio_probe_t probe;
  memset(&probe, 0, sizeof(probe));
  probe.ops_len = 64;
  if (sys_io_uring_register(ring_fd, IORING_REGISTER_PROBE, &probe, 64) == 0) {
    for (uint8_t i = 0; i < probe.ops_len && i < 64; i++) {
      if (probe.ops[i].op == IORING_OP_ACCEPT && (probe.ops[i].flags & IO_URING_OP_SUPPORTED)) {
        /* Try multishot accept optimistically; auto-disables cleanly if kernel rejects -EINVAL */
        drv->mshot_accept_ok = 1;
      }
    }
  }

  void *pbuf_ring_mem = NULL;
  size_t ring_bytes = HIO_PBUF_RING_N * sizeof(hio_buf_entry_t);
  if (posix_memalign(&pbuf_ring_mem, 4096, ring_bytes) == 0 && pbuf_ring_mem != NULL) {
    memset(pbuf_ring_mem, 0, ring_bytes);
    uint8_t *slab = (uint8_t *)malloc((size_t)HIO_PBUF_RING_N * HIO_PBUF_ENTRY_SZ);
    if (slab != NULL) {
      hio_buf_ring_t *br = (hio_buf_ring_t *)pbuf_ring_mem;
      for (uint16_t bid = 0; bid < HIO_PBUF_RING_N; bid++) {
        br->bufs[bid].addr = (uint64_t)(uintptr_t)(slab + (size_t)bid * HIO_PBUF_ENTRY_SZ);
        br->bufs[bid].len = HIO_PBUF_ENTRY_SZ;
        br->bufs[bid].bid = bid;
        br->bufs[bid].resv = 0;
      }
      br->tail = HIO_PBUF_RING_N;
      hio_buf_reg_t reg;
      memset(&reg, 0, sizeof(reg));
      reg.ring_addr = (uint64_t)(uintptr_t)br;
      reg.ring_entries = HIO_PBUF_RING_N;
      reg.bgid = HIO_PBUF_BGID;
      if (sys_io_uring_register(ring_fd, IORING_REGISTER_PBUF_RING, &reg, 1) == 0) {
        drv->pbuf_ready = 1;
        drv->pbuf_ring = br;
        drv->pbuf_ring_sz = ring_bytes;
        drv->pbuf_slab = slab;
      } else {
        free(slab);
        free(pbuf_ring_mem);
      }
    } else {
      free(pbuf_ring_mem);
    }
  }
  return 0;
}

static int try_setup_epoll(HioLinuxDriver *drv, int *out_errno) {
  int efd = epoll_create1(EPOLL_CLOEXEC);
  if (efd < 0) {
    if (out_errno) *out_errno = errno;
    return -1;
  }
  struct epoll_event ev;
  memset(&ev, 0, sizeof(ev));
  ev.events = EPOLLIN;
  ev.data.fd = drv->wake->efd;
  if (epoll_ctl(efd, EPOLL_CTL_ADD, drv->wake->efd, &ev) != 0) {
    if (out_errno) *out_errno = errno;
    close(efd);
    return -1;
  }
  drv->backend = HIO_BACKEND_EPOLL;
  drv->ring_fd = efd;
  drv->setup_tier = 4;
  drv->sqpoll_active = 0;
  return 0;
}

MOONBIT_FFI_EXPORT
void *hio_linux_driver_new(int32_t backend_pref, int32_t sq_cap, int32_t cq_mult,
                           int32_t fixed_fd_cap, int32_t submit_all,
                           int32_t setup_tier, int32_t poll_mode, int32_t poll_arg,
                           int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)calloc(1, sizeof(HioLinuxDriver));
  if (!drv) {
    if (err_out) *err_out = ENOMEM;
    return NULL;
  }
  drv->ring_fd = -1;

  int wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
  if (wake_fd < 0) {
    if (err_out) *err_out = errno;
    free(drv);
    return NULL;
  }
  HioLinuxWake *w = (HioLinuxWake *)calloc(1, sizeof(HioLinuxWake));
  if (!w) {
    close(wake_fd);
    free(drv);
    if (err_out) *err_out = ENOMEM;
    return NULL;
  }
  atomic_init(&w->refcnt, 1);
  atomic_init(&w->closed, 0);
  w->efd = wake_fd;
  drv->wake = w;

  /* backend_pref: 0 = Auto, 1 = IoUring, 2 = Epoll */
  int want = backend_pref;
  if (want == 0) {
    if (env_wants_epoll()) want = 2;
    else if (env_wants_uring()) want = 1;
  }

  int setup_err = 0;
  if (want == 2) {
    if (try_setup_epoll(drv, &setup_err) != 0) {
      if (err_out) *err_out = setup_err;
      wake_release_raw(w);
      free(drv);
      return NULL;
    }
  } else {
    if (try_setup_uring(drv, (uint32_t)sq_cap, (uint32_t)cq_mult, submit_all,
                        setup_tier, poll_mode, poll_arg, &setup_err) == 0) {
      if (fixed_fd_cap > 0) {
        int *ft = (int *)malloc((size_t)fixed_fd_cap * sizeof(int));
        if (ft) {
          for (int32_t i = 0; i < fixed_fd_cap; i++) ft[i] = -1;
          if (sys_io_uring_register(drv->ring_fd, IORING_REGISTER_FILES, ft, (unsigned int)fixed_fd_cap) == 0) {
            drv->fixed_fd_cap = fixed_fd_cap;
            drv->fixed_fd_table = ft;
          } else {
            free(ft);
          }
        }
      }
      uring_arm_wake_poll(drv);
    } else if (want == 0) {
      if (try_setup_epoll(drv, &setup_err) != 0) {
        if (err_out) *err_out = setup_err;
        wake_release_raw(w);
        free(drv);
        return NULL;
      }
    } else {
      if (err_out) *err_out = setup_err;
      wake_release_raw(w);
      free(drv);
      return NULL;
    }
  }
  return drv;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_caps(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv) return 0;
  int32_t mask = 0;
  if (drv->pbuf_ready) mask |= 1;
  if (drv->mshot_accept_ok) mask |= 2;
  if (drv->fixed_fd_cap > 0) mask |= 4;
  return mask;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_register_fd(void *ptr, int32_t fd) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || drv->backend != HIO_BACKEND_URING || drv->fixed_fd_cap <= 0 || fd < 0) {
    return -1;
  }
  if (fd < drv->fd_to_fixed_cap && drv->fd_to_fixed[fd] >= 0) {
    return drv->fd_to_fixed[fd];
  }
  if (fd >= drv->fd_to_fixed_cap) {
    int32_t ncap = drv->fd_to_fixed_cap == 0 ? 128 : drv->fd_to_fixed_cap * 2;
    while (ncap <= fd) ncap *= 2;
    int32_t *nb = (int32_t *)realloc(drv->fd_to_fixed, (size_t)ncap * sizeof(int32_t));
    if (!nb) return -1;
    for (int32_t i = drv->fd_to_fixed_cap; i < ncap; i++) nb[i] = -1;
    drv->fd_to_fixed = nb;
    drv->fd_to_fixed_cap = ncap;
  }
  int32_t slot = -1;
  for (int32_t n = 0; n < drv->fixed_fd_cap; n++) {
    int32_t cand = (drv->fixed_fd_cursor + n) % drv->fixed_fd_cap;
    if (drv->fixed_fd_table[cand] < 0) {
      slot = cand;
      drv->fixed_fd_cursor = (cand + 1) % drv->fixed_fd_cap;
      break;
    }
  }
  if (slot < 0) return -1;
  int new_fd = fd;
  hio_files_update_t upd;
  memset(&upd, 0, sizeof(upd));
  upd.offset = (uint32_t)slot;
  upd.fds = (uint64_t)(uintptr_t)&new_fd;
  if (sys_io_uring_register(drv->ring_fd, IORING_REGISTER_FILES_UPDATE, &upd, 1) <= 0) {
    return -1;
  }
  drv->fixed_fd_table[slot] = fd;
  drv->fd_to_fixed[fd] = slot;
  return slot;
}

MOONBIT_FFI_EXPORT
void hio_linux_unregister_fd(void *ptr, int32_t fd) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->fixed_fd_cap <= 0 || fd < 0 || fd >= drv->fd_to_fixed_cap) return;
  int32_t slot = drv->fd_to_fixed[fd];
  if (slot < 0 || slot >= drv->fixed_fd_cap) return;
  int minus_one = -1;
  hio_files_update_t upd;
  memset(&upd, 0, sizeof(upd));
  upd.offset = (uint32_t)slot;
  upd.fds = (uint64_t)(uintptr_t)&minus_one;
  if (!drv->closed && drv->ring_fd >= 0) {
    (void)sys_io_uring_register(drv->ring_fd, IORING_REGISTER_FILES_UPDATE, &upd, 1);
  }
  drv->fixed_fd_table[slot] = -1;
  drv->fd_to_fixed[fd] = -1;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_is_null(void *ptr) {
  return ptr == NULL ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_reactor_kind(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  return drv ? drv->backend : HIO_BACKEND_EPOLL;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_setup_tier(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  return drv ? drv->setup_tier : 4;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_sqpoll_active(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  return drv ? drv->sqpoll_active : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_in_flight(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  return drv ? drv->in_flight_count : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_leaked_slots(void *ptr) {
  if (!ptr) return atomic_load_explicit(&g_linux_leaked_slots, memory_order_relaxed);
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  return drv->leaked_slots;
}

MOONBIT_FFI_EXPORT
void *hio_linux_wake_get(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  MbLinuxWake *mw = (MbLinuxWake *)moonbit_make_external_object(
      mb_linux_wake_finalize, sizeof(MbLinuxWake));
  if (drv && drv->wake) {
    atomic_fetch_add_explicit(&drv->wake->refcnt, 1, memory_order_relaxed);
    mw->w = drv->wake;
  } else {
    mw->w = NULL;
  }
  return mw;
}

MOONBIT_FFI_EXPORT
void hio_linux_wake_trigger(void *mb_wake) {
  MbLinuxWake *mw = (MbLinuxWake *)mb_wake;
  if (mw && mw->w) wake_trigger_raw(mw->w);
}

typedef struct {
  HioLinuxWake *w;
  int32_t delay_ms;
} WakeThreadArg;

static void *wake_thread_main(void *arg) {
  WakeThreadArg *a = (WakeThreadArg *)arg;
  if (a->delay_ms > 0) {
    struct timespec ts;
    ts.tv_sec = a->delay_ms / 1000;
    ts.tv_nsec = (long)(a->delay_ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
  }
  wake_trigger_raw(a->w);
  wake_release_raw(a->w);
  free(a);
  return NULL;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_wake_spawn_test_thread(void *mb_wake, int32_t delay_ms) {
  MbLinuxWake *mw = (MbLinuxWake *)mb_wake;
  if (!mw || !mw->w) return -1;
  WakeThreadArg *a = (WakeThreadArg *)malloc(sizeof(WakeThreadArg));
  if (!a) return -1;
  atomic_fetch_add_explicit(&mw->w->refcnt, 1, memory_order_relaxed);
  a->w = mw->w;
  a->delay_ms = delay_ms;
  pthread_t th;
  if (pthread_create(&th, NULL, wake_thread_main, a) != 0) {
    wake_release_raw(a->w);
    free(a);
    return -1;
  }
  pthread_detach(th);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_flush(void *ptr, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  if (drv->backend == HIO_BACKEND_URING) {
    return uring_flush_internal(drv, err_out);
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_wait(void *ptr, int32_t timeout_ms, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed) {
    if (err_out) *err_out = EBADF;
    return -1;
  }

  if (drv->backend == HIO_BACKEND_URING) {
    uring_arm_wake_poll(drv);
    /* Harvest already-available CQEs before blocking */
    uring_reap_cqes(drv);
    if (drv->reap_len > 0) {
      if (drv->pending_sq > 0) (void)uring_flush_internal(drv, NULL);
      return drv->reap_len;
    }

    uint32_t to_submit = drv->pending_sq;
    uint32_t flags = IORING_ENTER_GETEVENTS;
    if (drv->sqpoll_active) {
      uint32_t sf = atomic_load_explicit((_Atomic uint32_t *)drv->sq_flags, memory_order_acquire);
      if (sf & IORING_SQ_NEED_WAKEUP) flags |= IORING_ENTER_SQ_WAKEUP;
    }

    int ret = 0;
    if (timeout_ms == 0) {
      uint32_t sf = atomic_load_explicit((_Atomic uint32_t *)drv->sq_flags, memory_order_acquire);
      if (to_submit > 0 || (sf & IORING_SQ_TASKRUN)) {
        do {
          ret = sys_io_uring_enter(drv->ring_fd, to_submit, 0, flags, NULL, 0);
        } while (ret < 0 && errno == EINTR);
        if (ret >= 0) drv->pending_sq = 0;
      }
    } else if (timeout_ms < 0) {
      do {
        ret = sys_io_uring_enter(drv->ring_fd, to_submit, 1, flags, NULL, 0);
      } while (ret < 0 && errno == EINTR);
      if (ret >= 0) drv->pending_sq = 0;
    } else {
      hio_kernel_timespec_t ts;
      ts.tv_sec = timeout_ms / 1000;
      ts.tv_nsec = (long long)(timeout_ms % 1000) * 1000000LL;
      hio_getevents_arg_t arg;
      memset(&arg, 0, sizeof(arg));
      arg.ts = (uint64_t)(uintptr_t)&ts;
      do {
        ret = sys_io_uring_enter(drv->ring_fd, to_submit, 1,
                                 flags | IORING_ENTER_EXT_ARG, &arg, sizeof(arg));
      } while (ret < 0 && errno == EINTR);
      if (ret < 0 && errno == ETIME) {
        ret = 0;
      } else if (ret < 0 && errno == EINVAL) {
        /* Fallback for kernels < 5.11 without EXT_ARG */
        if (to_submit > 0) {
          (void)sys_io_uring_enter(drv->ring_fd, to_submit, 0, 0, NULL, 0);
          drv->pending_sq = 0;
        }
        struct pollfd pfd;
        pfd.fd = drv->ring_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr;
        do {
          pr = poll(&pfd, 1, timeout_ms);
        } while (pr < 0 && errno == EINTR);
        ret = pr < 0 ? -1 : 0;
      }
      if (ret >= 0) drv->pending_sq = 0;
    }

    if (ret < 0) {
      if (err_out) *err_out = errno;
      return -1;
    }
    uring_reap_cqes(drv);
    return drv->reap_len;
  }

  /* epoll fallback */
  if (drv->reap_len > 0) {
    return drv->reap_len;
  }
  struct epoll_event evs[128];
  int n = epoll_wait(drv->ring_fd, evs, 128, timeout_ms);
  if (n < 0) {
    if (errno == EINTR) return 0;
    if (err_out) *err_out = errno;
    return -1;
  }
  for (int i = 0; i < n; i++) {
    int fd = evs[i].data.fd;
    if (fd == drv->wake->efd) {
      uint64_t v = 0;
      ssize_t unused = read(drv->wake->efd, &v, sizeof(v));
      (void)unused;
      continue;
    }
    HioLinuxOp *cur = drv->active_head;
    int need_sync = 0;
    while (cur != NULL) {
      HioLinuxOp *next = cur->next_active;
      if (cur->fd == fd) {
        int want_in = (cur->events & 1) && (evs[i].events & (EPOLLIN | EPOLLERR | EPOLLHUP));
        int want_out = (cur->events & 2) && (evs[i].events & (EPOLLOUT | EPOLLERR | EPOLLHUP));
        if (cur->cancelled || ((want_in || want_out) && epoll_try_complete_op(drv, cur, evs[i].events))) {
          active_list_remove(drv, cur);
          cur->in_flight = 0;
          if (drv->in_flight_count > 0) drv->in_flight_count--;
          need_sync = 1;
          if (cur->cancelled) {
            op_recycle(drv, cur);
          } else {
            reap_push(drv, cur);
          }
        }
      }
      cur = next;
    }
    if (need_sync) {
      (void)epoll_sync_fd(drv, fd);
    }
  }
  return drv->reap_len;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_driver_reap_batch(void *ptr, int32_t offset, int64_t *ids_out,
                                    int32_t *res_out, int32_t max_n) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || offset < 0 || offset >= drv->reap_len || max_n <= 0) return 0;
  int32_t avail = drv->reap_len - offset;
  int32_t n = avail < max_n ? avail : max_n;
  for (int32_t i = 0; i < n; i++) {
    HioLinuxOp *op = drv->reap_items[offset + i];
    ids_out[i] = (int64_t)op->op_id;
    res_out[i] = op->res;
    op->consumed = 1;
  }
  return n;
}

MOONBIT_FFI_EXPORT
void hio_linux_driver_reap_unconsume(void *ptr, int32_t idx) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return;
  drv->reap_items[idx]->consumed = 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_linux_driver_reap_peer(void *ptr, int32_t idx) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  HioLinuxOp *op = drv->reap_items[idx];
  char ip[INET6_ADDRSTRLEN];
  ip[0] = '\0';
  if (op->addr.ss_family == AF_INET) {
    struct sockaddr_in *sin = (struct sockaddr_in *)&op->addr;
    (void)inet_ntop(AF_INET, &sin->sin_addr, ip, sizeof(ip));
  } else if (op->addr.ss_family == AF_INET6) {
    struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)&op->addr;
    (void)inet_ntop(AF_INET6, &sin6->sin6_addr, ip, sizeof(ip));
  }
  return make_cstr_bytes(ip);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_linux_driver_reap_bytes(void *ptr, int32_t idx) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  HioLinuxOp *op = drv->reap_items[idx];
  if (op->res <= 0) return moonbit_make_bytes(0, 0);
  int32_t n = op->res;
  if (op->use_pbuf && op->pbuf_bid >= 0 && op->pbuf_bid < HIO_PBUF_RING_N && drv->pbuf_slab) {
    if (n > HIO_PBUF_ENTRY_SZ) n = HIO_PBUF_ENTRY_SZ;
    moonbit_bytes_t b = moonbit_make_bytes(n, 0);
    memcpy(b, drv->pbuf_slab + (size_t)op->pbuf_bid * HIO_PBUF_ENTRY_SZ, (size_t)n);
    return b;
  }
  if (!op->buf) return moonbit_make_bytes(0, 0);
  if (n > op->cap) n = op->cap;
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, op->buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
void hio_linux_driver_reap_release(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv) return;
  for (int32_t i = 0; i < drv->reap_len; i++) {
    HioLinuxOp *op = drv->reap_items[i];
    if (op->cancelled || !op->consumed) {
      if (op->kind == HIO_OP_ACCEPT && op->res >= 0) {
        close(op->res);
        op->res = -1;
      } else if (op->kind == HIO_OP_CONNECT && op->fd >= 0) {
        close(op->fd);
        op->fd = -1;
      }
    }
    op_recycle(drv, op);
  }
  drv->reap_len = 0;
}

MOONBIT_FFI_EXPORT
void hio_linux_driver_reclaim(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv) return;
  HioLinuxOp *kept_head = NULL;
  int32_t kept = 0;
  HioLinuxOp *p = drv->free_head;
  while (p) {
    HioLinuxOp *next = p->next_free;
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
void hio_linux_driver_close(void *ptr) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv) return;
  if (drv->closed) return;
  drv->closed = 1;

  if (drv->wake) {
    atomic_store_explicit(&drv->wake->closed, 1, memory_order_release);
  }

  /* Close any multishot listener state & queued fds */
  HioMshotListener *m = drv->mshot_head;
  while (m) {
    m->closed = 1;
    while (m->waiter_head) {
      HioLinuxOp *w = mshot_pop_waiter(m);
      op_recycle(drv, w);
    }
    HioAcceptedFd afd;
    while (mshot_pop_ready(m, &afd)) {
      if (afd.fd >= 0) close(afd.fd);
    }
    m = m->next;
  }

  /* Release any unconsumed reap items */
  hio_linux_driver_reap_release(drv);

  if (drv->backend == HIO_BACKEND_URING) {
    /* Cancel any remaining in-flight operations and drain briefly */
    for (HioLinuxOp *p = drv->active_head; p != NULL; p = p->next_active) {
      p->cancelled = 1;
      if (p->kind == HIO_OP_CONNECT) p->close_fd_on_cancel = 1;
      struct io_uring_sqe *sqe = uring_get_sqe(drv);
      if (sqe) {
        sqe->opcode = IORING_OP_ASYNC_CANCEL;
        sqe->addr = (uint64_t)(uintptr_t)p;
        sqe->user_data = HIO_TAG_CANCEL;
        uring_submit_sqe(drv, sqe);
      }
    }
    if (drv->pending_sq > 0) {
      (void)uring_flush_internal(drv, NULL);
    }
    int64_t deadline = hio_linux_mono_now_ns() + 100000000LL; /* 100ms */
    while (drv->in_flight_count > 0 && hio_linux_mono_now_ns() < deadline) {
      hio_kernel_timespec_t ts = { 0, 5000000LL };
      hio_getevents_arg_t arg;
      memset(&arg, 0, sizeof(arg));
      arg.ts = (uint64_t)(uintptr_t)&ts;
      int ret;
      do {
        ret = sys_io_uring_enter(drv->ring_fd, 0, 1,
                                 IORING_ENTER_GETEVENTS | IORING_ENTER_EXT_ARG,
                                 &arg, sizeof(arg));
      } while (ret < 0 && errno == EINTR);
      if (ret < 0 && errno == EINVAL) {
        struct pollfd pfd;
        pfd.fd = drv->ring_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr;
        do {
          pr = poll(&pfd, 1, 5);
        } while (pr < 0 && errno == EINTR);
        if (pr < 0) break;
      } else if (ret < 0 && errno != ETIME) {
        break;
      }
      uring_reap_cqes(drv);
      hio_linux_driver_reap_release(drv);
    }

    if (drv->in_flight_count > 0) {
      /* Deliberately do NOT free in-flight HioLinuxOp slots/buffers/pbuf while kernel still holds pointers */
      drv->leaked_slots += drv->in_flight_count;
      atomic_fetch_add_explicit(&g_linux_leaked_slots, drv->in_flight_count, memory_order_relaxed);
    } else {
      HioLinuxOp *p = drv->active_head;
      while (p) {
        HioLinuxOp *next = p->next_active;
        free(p->buf);
        free(p);
        p = next;
      }
      drv->active_head = NULL;
      if (drv->pbuf_ready) {
        hio_buf_reg_t reg;
        memset(&reg, 0, sizeof(reg));
        reg.bgid = HIO_PBUF_BGID;
        (void)sys_io_uring_register(drv->ring_fd, IORING_UNREGISTER_PBUF_RING, &reg, 1);
        free(drv->pbuf_slab);
        free(drv->pbuf_ring);
        drv->pbuf_slab = NULL;
        drv->pbuf_ring = NULL;
        drv->pbuf_ready = 0;
      }
    }

    if (drv->fixed_fd_cap > 0) {
      (void)sys_io_uring_register(drv->ring_fd, IORING_UNREGISTER_FILES, NULL, 0);
    }
    free(drv->fixed_fd_table);
    free(drv->fd_to_fixed);
    drv->fixed_fd_table = NULL;
    drv->fd_to_fixed = NULL;

    if (drv->sqes) munmap(drv->sqes, drv->sqes_sz);
    if (!drv->single_mmap && drv->cq_ring_ptr) munmap(drv->cq_ring_ptr, drv->cq_ring_sz);
    if (drv->sq_ring_ptr) munmap(drv->sq_ring_ptr, drv->sq_ring_sz);
    if (drv->ring_fd >= 0) close(drv->ring_fd);
  } else {
    if (drv->ring_fd >= 0) close(drv->ring_fd);
    HioLinuxOp *p = drv->active_head;
    while (p) {
      HioLinuxOp *next = p->next_active;
      if (p->kind == HIO_OP_CONNECT) p->close_fd_on_cancel = 1;
      if (p->close_fd_on_cancel && p->fd >= 0) close(p->fd);
      free(p->buf);
      free(p);
      p = next;
    }
    drv->active_head = NULL;
  }

  m = drv->mshot_head;
  while (m) {
    HioMshotListener *mn = m->next;
    free(m->ready);
    free(m);
    m = mn;
  }
  drv->mshot_head = NULL;

  HioLinuxOp *fp = drv->free_head;
  while (fp) {
    HioLinuxOp *next = fp->next_free;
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

/* ---------- Async Operations & Cancellation ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_linux_op_cancel(void *ptr, int64_t op_id) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || op_id <= 0) return 0;
  int in_reap = 0;
  HioLinuxOp *op = active_list_find_by_id(drv, (uint64_t)op_id, &in_reap);
  if (!op) return 0;
  if (in_reap) {
    if (op->cancelled) return 0;
    op->cancelled = 1;
    if (op->kind == HIO_OP_ACCEPT && op->res >= 0) {
      close(op->res);
      op->res = -1;
    } else if (op->kind == HIO_OP_CONNECT && op->fd >= 0) {
      close(op->fd);
      op->fd = -1;
    }
    return 1;
  }
  if (op->mshot != NULL && op->kind == HIO_OP_ACCEPT) {
    mshot_remove_waiter(op->mshot, op);
    op_recycle(drv, op);
    return 1;
  }
  op->cancelled = 1;
  if (op->kind == HIO_OP_CONNECT) {
    op->close_fd_on_cancel = 1;
  }
  if (drv->backend == HIO_BACKEND_URING) {
    struct io_uring_sqe *sqe = uring_get_sqe(drv);
    if (sqe) {
      sqe->opcode = IORING_OP_ASYNC_CANCEL;
      sqe->addr = (uint64_t)(uintptr_t)op;
      sqe->user_data = HIO_TAG_CANCEL;
      uring_submit_sqe(drv, sqe);
    }
    if (op->kind == HIO_OP_ACCEPT) {
      uring_retire_cancelled_accepts(drv, op->fd);
    }
    /* NEVER free or recycle `op` here; CQE reap will do it! */
    return 1;
  } else {
    int fd = op->fd;
    active_list_remove(drv, op);
    if (drv->in_flight_count > 0) drv->in_flight_count--;
    (void)epoll_sync_fd(drv, fd);
    if (op->close_fd_on_cancel && op->fd >= 0) close(op->fd);
    op_recycle(drv, op);
    return 1;
  }
}

MOONBIT_FFI_EXPORT
void hio_linux_listener_close(void *ptr, int32_t listen_fd) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv) return;
  for (HioMshotListener *m = drv->mshot_head; m != NULL; m = m->next) {
    if (m->listen_fd == listen_fd && !m->closed) {
      m->closed = 1;
      while (m->waiter_head) {
        HioLinuxOp *w = mshot_pop_waiter(m);
        w->res = -ECANCELED;
        reap_push(drv, w);
      }
      HioAcceptedFd afd;
      while (mshot_pop_ready(m, &afd)) {
        if (afd.fd >= 0) close(afd.fd);
      }
      if (m->armed && m->mshot_op && !drv->closed && drv->backend == HIO_BACKEND_URING) {
        m->mshot_op->cancelled = 1;
        struct io_uring_sqe *sqe = uring_get_sqe(drv);
        if (sqe) {
          sqe->opcode = IORING_OP_ASYNC_CANCEL;
          sqe->addr = (uint64_t)(uintptr_t)m->mshot_op;
          sqe->user_data = HIO_TAG_CANCEL;
          uring_submit_sqe(drv, sqe);
        }
        (void)uring_flush_internal(drv, NULL);
      }
    }
  }
}

MOONBIT_FFI_EXPORT
int64_t hio_linux_op_poll_fd(void *ptr, int32_t fd, int32_t events, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || fd < 0) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  HioLinuxOp *op = op_alloc(drv, 0);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_POLL;
  op->fd = fd;
  op->events = events;
  op->in_flight = 1;
  active_list_add(drv, op);
  drv->in_flight_count++;

  if (drv->backend == HIO_BACKEND_URING) {
    struct io_uring_sqe *sqe = uring_get_sqe(drv);
    if (!sqe) {
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = EBUSY;
      return -1;
    }
    uint32_t pe = 0;
    if (events & 1) pe |= POLLIN;
    if (events & 2) pe |= POLLOUT;
    sqe->opcode = IORING_OP_POLL_ADD;
    sqe_set_fd(drv, sqe, fd);
    sqe->poll32_events = pe;
    sqe->user_data = (uint64_t)(uintptr_t)op;
    uring_submit_sqe(drv, sqe);
  } else {
    if (epoll_sync_fd(drv, fd) != 0) {
      int e = errno;
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_linux_op_accept(void *ptr, int32_t listen_fd, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || listen_fd < 0) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  if (drv->backend == HIO_BACKEND_URING && drv->mshot_accept_ok) {
    HioMshotListener *m = mshot_get_or_create(drv, listen_fd);
    if (!m) {
      if (err_out) *err_out = ENOMEM;
      return -1;
    }
    HioAcceptedFd ready_fd;
    if (mshot_pop_ready(m, &ready_fd)) {
      HioLinuxOp *op = op_alloc(drv, 0);
      if (!op) {
        close(ready_fd.fd);
        if (err_out) *err_out = ENOMEM;
        return -1;
      }
      op->kind = HIO_OP_ACCEPT;
      op->fd = listen_fd;
      op->res = ready_fd.fd;
      op->addr = ready_fd.addr;
      op->addr_len = ready_fd.addr_len;
      reap_push(drv, op);
      return (int64_t)op->op_id;
    }
    HioLinuxOp *op = op_alloc(drv, 0);
    if (!op) {
      if (err_out) *err_out = ENOMEM;
      return -1;
    }
    op->kind = HIO_OP_ACCEPT;
    op->fd = listen_fd;
    op->events = 1;
    op->addr_len = sizeof(op->addr);
    if (!m->armed) {
      if (mshot_arm(drv, m) != 0) {
        /* Fallback cleanly to oneshot if ring was momentarily busy */
        submit_oneshot_accept_sqe(drv, op);
        return (int64_t)op->op_id;
      }
    }
    mshot_enqueue_waiter(m, op);
    return (int64_t)op->op_id;
  }
  if (drv->backend == HIO_BACKEND_URING) {
    uring_retire_cancelled_accepts(drv, listen_fd);
  }
  HioLinuxOp *op = op_alloc(drv, 0);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_ACCEPT;
  op->fd = listen_fd;
  op->events = 1;
  op->addr_len = sizeof(op->addr);

  if (drv->backend == HIO_BACKEND_URING) {
    submit_oneshot_accept_sqe(drv, op);
  } else {
    op->in_flight = 1;
    active_list_add(drv, op);
    drv->in_flight_count++;
    if (epoll_sync_fd(drv, listen_fd) != 0) {
      int e = errno;
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_linux_op_connect(void *ptr, const uint8_t *host, int32_t host_len,
                             int32_t port, int32_t *fd_out, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  char host_buf[256];
  if (host_len <= 0 || host_len >= (int32_t)sizeof(host_buf)) {
    if (err_out) *err_out = EINVAL;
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
  int gai = getaddrinfo(host_buf, port_buf, &hints, &res);
  if (gai != 0 || !res) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }

  int sfd = -1;
  struct sockaddr_storage ss;
  socklen_t slen = 0;
  for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
    sfd = socket(p->ai_family, p->ai_socktype | SOCK_NONBLOCK | SOCK_CLOEXEC, p->ai_protocol);
    if (sfd >= 0) {
      memcpy(&ss, p->ai_addr, p->ai_addrlen);
      slen = (socklen_t)p->ai_addrlen;
      break;
    }
  }
  freeaddrinfo(res);
  if (sfd < 0) {
    if (err_out) *err_out = errno;
    return -1;
  }
  int one = 1;
  (void)setsockopt(sfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

  HioLinuxOp *op = op_alloc(drv, 0);
  if (!op) {
    close(sfd);
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_CONNECT;
  op->fd = sfd;
  op->events = 2;
  memcpy(&op->addr, &ss, slen);
  op->addr_len = slen;
  op->in_flight = 1;
  if (fd_out) *fd_out = sfd;

  if (drv->backend == HIO_BACKEND_URING) {
    active_list_add(drv, op);
    drv->in_flight_count++;
    struct io_uring_sqe *sqe = uring_get_sqe(drv);
    if (!sqe) {
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      close(sfd);
      if (fd_out) *fd_out = -1;
      if (err_out) *err_out = EBUSY;
      return -1;
    }
    sqe->opcode = IORING_OP_CONNECT;
    sqe->fd = sfd;
    sqe->addr = (uint64_t)(uintptr_t)&op->addr;
    sqe->off = (uint64_t)op->addr_len;
    sqe->user_data = (uint64_t)(uintptr_t)op;
    uring_submit_sqe(drv, sqe);
  } else {
    int rc = connect(sfd, (struct sockaddr *)&op->addr, op->addr_len);
    if (rc == 0) {
      op->in_flight = 0;
      op->res = 0;
      reap_push(drv, op);
      return (int64_t)op->op_id;
    }
    if (errno != EINPROGRESS) {
      int e = errno;
      op_recycle(drv, op);
      close(sfd);
      if (fd_out) *fd_out = -1;
      if (err_out) *err_out = e;
      return -1;
    }
    active_list_add(drv, op);
    drv->in_flight_count++;
    if (epoll_sync_fd(drv, sfd) != 0) {
      int e = errno;
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      close(sfd);
      if (fd_out) *fd_out = -1;
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int32_t hio_linux_try_recv(void *ptr, int32_t fd, int32_t cap, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || fd < 0 || cap <= 0) {
    if (err_out) *err_out = EINVAL;
    return -2;
  }
  if (cap > HIO_IMM_CAP) cap = HIO_IMM_CAP;
  ssize_t n = recv(fd, drv->imm_buf, (size_t)cap, MSG_DONTWAIT);
  if (n >= 0) return (int32_t)n;
  int e = errno;
  if (e == EAGAIN || e == EWOULDBLOCK || e == EINTR) return -1;
  if (err_out) *err_out = e;
  return -2;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_linux_driver_take_imm_bytes(void *ptr, int32_t n) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || n <= 0 || n > HIO_IMM_CAP) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, drv->imm_buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
int64_t hio_linux_op_recv(void *ptr, int32_t fd, int32_t cap, int32_t *err_out) {
  HioLinuxDriver *drv = (HioLinuxDriver *)ptr;
  if (!drv || drv->closed || fd < 0 || cap <= 0) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }
  int use_pbuf = (drv->backend == HIO_BACKEND_URING && drv->pbuf_ready && cap <= HIO_PBUF_ENTRY_SZ) ? 1 : 0;
  HioLinuxOp *op = op_alloc(drv, use_pbuf ? 0 : cap);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_RECV;
  op->fd = fd;
  op->events = 1;
  op->cap = use_pbuf ? HIO_PBUF_ENTRY_SZ : cap;
  op->use_pbuf = use_pbuf;
  op->in_flight = 1;
  active_list_add(drv, op);
  drv->in_flight_count++;

  if (drv->backend == HIO_BACKEND_URING) {
    struct io_uring_sqe *sqe = uring_get_sqe(drv);
    if (!sqe) {
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = EBUSY;
      return -1;
    }
    sqe->opcode = IORING_OP_RECV;
    sqe_set_fd(drv, sqe, fd);
    if (use_pbuf) {
      sqe->flags |= IOSQE_BUFFER_SELECT;
      sqe->buf_group = HIO_PBUF_BGID;
      sqe->addr = 0;
      sqe->len = (uint32_t)HIO_PBUF_ENTRY_SZ;
    } else {
      sqe->addr = (uint64_t)(uintptr_t)op->buf;
      sqe->len = (uint32_t)cap;
    }
    sqe->user_data = (uint64_t)(uintptr_t)op;
    uring_submit_sqe(drv, sqe);
  } else {
    if (epoll_sync_fd(drv, fd) != 0) {
      int e = errno;
      active_list_remove(drv, op);
      drv->in_flight_count--;
      op_recycle(drv, op);
      if (err_out) *err_out = e;
      return -1;
    }
  }
  return (int64_t)op->op_id;
}

/* ---------- Socket listen/port/close ---------- */

/* ---------- kTLS Probe ---------- */

static atomic_int g_ktls_cached = -1;

MOONBIT_FFI_EXPORT
int32_t hio_linux_ktls_probe(void) {
  int c = atomic_load_explicit(&g_ktls_cached, memory_order_relaxed);
  if (c >= 0) return c;
  int fd = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return 0;
  int rc = setsockopt(fd, SOL_TCP, TCP_ULP, "tls", 4);
  int ok = (rc == 0 || errno == ENOTCONN) ? 1 : 0;
  close(fd);
  atomic_store_explicit(&g_ktls_cached, ok, memory_order_relaxed);
  return ok;
}

#else /* !defined(__linux__) */

static void mb_linux_wake_noop_finalize(void *ptr) {
  (void)ptr;
}

MOONBIT_FFI_EXPORT int32_t hio_linux_is_host(void) { return 0; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_linux_arch_name(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_linux_os_version(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int32_t hio_linux_cpu_count(void) { return 1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_probe_topo_count(void) { return 0; }
MOONBIT_FFI_EXPORT int32_t hio_linux_probe_topo_fill(int32_t *a, int32_t *b, int32_t *c, int32_t *d, int32_t cap) {
  (void)a; (void)b; (void)c; (void)d; (void)cap;
  return 0;
}
MOONBIT_FFI_EXPORT int32_t hio_linux_pin_current(int32_t cpu_id, int32_t numa_id) {
  (void)cpu_id; (void)numa_id;
  return 0;
}
MOONBIT_FFI_EXPORT int32_t hio_linux_pin_verify(int32_t cpu_id) { (void)cpu_id; return 0; }
MOONBIT_FFI_EXPORT void *hio_linux_driver_new(int32_t a, int32_t b, int32_t c, int32_t d,
                                              int32_t e, int32_t f, int32_t g, int32_t h, int32_t *err_out) {
  (void)a; (void)b; (void)c; (void)d; (void)e; (void)f; (void)g; (void)h;
  if (err_out) *err_out = 95; /* ENOTSUP */
  return NULL;
}
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_is_null(void *p) { return p == NULL ? 1 : 0; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_reactor_kind(void *p) { (void)p; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_setup_tier(void *p) { (void)p; return 4; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_sqpoll_active(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_in_flight(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_leaked_slots(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT void *hio_linux_wake_get(void *p) {
  (void)p;
  return moonbit_make_external_object(mb_linux_wake_noop_finalize, sizeof(void *));
}
MOONBIT_FFI_EXPORT void hio_linux_wake_trigger(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_linux_wake_spawn_test_thread(void *p, int32_t d) { (void)p; (void)d; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_caps(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_linux_register_fd(void *p, int32_t f) { (void)p; (void)f; return -1; }
MOONBIT_FFI_EXPORT void hio_linux_unregister_fd(void *p, int32_t f) { (void)p; (void)f; }
MOONBIT_FFI_EXPORT void hio_linux_listener_close(void *p, int32_t f) { (void)p; (void)f; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_flush(void *p, int32_t *e) { (void)p; if (e) *e = 95; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_wait(void *p, int32_t t, int32_t *e) { (void)p; (void)t; if (e) *e = 95; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_driver_reap_batch(void *p, int32_t o, int64_t *id, int32_t *r, int32_t m) {
  (void)p; (void)o; (void)id; (void)r; (void)m; return 0;
}
MOONBIT_FFI_EXPORT void hio_linux_driver_reap_unconsume(void *p, int32_t i) { (void)p; (void)i; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_linux_driver_reap_peer(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_linux_driver_reap_bytes(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT void hio_linux_driver_reap_release(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_linux_driver_reclaim(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_linux_driver_close(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_linux_op_cancel(void *p, int64_t id) { (void)p; (void)id; return 0; }
MOONBIT_FFI_EXPORT int64_t hio_linux_op_poll_fd(void *p, int32_t fd, int32_t ev, int32_t *e) { (void)p; (void)fd; (void)ev; if (e) *e = 95; return -1; }
MOONBIT_FFI_EXPORT int64_t hio_linux_op_accept(void *p, int32_t fd, int32_t *e) { (void)p; (void)fd; if (e) *e = 95; return -1; }
MOONBIT_FFI_EXPORT int64_t hio_linux_op_connect(void *p, const uint8_t *h, int32_t hl, int32_t port, int32_t *f, int32_t *e) {
  (void)p; (void)h; (void)hl; (void)port; (void)f; if (e) *e = 95; return -1;
}
MOONBIT_FFI_EXPORT int32_t hio_linux_try_recv(void *p, int32_t f, int32_t c, int32_t *e) {
  (void)p; (void)f; (void)c; if (e) *e = 95; return -2;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_linux_driver_take_imm_bytes(void *p, int32_t n) { (void)p; (void)n; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int64_t hio_linux_op_recv(void *p, int32_t fd, int32_t cap, int32_t *e) { (void)p; (void)fd; (void)cap; if (e) *e = 95; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_linux_ktls_probe(void) { return 0; }

#endif /* __linux__ */

#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <moonbit.h>

#if defined(__APPLE__)

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/thread_policy.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

MOONBIT_FFI_EXPORT
int32_t hio_mac_is_host(void) {
  return 1;
}

static moonbit_bytes_t make_cstr_bytes(const char *s) {
  if (!s) return moonbit_make_bytes(0, 0);
  int32_t len = (int32_t)strlen(s);
  moonbit_bytes_t b = moonbit_make_bytes(len, 0);
  if (len > 0) memcpy(b, s, (size_t)len);
  return b;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_mac_arch_name(void) {
  struct utsname u;
  if (uname(&u) == 0) return make_cstr_bytes(u.machine);
#if defined(__aarch64__)
  return make_cstr_bytes("arm64");
#else
  return make_cstr_bytes("x86_64");
#endif
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_mac_os_version(void) {
  struct utsname u;
  if (uname(&u) == 0) return make_cstr_bytes(u.release);
  return make_cstr_bytes("macos");
}

/* ---------- Topology & QoS / Affinity Pinning ---------- */

static int sysctl_u32(const char *name, uint32_t *out) {
  uint32_t val = 0;
  size_t len = sizeof(val);
  if (sysctlbyname(name, &val, &len, NULL, 0) != 0 || len != sizeof(val)) {
    return -1;
  }
  *out = val;
  return 0;
}

#define HIO_MAC_MAX_CPUS 512

typedef struct {
  int32_t id;
  int32_t kind; /* 0 = Perf, 1 = Eff */
  int32_t numa;
  int32_t smt_group;
} HioMacCpuEntry;

static int probe_mac_cpus(HioMacCpuEntry *out, int cap) {
  uint32_t nlevels = 0;
  int cnt = 0;
  int base_phys = 0;

  if (sysctl_u32("hw.nperflevels", &nlevels) == 0 && nlevels >= 1) {
    for (uint32_t lv = 0; lv < nlevels; lv++) {
      char key_log[64], key_phys[64];
      snprintf(key_log, sizeof(key_log), "hw.perflevel%u.logicalcpu", lv);
      snprintf(key_phys, sizeof(key_phys), "hw.perflevel%u.physicalcpu", lv);
      uint32_t lcnt = 0, pcnt = 0;
      if (sysctl_u32(key_log, &lcnt) != 0 || lcnt == 0) continue;
      if (sysctl_u32(key_phys, &pcnt) != 0 || pcnt == 0) pcnt = lcnt;
      int32_t kind = (lv == 0) ? 0 : 1;
      uint32_t smt_w = lcnt / pcnt;
      if (smt_w == 0) smt_w = 1;
      for (uint32_t i = 0; i < lcnt; i++) {
        if (cnt < cap) {
          out[cnt].id = (int32_t)cnt;
          out[cnt].kind = kind;
          out[cnt].numa = 0;
          out[cnt].smt_group = (int32_t)(base_phys + (int)(i / smt_w));
        }
        cnt++;
      }
      base_phys += (int)pcnt;
    }
  }

  if (cnt == 0) {
    uint32_t lcnt = 0, pcnt = 0;
    if (sysctl_u32("hw.logicalcpu", &lcnt) != 0 || lcnt == 0) {
      if (sysctl_u32("hw.ncpu", &lcnt) != 0 || lcnt == 0) {
        long n = sysconf(_SC_NPROCESSORS_ONLN);
        lcnt = n > 0 ? (uint32_t)n : 1;
      }
    }
    if (sysctl_u32("hw.physicalcpu", &pcnt) != 0 || pcnt == 0) pcnt = lcnt;
    uint32_t smt_w = lcnt / pcnt;
    if (smt_w == 0) smt_w = 1;
    for (uint32_t i = 0; i < lcnt; i++) {
      if (cnt < cap) {
        out[cnt].id = (int32_t)cnt;
        out[cnt].kind = 0;
        out[cnt].numa = 0;
        out[cnt].smt_group = (int32_t)(i / smt_w);
      }
      cnt++;
    }
  }
  return cnt;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_cpu_count(void) {
  uint32_t n = 0;
  if (sysctl_u32("hw.logicalcpu", &n) == 0 && n > 0) return (int32_t)n;
  long s = sysconf(_SC_NPROCESSORS_ONLN);
  return s > 0 ? (int32_t)s : 1;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_probe_topo_count(void) {
  return (int32_t)probe_mac_cpus(NULL, 0);
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_probe_topo_fill(int32_t *ids, int32_t *kinds, int32_t *numas,
                                int32_t *smts, int32_t cap) {
  if (cap <= 0) return 0;
  HioMacCpuEntry *tmp = (HioMacCpuEntry *)calloc((size_t)cap, sizeof(HioMacCpuEntry));
  if (!tmp) return 0;
  int total = probe_mac_cpus(tmp, (int)cap);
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

static _Thread_local int32_t tls_pinned_cpu = -1;
static _Thread_local qos_class_t tls_pinned_qos = QOS_CLASS_DEFAULT;

MOONBIT_FFI_EXPORT
int32_t hio_mac_pin_current(int32_t cpu_id, int32_t kind) {
  if (cpu_id < 0) return 0;
  qos_class_t qos = (kind == 1) ? QOS_CLASS_UTILITY : QOS_CLASS_USER_INITIATED;
  int ok_qos = (pthread_set_qos_class_self_np(qos, 0) == 0);

  thread_affinity_policy_data_t policy;
  policy.affinity_tag = (integer_t)(cpu_id + 1);
  kern_return_t kr = thread_policy_set(
      pthread_mach_thread_np(pthread_self()),
      THREAD_AFFINITY_POLICY,
      (thread_policy_t)&policy,
      THREAD_AFFINITY_POLICY_COUNT);
  if (ok_qos || kr == KERN_SUCCESS || kr == KERN_NOT_SUPPORTED) {
    tls_pinned_cpu = cpu_id;
    tls_pinned_qos = qos;
    return 1;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_pin_verify(int32_t cpu_id) {
  if (cpu_id < 0) return 0;
  thread_affinity_policy_data_t policy;
  policy.affinity_tag = 0;
  mach_msg_type_number_t cnt = THREAD_AFFINITY_POLICY_COUNT;
  boolean_t get_default = FALSE;
  kern_return_t kr = thread_policy_get(
      pthread_mach_thread_np(pthread_self()),
      THREAD_AFFINITY_POLICY,
      (thread_policy_t)&policy,
      &cnt,
      &get_default);
  if (kr == KERN_SUCCESS && policy.affinity_tag == (integer_t)(cpu_id + 1)) {
    return 1;
  }
  /* Apple Silicon returns KERN_NOT_SUPPORTED for THREAD_AFFINITY_POLICY queries */
  if (tls_pinned_cpu == cpu_id) {
    qos_class_t cur_qos = QOS_CLASS_DEFAULT;
    int rel = 0;
    if (pthread_get_qos_class_np(pthread_self(), &cur_qos, &rel) == 0) {
      return cur_qos == tls_pinned_qos ? 1 : 0;
    }
    return 1;
  }
  return 0;
}

/* ---------- RemoteWake (EVFILT_USER, thread-safe in C) ---------- */

#define HIO_MAC_WAKE_IDENT 1ULL

typedef struct {
  atomic_int refcnt;
  atomic_int closed;
  int kq_fd;
} HioMacWake;

typedef struct {
  HioMacWake *w;
} MbMacWake;

static void wake_release_raw(HioMacWake *w) {
  if (!w) return;
  if (atomic_fetch_sub_explicit(&w->refcnt, 1, memory_order_acq_rel) == 1) {
    free(w);
  }
}

static void mb_mac_wake_finalize(void *ptr) {
  MbMacWake *mw = (MbMacWake *)ptr;
  if (mw && mw->w) {
    wake_release_raw(mw->w);
    mw->w = NULL;
  }
}

static void wake_trigger_raw(HioMacWake *w) {
  if (!w) return;
  if (atomic_load_explicit(&w->closed, memory_order_acquire) != 0) return;
  struct kevent64_s chg;
  memset(&chg, 0, sizeof(chg));
  chg.ident = HIO_MAC_WAKE_IDENT;
  chg.filter = EVFILT_USER;
  chg.fflags = NOTE_TRIGGER;
  struct kevent64_s err_ev;
  memset(&err_ev, 0, sizeof(err_ev));
  int rc;
  do {
    rc = kevent64(w->kq_fd, &chg, 1, &err_ev, 1,
                  KEVENT_FLAG_IMMEDIATE | KEVENT_FLAG_ERROR_EVENTS, NULL);
  } while (rc < 0 && errno == EINTR);
}

/* ---------- Op Slots & kqueue Driver ---------- */

#define HIO_OP_POLL    1
#define HIO_OP_ACCEPT  2
#define HIO_OP_CONNECT 3
#define HIO_OP_RECV    4

#define HIO_WARM_OP_FLOOR 64
#define HIO_IMM_CAP 16384
#define HIO_MAX_CHG 256

typedef struct HioMacOp {
  uint64_t op_id;
  int32_t slot_idx;
  uint32_t gen;
  int32_t kind;
  int32_t fd;
  int32_t events; /* 1=READ, 2=WRITE */
  int32_t res;
  int32_t cap;
  int32_t in_flight;
  int32_t cancelled;
  int32_t close_fd_on_cancel;
  int32_t consumed;
  uint8_t *buf;
  struct sockaddr_storage addr;
  socklen_t addr_len;
  struct HioMacOp *next_free;
  struct HioMacOp *prev_active;
  struct HioMacOp *next_active;
} HioMacOp;

typedef struct {
  int kq_fd;
  HioMacWake *wake;
  int32_t in_flight_count;
  int closed;

  HioMacOp **slots;
  int32_t slots_len;
  int32_t slots_cap;
  int32_t *free_slots;
  int32_t free_slots_len;
  int32_t free_slots_cap;

  HioMacOp *free_head;
  int32_t free_count;
  HioMacOp *active_head;

  struct kevent64_s chg[HIO_MAX_CHG];
  int32_t chg_len;
  uint8_t *fd_armed;
  int32_t fd_armed_cap;

  HioMacOp **reap_items;
  int32_t reap_len;
  int32_t reap_cap;

  uint8_t imm_buf[HIO_IMM_CAP];
} HioMacDriver;

static int set_nonblock_cloexec(int fd) {
  int fl = fcntl(fd, F_GETFL, 0);
  if (fl < 0) return -1;
  if (fcntl(fd, F_SETFL, fl | O_NONBLOCK) < 0) return -1;
  int fd_fl = fcntl(fd, F_GETFD, 0);
  if (fd_fl >= 0) (void)fcntl(fd, F_SETFD, fd_fl | FD_CLOEXEC);
  return 0;
}

static int ensure_fd_armed_cap(HioMacDriver *drv, int fd) {
  if (fd < 0) return -1;
  if (fd < drv->fd_armed_cap) return 0;
  int32_t ncap = drv->fd_armed_cap == 0 ? 128 : drv->fd_armed_cap * 2;
  while (ncap <= fd) ncap *= 2;
  uint8_t *nb = (uint8_t *)realloc(drv->fd_armed, (size_t)ncap);
  if (!nb) return -1;
  memset(nb + drv->fd_armed_cap, 0, (size_t)(ncap - drv->fd_armed_cap));
  drv->fd_armed = nb;
  drv->fd_armed_cap = ncap;
  return 0;
}

static HioMacOp *op_alloc(HioMacDriver *drv, int32_t buf_cap) {
  HioMacOp *op = drv->free_head;
  if (op) {
    drv->free_head = op->next_free;
    op->next_free = NULL;
    if (drv->free_count > 0) drv->free_count--;
  } else {
    op = (HioMacOp *)calloc(1, sizeof(HioMacOp));
    if (!op) return NULL;
    int32_t slot = -1;
    if (drv->free_slots_len > 0) {
      slot = drv->free_slots[--drv->free_slots_len];
    } else {
      if (drv->slots_len >= drv->slots_cap) {
        int32_t ncap = drv->slots_cap == 0 ? 64 : drv->slots_cap * 2;
        HioMacOp **narr = (HioMacOp **)realloc(drv->slots, (size_t)ncap * sizeof(HioMacOp *));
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
  op->addr_len = sizeof(op->addr);
  op->prev_active = NULL;
  op->next_active = NULL;
  return op;
}

static void op_recycle(HioMacDriver *drv, HioMacOp *op) {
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
  op->close_fd_on_cancel = 0;
  op->consumed = 0;
  op->fd = -1;
  op->next_free = drv->free_head;
  drv->free_head = op;
  drv->free_count++;
}

static void active_add(HioMacDriver *drv, HioMacOp *op) {
  op->prev_active = NULL;
  op->next_active = drv->active_head;
  if (drv->active_head) drv->active_head->prev_active = op;
  drv->active_head = op;
}

static void active_remove(HioMacDriver *drv, HioMacOp *target) {
  if (target->prev_active) target->prev_active->next_active = target->next_active;
  else if (drv->active_head == target) drv->active_head = target->next_active;
  if (target->next_active) target->next_active->prev_active = target->prev_active;
  target->prev_active = NULL;
  target->next_active = NULL;
}

static HioMacOp *active_find_by_id(HioMacDriver *drv, uint64_t op_id, int *out_reap) {
  if (op_id == 0) return NULL;
  int32_t slot = (int32_t)(uint32_t)(op_id & 0xFFFFFFFFULL);
  uint32_t gen = (uint32_t)(op_id >> 32);
  if (slot < 0 || slot >= drv->slots_len) return NULL;
  HioMacOp *op = drv->slots[slot];
  if (!op || op->gen != gen || op->op_id != op_id) return NULL;
  if (out_reap) *out_reap = op->in_flight ? 0 : 1;
  return op;
}

static int reap_push(HioMacDriver *drv, HioMacOp *op) {
  if (drv->reap_len >= drv->reap_cap) {
    int32_t ncap = drv->reap_cap == 0 ? 64 : drv->reap_cap * 2;
    HioMacOp **narr = (HioMacOp **)realloc(drv->reap_items, (size_t)ncap * sizeof(HioMacOp *));
    if (!narr) return -1;
    drv->reap_items = narr;
    drv->reap_cap = ncap;
  }
  drv->reap_items[drv->reap_len++] = op;
  return 0;
}

static void kq_flush_changes(HioMacDriver *drv) {
  if (drv->chg_len <= 0) return;
  struct kevent64_s err_evs[HIO_MAX_CHG];
  int rc;
  do {
    rc = kevent64(drv->kq_fd, drv->chg, drv->chg_len, err_evs, HIO_MAX_CHG,
                  KEVENT_FLAG_IMMEDIATE | KEVENT_FLAG_ERROR_EVENTS, NULL);
  } while (rc < 0 && errno == EINTR);
  drv->chg_len = 0;
}

static void kq_queue_change(HioMacDriver *drv, int fd, int16_t filter, uint16_t flags) {
  uint64_t ident = (uint64_t)(uint32_t)fd;
  for (int32_t i = drv->chg_len - 1; i >= 0; i--) {
    if (drv->chg[i].ident == ident && drv->chg[i].filter == filter) {
      drv->chg[i].flags = flags;
      return;
    }
  }
  if (drv->chg_len >= HIO_MAX_CHG) {
    kq_flush_changes(drv);
  }
  struct kevent64_s *c = &drv->chg[drv->chg_len++];
  memset(c, 0, sizeof(*c));
  c->ident = ident;
  c->filter = filter;
  c->flags = flags;
}

static void kq_sync_fd(HioMacDriver *drv, int fd) {
  if (ensure_fd_armed_cap(drv, fd) != 0) return;
  int want_r = 0, want_w = 0;
  for (HioMacOp *p = drv->active_head; p != NULL; p = p->next_active) {
    if (p->fd == fd && !p->cancelled) {
      if (p->events & 1) want_r = 1;
      if (p->events & 2) want_w = 1;
      if (want_r && want_w) break;
    }
  }
  uint8_t armed = drv->fd_armed[fd];
  if (want_r && !(armed & 1)) {
    kq_queue_change(drv, fd, EVFILT_READ, EV_ADD | EV_ONESHOT);
    armed |= 1;
  } else if (!want_r && (armed & 1)) {
    kq_queue_change(drv, fd, EVFILT_READ, EV_DELETE);
    armed &= ~1;
  }
  if (want_w && !(armed & 2)) {
    kq_queue_change(drv, fd, EVFILT_WRITE, EV_ADD | EV_ONESHOT);
    armed |= 2;
  } else if (!want_w && (armed & 2)) {
    kq_queue_change(drv, fd, EVFILT_WRITE, EV_DELETE);
    armed &= ~2;
  }
  drv->fd_armed[fd] = armed;
}

static int mac_try_complete_op(HioMacOp *op, int16_t filter, uint16_t ev_flags) {
  if (op->cancelled) return 1;
  if (op->kind == HIO_OP_POLL) {
    int32_t ready = 0;
    if (filter == EVFILT_READ) ready |= 1;
    if (filter == EVFILT_WRITE) ready |= 2;
    if (ev_flags & EV_EOF) ready |= (op->events & 3);
    op->res = ready;
    return 1;
  }
  if (op->kind == HIO_OP_ACCEPT) {
    op->addr_len = sizeof(op->addr);
    int cfd = accept(op->fd, (struct sockaddr *)&op->addr, &op->addr_len);
    if (cfd < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return 0;
      op->res = -errno;
      return 1;
    }
    if (set_nonblock_cloexec(cfd) != 0) {
      close(cfd);
      op->res = -EIO;
      return 1;
    }
    int one = 1;
    (void)setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    (void)setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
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

MOONBIT_FFI_EXPORT
void *hio_mac_driver_new(int32_t *err_out) {
  int kq = kqueue();
  if (kq < 0) {
    if (err_out) *err_out = errno;
    return NULL;
  }
  int fd_fl = fcntl(kq, F_GETFD, 0);
  if (fd_fl >= 0) (void)fcntl(kq, F_SETFD, fd_fl | FD_CLOEXEC);

  struct kevent64_s reg;
  memset(&reg, 0, sizeof(reg));
  reg.ident = HIO_MAC_WAKE_IDENT;
  reg.filter = EVFILT_USER;
  reg.flags = EV_ADD | EV_CLEAR | EV_RECEIPT;
  struct kevent64_s receipt;
  memset(&receipt, 0, sizeof(receipt));
  int rc = kevent64(kq, &reg, 1, &receipt, 1, KEVENT_FLAG_IMMEDIATE, NULL);
  if (rc != 1 || (receipt.flags & EV_ERROR) == 0 || receipt.data != 0) {
    if (err_out) *err_out = receipt.data ? (int32_t)receipt.data : errno;
    close(kq);
    return NULL;
  }

  HioMacDriver *drv = (HioMacDriver *)calloc(1, sizeof(HioMacDriver));
  HioMacWake *w = (HioMacWake *)calloc(1, sizeof(HioMacWake));
  if (!drv || !w) {
    free(drv);
    free(w);
    close(kq);
    if (err_out) *err_out = ENOMEM;
    return NULL;
  }
  atomic_init(&w->refcnt, 1);
  atomic_init(&w->closed, 0);
  w->kq_fd = kq;
  drv->kq_fd = kq;
  drv->wake = w;
  return drv;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_is_null(void *ptr) {
  return ptr == NULL ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_in_flight(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  return drv ? drv->in_flight_count : 0;
}

MOONBIT_FFI_EXPORT
void *hio_mac_wake_get(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  MbMacWake *mw = (MbMacWake *)moonbit_make_external_object(
      mb_mac_wake_finalize, sizeof(MbMacWake));
  if (drv && drv->wake) {
    atomic_fetch_add_explicit(&drv->wake->refcnt, 1, memory_order_relaxed);
    mw->w = drv->wake;
  } else {
    mw->w = NULL;
  }
  return mw;
}

MOONBIT_FFI_EXPORT
void hio_mac_wake_trigger(void *mb_wake) {
  MbMacWake *mw = (MbMacWake *)mb_wake;
  if (mw && mw->w) wake_trigger_raw(mw->w);
}

typedef struct {
  HioMacWake *w;
  int32_t delay_ms;
} MacWakeThreadArg;

static void *mac_wake_thread_main(void *arg) {
  MacWakeThreadArg *a = (MacWakeThreadArg *)arg;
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
int32_t hio_mac_wake_spawn_test_thread(void *mb_wake, int32_t delay_ms) {
  MbMacWake *mw = (MbMacWake *)mb_wake;
  if (!mw || !mw->w) return -1;
  MacWakeThreadArg *a = (MacWakeThreadArg *)malloc(sizeof(MacWakeThreadArg));
  if (!a) return -1;
  atomic_fetch_add_explicit(&mw->w->refcnt, 1, memory_order_relaxed);
  a->w = mw->w;
  a->delay_ms = delay_ms;
  pthread_t th;
  if (pthread_create(&th, NULL, mac_wake_thread_main, a) != 0) {
    wake_release_raw(a->w);
    free(a);
    return -1;
  }
  pthread_detach(th);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_wait(void *ptr, int32_t timeout_ms, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  if (drv->reap_len > 0) {
    if (drv->chg_len > 0) kq_flush_changes(drv);
    return drv->reap_len;
  }

  struct timespec ts;
  const struct timespec *tsp = NULL;
  if (timeout_ms == 0) {
    ts.tv_sec = 0;
    ts.tv_nsec = 0;
    tsp = &ts;
  } else if (timeout_ms > 0) {
    ts.tv_sec = timeout_ms / 1000;
    ts.tv_nsec = (long)(timeout_ms % 1000) * 1000000L;
    tsp = &ts;
  }

  struct kevent64_s evs[128];
  int n;
  int chg_n = drv->chg_len;
  do {
    n = kevent64(drv->kq_fd, chg_n > 0 ? drv->chg : NULL, chg_n, evs, 128, 0, tsp);
  } while (n < 0 && errno == EINTR);
  drv->chg_len = 0;
  if (n < 0) {
    if (err_out) *err_out = errno;
    return -1;
  }

  for (int i = 0; i < n; i++) {
    if (evs[i].filter == EVFILT_USER && evs[i].ident == HIO_MAC_WAKE_IDENT) {
      continue;
    }
    if ((evs[i].flags & EV_ERROR) != 0 && (evs[i].data == 0 || evs[i].data == ENOENT)) {
      continue;
    }
    int fd = (int)evs[i].ident;
    int16_t filter = evs[i].filter;
    uint16_t flags = evs[i].flags;
    if (fd >= 0 && fd < drv->fd_armed_cap) {
      if (filter == EVFILT_READ) drv->fd_armed[fd] &= ~1;
      else if (filter == EVFILT_WRITE) drv->fd_armed[fd] &= ~2;
    }

    HioMacOp *cur = drv->active_head;
    while (cur != NULL) {
      HioMacOp *next = cur->next_active;
      if (cur->fd == fd) {
        int match = (filter == EVFILT_READ && (cur->events & 1)) ||
                    (filter == EVFILT_WRITE && (cur->events & 2));
        if (cur->cancelled || (match && mac_try_complete_op(cur, filter, flags))) {
          active_remove(drv, cur);
          cur->in_flight = 0;
          if (drv->in_flight_count > 0) drv->in_flight_count--;
          if (cur->cancelled) {
            op_recycle(drv, cur);
          } else {
            reap_push(drv, cur);
          }
        }
      }
      cur = next;
    }
    kq_sync_fd(drv, fd);
  }
  return drv->reap_len;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_reap_batch(void *ptr, int32_t offset, int64_t *ids_out,
                                  int32_t *res_out, int32_t max_n) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || offset < 0 || offset >= drv->reap_len || max_n <= 0) return 0;
  int32_t avail = drv->reap_len - offset;
  int32_t n = avail < max_n ? avail : max_n;
  for (int32_t i = 0; i < n; i++) {
    HioMacOp *op = drv->reap_items[offset + i];
    ids_out[i] = (int64_t)op->op_id;
    res_out[i] = op->res;
    op->consumed = 1;
  }
  return n;
}

MOONBIT_FFI_EXPORT
void hio_mac_driver_reap_unconsume(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return;
  drv->reap_items[idx]->consumed = 0;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_reap_count(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  return drv ? drv->reap_len : 0;
}

MOONBIT_FFI_EXPORT
int64_t hio_mac_driver_reap_op_id(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return 0;
  return (int64_t)drv->reap_items[idx]->op_id;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_driver_reap_res(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return -EINVAL;
  return drv->reap_items[idx]->res;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t hio_mac_driver_reap_peer(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  HioMacOp *op = drv->reap_items[idx];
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
moonbit_bytes_t hio_mac_driver_reap_bytes(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return moonbit_make_bytes(0, 0);
  HioMacOp *op = drv->reap_items[idx];
  if (op->res <= 0 || !op->buf) return moonbit_make_bytes(0, 0);
  int32_t n = op->res;
  if (n > op->cap) n = op->cap;
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, op->buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
void hio_mac_driver_reap_consumed(void *ptr, int32_t idx) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || idx < 0 || idx >= drv->reap_len) return;
  drv->reap_items[idx]->consumed = 1;
}

MOONBIT_FFI_EXPORT
void hio_mac_driver_reap_release(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv) return;
  for (int32_t i = 0; i < drv->reap_len; i++) {
    HioMacOp *op = drv->reap_items[i];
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
void hio_mac_driver_reclaim(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv) return;
  HioMacOp *kept_head = NULL;
  int32_t kept = 0;
  HioMacOp *p = drv->free_head;
  while (p) {
    HioMacOp *next = p->next_free;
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
void hio_mac_driver_close(void *ptr) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed) return;
  drv->closed = 1;
  if (drv->wake) {
    atomic_store_explicit(&drv->wake->closed, 1, memory_order_release);
  }
  hio_mac_driver_reap_release(drv);
  if (drv->kq_fd >= 0) {
    close(drv->kq_fd);
    drv->kq_fd = -1;
  }
  HioMacOp *p = drv->active_head;
  while (p) {
    HioMacOp *next = p->next_active;
    if (p->kind == HIO_OP_CONNECT) p->close_fd_on_cancel = 1;
    if (p->close_fd_on_cancel && p->fd >= 0) close(p->fd);
    free(p->buf);
    free(p);
    p = next;
  }
  drv->active_head = NULL;
  HioMacOp *fp = drv->free_head;
  while (fp) {
    HioMacOp *next = fp->next_free;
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
  free(drv->fd_armed);
  drv->fd_armed = NULL;
  free(drv->reap_items);
  drv->reap_items = NULL;
  if (drv->wake) {
    wake_release_raw(drv->wake);
    drv->wake = NULL;
  }
  free(drv);
}

/* ---------- Async Ops ---------- */

MOONBIT_FFI_EXPORT
int32_t hio_mac_op_cancel(void *ptr, int64_t op_id) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed || op_id <= 0) return 0;
  int in_reap = 0;
  HioMacOp *op = active_find_by_id(drv, (uint64_t)op_id, &in_reap);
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
  int fd = op->fd;
  if (op->kind == HIO_OP_CONNECT) op->close_fd_on_cancel = 1;
  active_remove(drv, op);
  if (drv->in_flight_count > 0) drv->in_flight_count--;
  kq_sync_fd(drv, fd);
  if (op->close_fd_on_cancel && op->fd >= 0) close(op->fd);
  op_recycle(drv, op);
  return 1;
}

MOONBIT_FFI_EXPORT
int64_t hio_mac_op_poll_fd(void *ptr, int32_t fd, int32_t events, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed || fd < 0) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  HioMacOp *op = op_alloc(drv, 0);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_POLL;
  op->fd = fd;
  op->events = events;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;
  kq_sync_fd(drv, fd);
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_mac_op_accept(void *ptr, int32_t listen_fd, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed || listen_fd < 0) {
    if (err_out) *err_out = EBADF;
    return -1;
  }
  HioMacOp *op = op_alloc(drv, 0);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_ACCEPT;
  op->fd = listen_fd;
  op->events = 1;
  op->addr_len = sizeof(op->addr);

  /* Try immediate non-blocking accept first */
  int cfd = accept(listen_fd, (struct sockaddr *)&op->addr, &op->addr_len);
  if (cfd >= 0) {
    if (set_nonblock_cloexec(cfd) != 0) {
      close(cfd);
      op->res = -EIO;
    } else {
      int one = 1;
      (void)setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
      (void)setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
      op->res = cfd;
    }
    reap_push(drv, op);
    return (int64_t)op->op_id;
  }
  if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
    op->res = -errno;
    reap_push(drv, op);
    return (int64_t)op->op_id;
  }

  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;
  kq_sync_fd(drv, listen_fd);
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int64_t hio_mac_op_connect(void *ptr, const uint8_t *host, int32_t host_len,
                           int32_t port, int32_t *fd_out, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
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
  if (getaddrinfo(host_buf, port_buf, &hints, &res) != 0 || !res) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }

  int sfd = -1;
  struct sockaddr_storage ss;
  socklen_t slen = 0;
  for (struct addrinfo *p = res; p != NULL; p = p->ai_next) {
    sfd = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
    if (sfd >= 0) {
      if (set_nonblock_cloexec(sfd) != 0) {
        close(sfd);
        sfd = -1;
        continue;
      }
      int one = 1;
      (void)setsockopt(sfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
      (void)setsockopt(sfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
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

  HioMacOp *op = op_alloc(drv, 0);
  if (!op) {
    close(sfd);
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_CONNECT;
  op->fd = sfd;
  op->events = 2;
  if (fd_out) *fd_out = sfd;

  int rc = connect(sfd, (struct sockaddr *)&ss, slen);
  if (rc == 0) {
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

  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;
  kq_sync_fd(drv, sfd);
  return (int64_t)op->op_id;
}

MOONBIT_FFI_EXPORT
int32_t hio_mac_try_recv(void *ptr, int32_t fd, int32_t cap, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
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
moonbit_bytes_t hio_mac_driver_take_imm_bytes(void *ptr, int32_t n) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || n <= 0 || n > HIO_IMM_CAP) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t b = moonbit_make_bytes(n, 0);
  memcpy(b, drv->imm_buf, (size_t)n);
  return b;
}

MOONBIT_FFI_EXPORT
int64_t hio_mac_op_recv(void *ptr, int32_t fd, int32_t cap, int32_t *err_out) {
  HioMacDriver *drv = (HioMacDriver *)ptr;
  if (!drv || drv->closed || fd < 0 || cap <= 0) {
    if (err_out) *err_out = EINVAL;
    return -1;
  }
  HioMacOp *op = op_alloc(drv, cap);
  if (!op) {
    if (err_out) *err_out = ENOMEM;
    return -1;
  }
  op->kind = HIO_OP_RECV;
  op->fd = fd;
  op->events = 1;
  op->in_flight = 1;
  active_add(drv, op);
  drv->in_flight_count++;
  kq_sync_fd(drv, fd);
  return (int64_t)op->op_id;
}

#else /* !defined(__APPLE__) */

static void mb_mac_wake_noop_finalize(void *ptr) { (void)ptr; }

MOONBIT_FFI_EXPORT int32_t hio_mac_is_host(void) { return 0; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_mac_arch_name(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_mac_os_version(void) { return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int32_t hio_mac_cpu_count(void) { return 1; }
MOONBIT_FFI_EXPORT int32_t hio_mac_probe_topo_count(void) { return 0; }
MOONBIT_FFI_EXPORT int32_t hio_mac_probe_topo_fill(int32_t *a, int32_t *b, int32_t *c, int32_t *d, int32_t cap) {
  (void)a; (void)b; (void)c; (void)d; (void)cap;
  return 0;
}
MOONBIT_FFI_EXPORT int32_t hio_mac_pin_current(int32_t c, int32_t k) { (void)c; (void)k; return 0; }
MOONBIT_FFI_EXPORT int32_t hio_mac_pin_verify(int32_t c) { (void)c; return 0; }
MOONBIT_FFI_EXPORT void *hio_mac_driver_new(int32_t *e) { if (e) *e = 45; return NULL; }
MOONBIT_FFI_EXPORT int32_t hio_mac_driver_is_null(void *p) { return p == NULL ? 1 : 0; }
MOONBIT_FFI_EXPORT int32_t hio_mac_driver_in_flight(void *p) { (void)p; return 0; }
MOONBIT_FFI_EXPORT void *hio_mac_wake_get(void *p) {
  (void)p;
  return moonbit_make_external_object(mb_mac_wake_noop_finalize, sizeof(void *));
}
MOONBIT_FFI_EXPORT void hio_mac_wake_trigger(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_mac_wake_spawn_test_thread(void *p, int32_t d) { (void)p; (void)d; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_mac_driver_wait(void *p, int32_t t, int32_t *e) { (void)p; (void)t; if (e) *e = 45; return -1; }
MOONBIT_FFI_EXPORT int32_t hio_mac_driver_reap_batch(void *p, int32_t o, int64_t *id, int32_t *r, int32_t m) {
  (void)p; (void)o; (void)id; (void)r; (void)m; return 0;
}
MOONBIT_FFI_EXPORT void hio_mac_driver_reap_unconsume(void *p, int32_t i) { (void)p; (void)i; }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_mac_driver_reap_peer(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_mac_driver_reap_bytes(void *p, int32_t i) { (void)p; (void)i; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT void hio_mac_driver_reap_release(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_mac_driver_reclaim(void *p) { (void)p; }
MOONBIT_FFI_EXPORT void hio_mac_driver_close(void *p) { (void)p; }
MOONBIT_FFI_EXPORT int32_t hio_mac_op_cancel(void *p, int64_t id) { (void)p; (void)id; return 0; }
MOONBIT_FFI_EXPORT int64_t hio_mac_op_poll_fd(void *p, int32_t f, int32_t ev, int32_t *e) { (void)p; (void)f; (void)ev; if (e) *e = 45; return -1; }
MOONBIT_FFI_EXPORT int64_t hio_mac_op_accept(void *p, int32_t f, int32_t *e) { (void)p; (void)f; if (e) *e = 45; return -1; }
MOONBIT_FFI_EXPORT int64_t hio_mac_op_connect(void *p, const uint8_t *h, int32_t hl, int32_t pt, int32_t *f, int32_t *e) {
  (void)p; (void)h; (void)hl; (void)pt; (void)f; if (e) *e = 45; return -1;
}
MOONBIT_FFI_EXPORT int32_t hio_mac_try_recv(void *p, int32_t f, int32_t c, int32_t *e) {
  (void)p; (void)f; (void)c; if (e) *e = 45; return -2;
}
MOONBIT_FFI_EXPORT moonbit_bytes_t hio_mac_driver_take_imm_bytes(void *p, int32_t n) { (void)p; (void)n; return moonbit_make_bytes(0, 0); }
MOONBIT_FFI_EXPORT int64_t hio_mac_op_recv(void *p, int32_t f, int32_t c, int32_t *e) { (void)p; (void)f; (void)c; if (e) *e = 45; return -1; }
#endif /* __APPLE__ */

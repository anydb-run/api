#ifndef ANYDB_QUIC_TRANSPORT_H
#define ANYDB_QUIC_TRANSPORT_H
#include "udp.h"
#include "pmtu.h"
enum { INITIAL, HANDSHAKE, APPLICATION };
enum {
  BIDI_COUNT = 64,
  STREAM_HEADER = 19,
  CRYPTO_CHUNK = 1060,
  INITIAL_DATA = 1 << 20,
  INITIAL_STREAM_DATA = 256 << 10,
  INITIAL_UNI_DATA = 64 << 10,
  MAX_DATA = 16 << 20,
  HANDSHAKE_TIMEOUT_MS = 10000,
  MAX_QUEUE = 512,
  ACK_BITS = MAX_QUEUE,
  MAX_CONNECTIONS = 1024
};
typedef struct {
  u8 b[20];
  unsigned n;
} Cid;
typedef struct {
  Traffic tx, rx;
  HioAes protect, remove;
  u64 next, largest, history[ACK_BITS / 64], acked_plus_one;
  u64 last_sent;
  unsigned flight;
  int ack, enabled;
} Space;
typedef struct Block {
  struct Block *next;
  u64 start;
  uint16_t ready, high;
  u8 data[4096], seen[512];
} Block;
// Shared by STREAM and CRYPTO reassembly on one worker. Charge the
// allocation, including the bitmap, even for a single out-of-order byte.
enum { MAX_RX_BLOCKS = (64u << 20) / sizeof(Block) };
typedef struct {
  Block *head, *tail;
  struct Listener *owner;
  u64 consumed, high;
  int fin;
} Input;
typedef struct {
  u64 since;
  unsigned size, delivered;
} RxWindow;
typedef struct Stream {
  struct Stream *next;
  Input in;
  u64 id, credit, sent;
  u64 rx_limit;
  RxWindow rx;
  int slot, taken, reset, fin, detached, readable;
} Stream;
typedef struct Packet {
  struct Packet *next;
  struct Packet *copy; // circular list only while probes share this payload
  u64 pn, at;
  unsigned level, tries, n, wire;
  u8 data[MAX_UDP];
} Packet;
// Include free-list allocations and leave space for probes and MTU splitting.
enum { MAX_TX_PACKETS = (64u << 20) / sizeof(Packet), TX_PRESSURE = MAX_TX_PACKETS * 3 / 4 };
enum { ROUTES = 2048, PEER_IDS = 4 };
typedef struct Route {
  struct Conn *conn;
  struct Route *next;
  Cid id;
  u64 seq;
} Route;
typedef struct {
  Cid id;
  u64 seq;
  u8 reset[16];
} Remote;
typedef struct {
  Address addr;
  u64 budget, next, expires;
  u8 challenge[8], reply[8];
  unsigned tries;
  int validated, respond, nonprobing;
} Candidate;
typedef struct {
  Route *route;
  Candidate *candidate;
  u64 pn;
  int nonprobing;
} Arrival;
typedef struct {
  struct Conn *head, *tail;
} ConnQueue;
typedef struct {
  u64 last_ack, estimate;
  unsigned peak, prior, mtu, k_ms, elapsed, fraction;
} Cubic;
typedef struct Conn {
  struct Conn *next, *prev, *work_next;
  struct Conn *event_next, *event_prev;
  u64 local_id, deadline;
  unsigned timer_slot, opening;
  struct Listener *owner;
  Address addr;
  Cid local, peer, original;
  Route routes[2];
  Remote remotes[PEER_IDS];
  Candidate candidate;
  u64 issued, retire_before, peer_seq, last_nonprobing;
  union {
    // Initial only. The name and claim are consumed before TLS initializes hs.
    struct {
      char name[254];
      int claimed;
    } sni;
    Handshake hs;
    struct {
      Traffic next, previous;
      u64 expires, tx_first, rx_first, tx_epoch, rx_epoch;
      int rx_wait_ack;
    } keys;
  };
  PathMtu path;
  Space space[3];
  Input crypto[2];
  Buf message[2];
  Stream *streams;
  Packet *first, *last, *sent_head;
  u64 latest, min_rtt, recovery_start, loss_due;
  u64 sample_start, smoothed_x8, variation_x4, pace_at;
  unsigned pace_credit;
  unsigned peer_delay, delay_shift, timeouts, in_flight;
  u64 started, active, credit, sent, uni, bidi, max_uni, srtt;
  unsigned queued, flight, window, threshold, refs, pending;
  Cubic cubic;
  u64 received, consumed, rx_limit, max_bidi, next_bidi, slots[BIDI_COUNT];
  RxWindow rx;
  int phase, taken, closed;
} Conn;
typedef struct Listener {
  Udp udp;
  void *context; // retained worker-local tls13.ServerContext
  Conn *head;
  ConnQueue work, accept, events;
  Conn *timers[MAX_CONNECTIONS + 1];
  unsigned timer_count;
  u64 next_id;
  Route *routes[ROUTES];
  // Per event loop, not per connection. A returned buffer has already
  // been wiped. Always pop cached objects before allocating new ones.
  Block *rx_free[64];
  Packet *tx_free[128];
  unsigned rx_cached, tx_cached;
  unsigned rx_blocks, tx_packets;
  unsigned refs, count, limit, pending, opening;
  int closed;
  u8 secret[32];
  char alpn[256];
} Listener;

static inline void quic_pool_clear(Listener *l) {
  while (l->rx_cached)
    free(l->rx_free[--l->rx_cached]);
  while (l->tx_cached)
    free(l->tx_free[--l->tx_cached]);
}

static inline u64 integer(View *v) {
  unsigned x = num(v, 1), n = 1u << (x >> 6);
  u64 r = x & 63;
  for (unsigned i = 1; i < n; i++)
    r = r * 256 + num(v, 1);
  return r;
}
static inline View blob(View *v) {
  u64 n = integer(v);
  if (n > v->n)
    v->bad = 1;
  return take(v, (size_t)n);
}
static inline void var(Buf *b, u64 x) {
  if (x < 64)
    put(b, x, 1);
  else if (x < 16384)
    put(b, x | 16384, 2);
  else if (x < 0x40000000)
    put(b, x | 0x80000000, 4);
  else {
    put(b, (x >> 32) | 0xc0000000, 4);
    put(b, x, 4);
  }
}
static inline void cid(Buf *b, Cid id) {
  if (id.n > 20) {
    b->bad = 1;
    return;
  }
  put(b, id.n, 1);
  append(b, id.b, id.n);
}
static inline Cid copy_id(View v) {
  Cid r = {{0}, 0};
  if (v.n <= 20) {
    r.n = v.n;
    if (v.n)
      memcpy(r.b, v.p, v.n);
  }
  return r;
}
void quic_receive(Listener *, Address *, u8 *, size_t, u64);
void quic_space(Space *, const Traffic *, const Traffic *);
int quic_send(Conn *, unsigned, Packet *, unsigned probe);
#if UDP_BATCH > 1
int quic_send_batch(Conn *,Packet *first,unsigned count);
#endif
static inline unsigned stream_room(const Conn *c) {
  // 1 flag, DCID, 4 PN, 16 tag and up to 19 bytes for the STREAM header.
  return c->path.confirmed - 21 - STREAM_HEADER - c->peer.n;
}
int quic_data(Conn *, u64 id, u64 offset, View data, int fin);
int quic_frames(Conn *, unsigned, View, u64, Arrival *);
const char *quic_take_sni(Conn *);
int quic_resume_sni(Conn *, void *context, u64 now);
Route *quic_lookup(Listener *, View);
int quic_new_id(Listener *, Cid *);
void quic_route(Conn *, Route *, Cid);
void quic_unroute(Route *);
int quic_issue(Conn *, Route *);
int quic_remote(Conn *, View *);
int quic_retire(Conn *, const Route *, u64);
Candidate *quic_candidate(Conn *, const Address *, size_t, u64);
void quic_after_packet(Conn *, Arrival *, u64);
void quic_validate(Conn *, u64);
int quic_path_send(Conn *, const Address *, Cid, u8 type, const u8 token[8], unsigned size);
void quic_reset_path(Conn *, u64);
void quic_discard_initial(Conn *, u64);
int quic_enqueue(Conn *, unsigned, View);
int quic_flush(Conn *, u64);
u64 quic_pto(const Conn *);
int quic_ack(Conn *, unsigned, View *, u64);
void quic_drop_queues(Conn *);
void quic_recovery_init(Conn *);
void quic_init_streams(Conn *);
int quic_insert(Input *, u64, View, int, u64);
void quic_drop_input(Input *);
void quic_release_stream(Conn *, Stream *);
int quic_read_stream(Conn *, Stream *, u8 *, int);
int quic_stream_frame(Conn *, u64, View *);
Stream *quic_stream(Conn *, u64);
int quic_input_read(Input *, u8 *, int);
void quic_dispose(Conn *);
#endif

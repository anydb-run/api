#include "../key_phase.h"
#include "../datagram.h"
#include "../ack.h"
#include <assert.h>

static void test_epochs(void) {
  Conn c = {.phase = 2};
  Space *s = &c.space[APPLICATION];
  u8 secret[32] = {1};
  hio_keys(&s->rx, secret, 1);
  secret[0]++;
  hio_keys(&s->tx, secret, 1);
  phase_start(&c);
  Traffic old = s->rx;
  assert(!phase_request(&c));
  s->next = 8;
  s->acked_plus_one = 4;
  assert(phase_request(&c) && !phase_request(&c));
  assert(s->next == 8 && c.keys.tx_first == 8);
  s->history[0] = 1;
  s->largest = 7;
  assert(!phase_read(&c, 1, 6, 10));
  assert(phase_read(&c, 1, 10, 10) == &c.keys.next);
  assert(phase_received(&c, &c.keys.next, 10, 10));
  assert(c.keys.rx_epoch == 1 && c.keys.tx_epoch == 1 && s->ack);
  assert(!memcmp(phase_read(&c, 0, 8, 11), &old, sizeof old));
  assert(phase_received(&c, &s->rx, 9, 11) && c.keys.rx_first == 9);
  assert(!phase_request(&c));
  phase_expire(&c, 3010);
  assert(!phase_read(&c, 0, 8, 3010));
  assert(!memcmp(&c.keys.previous, &(Traffic){0}, sizeof old));
  s->next = 12;
  assert(!phase_received(&c, &c.keys.next, 13, 3011));
  c.keys.rx_wait_ack = 0;
  assert(phase_received(&c, &c.keys.next, 13, 3011));
  assert(c.keys.tx_epoch == 2 && c.keys.tx_first == 12);
}
static void test_reassembly(void) {
  Input in = {0};
  u8 src[5100], out[5100];
  for (unsigned i = 0; i < sizeof src; i++)
    src[i] = (u8)i;
  assert(quic_insert(&in, 4039, view(src + 4039, 1061), 1, sizeof src));
  assert(quic_insert(&in, 9, view(src + 9, 1200), 0, sizeof src));
  assert(quic_input_read(&in, out, sizeof out) == 0);
  assert(quic_insert(&in, 0, view(src, 4039), 0, sizeof src));
  assert(quic_input_read(&in, out, 17) == 17);
  assert(quic_insert(&in, 3, view(src, 4500), 0, sizeof src));
  assert(quic_input_read(&in, out + 17, sizeof out - 17) == sizeof out - 17);
  assert(!memcmp(src, out, sizeof src));
  assert(quic_input_read(&in, out, 1) == -2 && !in.head);
}
static void test_streams(void) {
  Conn c = {0};
  quic_init_streams(&c);
  Stream *first = quic_stream(&c, 0);
  assert(first && !quic_stream(&c, 4 * BIDI_COUNT));
  for (unsigned i = 1; i <= 512; i++) {
    u8 frame[16];
    Buf b = {frame, 0, sizeof frame, 0, 1};
    var(&b, 4 * i);
    var(&b, 65536);
    View v = view(frame, b.n);
    assert(quic_stream_frame(&c, 13, &v) && done(v));
    Stream *s = quic_stream(&c, 4 * i);
    assert(s && s->in.fin);
    assert(c.pending == 1);
    s->taken = 1;
    c.pending--;
    s->fin = 1;
    quic_release_stream(&c, s);
    v = view(frame, b.n);
    assert(quic_stream_frame(&c, 13, &v) && !quic_stream(&c, 4 * i));
    assert(c.streams == first);
  }
  assert(c.received == 2 * MAX_DATA && c.consumed == c.received);
  assert(c.rx_limit == c.consumed + INITIAL_DATA);
  assert(c.max_bidi == BIDI_COUNT + 512 && !c.closed);
  first->fin = first->in.fin = 1;
  quic_release_stream(&c, first);
  quic_drop_queues(&c);
}
// Two consecutive PTOs can select different original packets. The second
// must already use the base size and preserve contiguous STREAM offsets.
static unsigned wire_count;
static int blocked;
int quic_send(Conn *c, unsigned level, Packet *p, unsigned probe) {
  if (!p) {
    assert(c->space[level].ack && !probe);
    if (blocked)
      return 0;
    c->space[level].ack = 0;
    return 1;
  }
  assert(p && p->level == level && !probe);
  p->pn = c->space[level].next++;
  if (blocked)
    return 0;
  p->wire = p->n + 21 + c->peer.n;
  wire_count++;
  return 1;
}
#if UDP_BATCH > 1
static unsigned short_batch;
int quic_send_batch(Conn *c, Packet *first, unsigned count) {
  assert(count > 1 && count <= UDP_BATCH);
  for (unsigned i = 0; i < count; i++) {
    if (!quic_send(c, APPLICATION, first, 0))
      return (int)i;
    first = first->next;
    if (short_batch && !--short_batch) {
      blocked = 1;
      return (int)i + 1;
    }
  }
  return (int)count;
}
#endif
static void test_black_hole(void) {
  Conn c = {.phase = 2, .active = 1, .sent = 4200};
  quic_recovery_init(&c);
  path_init(&c.path, 1472);
  c.path.confirmed = 1472;
  u8 data[1400] = {1};
  for (unsigned i = 0; i < 3; i++)
    assert(quic_data(&c, 0, i * 1400, view(data, sizeof data), 1));
  quic_flush(&c, 1);
  assert(wire_count == 3 && c.flight == 3);
  quic_flush(&c, 1001);
  assert(c.timeouts == 1 && c.path.confirmed == 1472);
  quic_flush(&c, 3001);
  assert(c.timeouts == 2 && c.path.confirmed == 1200);
  Packet *tail = c.sent_head, *head = tail->next;
  assert(head->wire <= 1200 && tail->wire <= 1200);
  View a = view(head->data, head->n), b = view(tail->data, tail->n);
  assert(integer(&a) == 14 && integer(&a) == 0 && integer(&a) == 1400);
  assert(integer(&b) == 15 && integer(&b) == 0 && integer(&b) == 1400 + stream_room(&c));
  assert(blob(&a).n == stream_room(&c) && blob(&b).n == 1400 - stream_room(&c));
  assert(done(a) && done(b));
  quic_drop_queues(&c);
}
static void test_recovery(void) {
  Conn c = {.phase = 2};
  quic_recovery_init(&c);
  path_init(&c.path, 1472);
  c.path.confirmed = 1472;
  c.space[APPLICATION].next = 6;
  for (int i = 0; i < 6; i++) {
    Packet *p = calloc(1, sizeof *p);
    p->pn = i;
    p->n = 1;
    p->data[0] = 30;
    p->wire = 1200;
    p->level = APPLICATION;
    p->at = 1;
    p->next = c.sent_head;
    c.sent_head = p;
    c.flight++;
    c.space[APPLICATION].flight++;
    c.queued++;
    c.in_flight += p->wire;
  }
  u8 ack[] = {5, 0, 1, 1, 0, 1}; // [4,5] and [1,2]
  View v = view(ack, sizeof ack);
  assert(quic_ack(&c, APPLICATION, &v, 10) && done(v));
  assert(c.flight == 2 && c.in_flight == 2400 && c.srtt == 9);
  assert(c.sent_head->pn == 3 && c.sent_head->next->pn == 0);
  quic_reset_path(&c, 11);
  assert(!c.flight && !c.in_flight && !c.srtt && c.window == 12000);
  assert(c.first->pn == 0 && c.last->pn == 3 && c.path.confirmed == 1200);
  assert(c.space[APPLICATION].next == 6);
  quic_drop_queues(&c);
}
// Capture the control datagram without creating a platform socket.
static unsigned sent;
int quic_path_send(Conn *c, const Address *a, Cid dst, u8 type, const u8 token[8], unsigned size) {
  assert(a == &c->candidate.addr && dst.n == 8 && type == 26);
  assert(hio_equal(c->candidate.challenge, token, 8));
  sent += size;
  return 1;
}
static void test_paths(void) {
  Listener l = {0};
  Conn c = {.owner = &l, .phase = 2};
  Cid a = {.b = {1}, .n = 8}, b = {.b = {2}, .n = 8};
  quic_route(&c, c.routes, a);
  quic_route(&c, c.routes + 1, b);
  assert(quic_lookup(&l, view(a.b, 8)) == c.routes);
  quic_unroute(c.routes);
  assert(!quic_lookup(&l, view(a.b, 8)) && quic_lookup(&l, view(b.b, 8)) == c.routes + 1);
  quic_unroute(c.routes + 1);
  c.peer = a;
  c.remotes[0].id = a;
  c.remotes[1] = (Remote){.id = b, .seq = 1};
  Address addr = {.len = sizeof(struct sockaddr_in)};
  addr.addr.ss_family = AF_INET;
  Candidate *path = quic_candidate(&c, &addr, 41, 100);
  assert(path && path->budget == 123);
  Arrival arrival = {.candidate = path, .pn = 7, .nonprobing = 1};
  quic_after_packet(&c, &arrival, 100);
  assert(sent == 38 && path->budget == 85 && !c.addr.len);
  path->validated = 1;
  quic_after_packet(&c, &(Arrival){.pn = 8, .nonprobing = 1}, 101);
  quic_validate(&c, 101);
  assert(!c.addr.len);
  arrival.pn = 9;
  quic_after_packet(&c, &arrival, 102);
  assert(c.addr.len == addr.len && c.peer_seq == 1 && !path->expires);
  assert(c.path.confirmed == 1200 && c.window == 12000);
  quic_drop_queues(&c);
  quic_pool_clear(&l);
}
static void test_reject_early(void) {
  // Synthetic envelopes only. The contents of the early packet are opaque.
  u8 buf[96] = {0};
  Buf b = {buf, 0, sizeof buf, 0, 1};
  for (unsigned i = 0; i < 2; i++) {
    put(&b, i ? 0xe0 : 0xd0, 1);
    put(&b, 1, 4);
    put(&b, 0, 2);
    var(&b, 20);
    append(&b, (u8[20]){0}, 20);
  }
  assert(!b.bad);
  Envelope p;
  View early = view(buf, b.n / 2);
  assert(!quic_next_packet(&early, b.n / 2, 8, &p) && done(early));
  View coalesced = view(buf, b.n);
  assert(quic_next_packet(&coalesced, b.n, 8, &p));
  assert(p.level == HANDSHAKE && p.offset == 8 && p.size == 28 && done(coalesced));
  View truncated = view(buf, b.n / 2 - 1);
  assert(!quic_next_packet(&truncated, b.n / 2 - 1, 8, &p));
}
static void prepare_flight(Conn *c, unsigned count) {
  c->active = 1;
  c->phase = 2;
  quic_recovery_init(c);
  path_init(&c->path, BASE_UDP);
  u8 bytes[BASE_UDP - 21] = {1};
  for (unsigned i = 0; i < count; i++)
    assert(quic_enqueue(c, APPLICATION, view(bytes, sizeof bytes)));
}
static void check_frame(View *v, u64 id, u64 offset, View data, int fin) {
  assert(integer(v) == (fin ? 15 : 14));
  assert(integer(v) == id && integer(v) == offset);
  View received = blob(v);
  assert(!v->bad && received.n == data.n && !memcmp(received.p, data.p, data.n));
}
static void test_stream_writes(void) {
  Conn c = {0};
  prepare_flight(&c, 0);
  c.path.confirmed = MAX_UDP;
  u8 data[1360];
  for (unsigned i = 0; i < sizeof data; i++)
    data[i] = (u8)i;
  u64 start = UINT64_C(1) << 32;
  for (unsigned i = 0; i < sizeof data; i += 17)
    assert(quic_data(&c, 64, start + i, view(data + i, 17), 0));
  assert(quic_data(&c, 64, start + sizeof data, view(NULL, 0), 1));
  assert(c.queued == 1 && c.first->n > BASE_UDP);
  View v = view(c.first->data, c.first->n);
  check_frame(&v, 64, start, view(data, sizeof data), 1);
  assert(done(v));
  path_fallback(&c.path, 1);
  quic_flush(&c, 1);
  assert(c.flight == 2 && !c.first);
  Packet *tail = c.sent_head, *head = tail->next;
  unsigned split = stream_room(&c);
  v = view(head->data, head->n);
  check_frame(&v, 64, start, view(data, split), 0);
  assert(done(v));
  v = view(tail->data, tail->n);
  check_frame(&v, 64, start + split, view(data + split, sizeof data - split), 1);
  assert(done(v));
  // Interleaved streams share one datagram but retain distinct offsets.
  View chunk = view(data, 128);
  assert(quic_data(&c, 0, 0, chunk, 0));
  assert(quic_data(&c, 4, 128, chunk, 0));
  assert(quic_data(&c, 0, 128, chunk, 1));
  assert(c.first == c.last);
  v = view(c.first->data, c.first->n);
  check_frame(&v, 0, 0, chunk, 0);
  check_frame(&v, 4, 128, chunk, 0);
  check_frame(&v, 0, 128, chunk, 1);
  assert(done(v));
  quic_drop_queues(&c);
}
static void test_large_window(void) {
  Conn c = {0};
  prepare_flight(&c, 194);
  c.window = 193 * BASE_UDP;
  for (unsigned i = 0; i < 7; i++)
    quic_flush(&c, 1);
  assert(c.flight == 193 && c.in_flight == c.window && c.first == c.last);
  u8 ack[10];
  Buf b = {ack, 0, sizeof ack, 0, 1};
  var(&b, 192);
  var(&b, 0);
  var(&b, 0);
  var(&b, 192);
  View v = view(ack, b.n);
  assert(quic_ack(&c, APPLICATION, &v, 101) && done(v));
  assert(!c.flight && !c.in_flight && c.window == 386 * BASE_UDP);
  assert(c.srtt == 100 && quic_pto(&c) == 325);
  quic_drop_queues(&c);
}
static void test_pacing(void) {
  Conn c = {0};
  prepare_flight(&c, 20);
  c.srtt = 100;
  c.window = 24000;
  assert(quic_flush(&c, 1) == 3 && c.flight == 10);
  assert(quic_flush(&c, 1) == 3 && c.flight == 10);
  assert(quic_flush(&c, 3) == 1 && c.flight == 10);
  assert(quic_flush(&c, 4) == 2 && c.flight == 11);
  quic_reset_path(&c, 5);
  assert(quic_flush(&c, 5) == 1000 && c.flight == 10);
  quic_drop_queues(&c);
}
static void test_persistent_congestion(void) {
  for (unsigned gap = 0; gap <= 1; gap++) {
    Conn c = {0};
    prepare_flight(&c, 3);
    quic_flush(&c, 2);
    c.sample_start = 1;
    c.srtt = c.min_rtt = 10;
    c.smoothed_x8 = 80;
    c.sent_head->at = 490;
    c.sent_head->next->at = 300;
    c.sent_head->pn += gap;
    c.sent_head->next->pn += gap;
    c.space[APPLICATION].next += gap;
    u8 ack[] = {(u8)(2 + gap), 0, 0, 0};
    View v = view(ack, sizeof ack);
    assert(quic_ack(&c, APPLICATION, &v, 500) && done(v));
    quic_flush(&c, 500);
    // A missing number can be an intervening ACK, so reduce the window once.
    assert(c.window == (gap ? 8400 : 2400) && c.threshold == 8400);
    assert(c.min_rtt == (gap ? 10 : 0));
    quic_drop_queues(&c);
  }
}
static void test_timers(void) {
  Conn c = {0};
  prepare_flight(&c, 0);
  assert(quic_flush(&c, 1) == 30000);
  c.keys.expires = 312;
  assert(quic_flush(&c, 1) == 311);
  assert(quic_flush(&c, 312) == 29689);
  assert(quic_enqueue(&c, APPLICATION, view("test", 4)));
  blocked = 1;
  assert(quic_flush(&c, 315) == 1 && !c.flight && !c.in_flight);
  blocked = 0;
  assert(quic_flush(&c, 316) == 1000 && c.flight == 1);
  Packet *original = c.sent_head;
  assert(quic_flush(&c, 1316) == 2000 && c.flight == 2 && c.sent_head->next == original);
  assert(c.window == 12000 && c.timeouts == 1);
  quic_drop_queues(&c);
}
static void acknowledge(Conn *c, unsigned level, unsigned pn, u64 now) {
  u8 bytes[] = {(u8)pn, 0, 0, 0};
  View v = view(bytes, sizeof bytes);
  assert(quic_ack(c, level, &v, now) && done(v));
}
static void test_worker_pool(void) {
  Listener l = {0};
  Conn a = {.owner = &l}, b = {.owner = &l};
  assert(quic_enqueue(&a, APPLICATION, view("first", 5)));
  Packet *p = a.first;
  quic_drop_queues(&a);
  assert(!l.tx_packets && l.tx_cached == 1);
  assert(quic_enqueue(&b, APPLICATION, view("b", 1)));
  assert(b.first == p && p->n == 1 && !p->copy && p->data[1] == 0);
  quic_drop_queues(&b);
  Input x = {.owner = &l}, y = {.owner = &l};
  assert(quic_insert(&x, 0, view("old", 3), 0, 8));
  Block *block = x.head;
  quic_drop_input(&x);
  assert(quic_insert(&y, 1, view("y", 1), 1, 8));
  u8 out[2];
  assert(y.head == block && !quic_input_read(&y, out, 2));
  assert(quic_insert(&y, 0, view("x", 1), 0, 8));
  assert(quic_input_read(&y, out, 2) == 2 && !memcmp(out, "xy", 2));
  assert(!l.rx_blocks && l.rx_cached == 1);
  quic_pool_clear(&l);
}
static void test_send_budget(void) {
  Listener worker = {.tx_packets = MAX_TX_PACKETS - 1};
  Conn c = {.owner = &worker};
  prepare_flight(&c, 1);
  assert(!quic_enqueue(&c, APPLICATION, view("test", 4)));
  quic_flush(&c, 1);
  acknowledge(&c, APPLICATION, 0, 5);
  assert(worker.tx_packets == MAX_TX_PACKETS - 1 && !worker.tx_cached);
  assert(quic_enqueue(&c, APPLICATION, view("test", 4)));
  quic_drop_queues(&c);
  assert(worker.tx_packets == MAX_TX_PACKETS - 1);
}
static void test_loss_thresholds(void) {
  Conn c = {0};
  prepare_flight(&c, 5);
  quic_flush(&c, 10);
  acknowledge(&c, APPLICATION, 4, 90);
  // Gap of three retires #0 and #1 immediately. #2 and #3 have 10 ms
  // remaining before reaching 9/8 of the measured 80 ms RTT.
  assert(quic_flush(&c, 90) == 10 && c.window == 8400);
  assert(c.flight == 4 && c.sent_head->pn == 6);
  assert(quic_flush(&c, 99) == 1 && c.sent_head->pn == 6);
  quic_flush(&c, 100);
  assert(c.sent_head->pn == 8 && c.window == 8400 && !c.loss_due);
  assert(c.in_flight == 4800 && c.space[APPLICATION].flight == 4);
  quic_drop_queues(&c);
}
static void test_probe_delivery(void) {
  for (unsigned acked = 0; acked < 3; acked++) {
    Conn c = {0};
    prepare_flight(&c, 1);
    quic_flush(&c, 1);
    quic_flush(&c, 1001);
    quic_flush(&c, 3001);
    assert(c.flight == 3 && c.in_flight == 3600 && c.timeouts == 2);
    assert(c.sent_head->pn == 2 && c.sent_head->n == BASE_UDP - 21);
    acknowledge(&c, APPLICATION, acked, 3101);
    assert(!c.timeouts && c.flight == 2 && c.in_flight == 2400);
    for (Packet *p = c.sent_head; p; p = p->next)
      assert(!p->copy && !p->n);
    quic_reset_path(&c, 3102);
    assert(!c.first && !c.queued && !c.in_flight);
    quic_drop_queues(&c);
  }
}
static void test_space_timers(void) {
  Conn c = {.phase = 1, .active = 1, .started = 1};
  quic_recovery_init(&c);
  c.space[INITIAL].enabled = c.space[HANDSHAKE].enabled = 1;
  assert(quic_enqueue(&c, INITIAL, view("init", 4)));
  assert(quic_flush(&c, 1) == 1000);
  assert(quic_enqueue(&c, HANDSHAKE, view("crypto", 6)));
  assert(quic_flush(&c, 151) == 850);
  assert(quic_flush(&c, 1001) == 1150);
  assert(c.sent_head->level == INITIAL && c.space[INITIAL].flight == 2);
  quic_discard_initial(&c, 1002);
  assert(quic_flush(&c, 1002) == 149);
  assert(!c.space[INITIAL].enabled && c.flight == 1 && !c.timeouts);
  quic_flush(&c, 1151);
  assert(c.sent_head->level == HANDSHAKE && c.sent_head->n == 6);
  acknowledge(&c, HANDSHAKE, 0, 1161);
  assert(!c.timeouts && !c.sent_head->n);
  quic_drop_queues(&c);
}
static void test_ack_history(void) {
  Space s = {0};
  quic_remember(&s, 0);
  quic_remember(&s, 64);
  quic_remember(&s, 511);
  assert(quic_seen(&s, 64) && quic_seen(&s, 0) && !quic_seen(&s, 510));
  for (unsigned i = 510; i > 64; i--)
    quic_remember(&s, i);
  u8 out[ACK_RESERVE];
  Buf b = {out, 0, sizeof out, 0, 1};
  ack_frame(&s, &b);
  View v = view(out, b.n);
  assert(!b.bad && integer(&v) == 2 && integer(&v) == 511);
  assert(integer(&v) == 0 && integer(&v) == 1 && integer(&v) == 447);
  assert(integer(&v) == 62 && integer(&v) == 0 && done(v));
  quic_remember(&s, 1024);
  assert(quic_seen(&s, 511) && !quic_seen(&s, 513));
}
static void test_shared_socket_backpressure(void) {
  Conn downloading = {0}, handshake = {0};
  prepare_flight(&downloading, 0);
  prepare_flight(&handshake, 0);
  handshake.space[HANDSHAKE].enabled = handshake.space[HANDSHAKE].ack = 1;
  path_init(&downloading.path, 1472);
  downloading.path.confirmed = 1472;
  u8 data[1400] = {1};
  for (unsigned i = 0; i < 3; i++)
    assert(quic_data(&downloading, 0, i * sizeof data, view(data, sizeof data), 0));
  assert(quic_flush(&downloading, 1) == 1000 && downloading.flight == 3);
  blocked = 1;
  for (unsigned now = 1001; now <= 1003; now++) {
    assert(quic_flush(&downloading, now) == 1);
    assert(quic_flush(&handshake, now) == 1);
    assert(!downloading.timeouts && downloading.queued == 3);
    assert(downloading.flight == 3 && !downloading.first);
    assert(handshake.space[HANDSHAKE].ack && handshake.space[HANDSHAKE].enabled);
  }
  blocked = 0;
  assert(quic_flush(&handshake, 1004) > 1 && !handshake.space[HANDSHAKE].enabled);
  assert(quic_flush(&downloading, 1004) == 2000);
  assert(downloading.flight == 4 && !downloading.first && downloading.timeouts == 1);
  quic_drop_queues(&downloading);
}
#if UDP_BATCH > 1
static void test_partial_batch(void) {
  Conn c = {0};
  prepare_flight(&c, 5);
  short_batch = 2;
  assert(quic_flush(&c, 1) == 1);
  assert(c.flight == 2 && c.in_flight == 2400 && c.first && !c.first->tries);
  blocked = 0;
  quic_flush(&c, 2);
  assert(c.flight == 5 && c.in_flight == 6000 && !c.first);
  quic_drop_queues(&c);
}
#endif
int main(void) {
  test_reject_early();
  test_paths();
  test_epochs();
  test_reassembly();
  test_streams();
  test_recovery();
  test_black_hole();
  test_stream_writes();
  test_large_window();
  test_pacing();
  test_persistent_congestion();
  test_timers();
  test_ack_history();
  test_loss_thresholds();
  test_worker_pool();
  test_send_budget();
  test_probe_delivery();
  test_space_timers();
  test_shared_socket_backpressure();
#if UDP_BATCH > 1
  test_partial_batch();
#endif
  return 0;
}

// RFC 8446 sections 4.6.3 and 7.2. TX and RX advance independently.
// Serialize TX updates with application writes, including a reply requested
// by a simultaneous reader. Never retry an already-sent update on old keys.
static int advance(Session *s, int tx) {
  Traffic *t = tx ? &s->tx : &s->rx;
  hio_next_keys(t, t, 0);
  if (!(tx ? s->tx_kernel : s->rx_kernel))
    return 1;
  return kernel_rekey(s, t, tx);
}
static int post_handshake(Session *s, View body) {
  Buf *b = &s->messages;
  append(b, body.p, body.n);
  if (b->bad || b->n > 81920)
    return -3;
  while (b->n >= 4) {
    size_t len = 4 + (hio_be32(b->p) & 0xffffff);
    if (len > 65536)
      return -3;
    if (len > b->n)
      break;
    if (b->p[0] == 24) {
      // KeyUpdate must end at a record boundary.
      if (len != 5 || b->n != 5 || b->p[4] > 1)
        return -3;
      s->reply = b->p[4];
      b->n = 0;
      if (!advance(s, 0))
        return -3;
      return s->reply ? -2 : -4;
    }
    if (s->server || b->p[0] != 4)
      return -3;
    consume(b, len); // No resumption. Ignore authenticated NewSessionTicket.
  }
  return -4;
}
MOONBIT_FFI_EXPORT int tls13_needs_update(Session *s) {
  return s->failed || s->closed || s->reply || s->tx.seq >= (1ULL << 23);
}
MOONBIT_FFI_EXPORT int tls13_update(Session *s, int request) {
  if (!s->ready || s->closed || s->failed)
    return -1;
  u8 msg[5] = {24, 0, 0, 1, request && !s->reply};
  int rc = s->tx_kernel                              ? kernel_control(s, msg, sizeof msg)
           : emit(s, &s->tx, 22, msg, sizeof msg) ? 1
                                                     : -1;
  if (rc == 0)
    return 0;
  if (rc < 0 || !advance(s, 1)) {
    s->failed = 1;
    return -1;
  }
  s->reply = 0;
  return 1;
}

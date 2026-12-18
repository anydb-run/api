// The portable record engine always remains available without kTLS.
static int kernel_read(Session *s, u8 *out, int cap) {
  (void)s;
  (void)out;
  (void)cap;
  return -3;
}
MOONBIT_FFI_EXPORT int tls13_offload(Session *s, int fd) {
  (void)s;
  (void)fd;
  return 0;
}
MOONBIT_FFI_EXPORT int tls13_recv_handshake(Session *s, int fd) {
  (void)s;
  (void)fd;
  return -2;
}
static int kernel_rekey(Session *s, Traffic *t, int tx) {
  (void)s;
  (void)t;
  (void)tx;
  return 0;
}
static int kernel_control(Session *s, u8 *msg, size_t n) {
  (void)s;
  (void)msg;
  (void)n;
  return -1;
}

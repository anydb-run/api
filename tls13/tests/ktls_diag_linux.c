// Synthetic Linux ULP replies test both asymmetric configurations without
// assuming that the test device or kernel supports TLS 1.3 NIC offload.
#include "../ktls_diag_linux.h"
#include <assert.h>

struct field {
  struct rtattr attr;
  uint16_t value, pad;
};
struct reply {
  struct nlmsghdr hdr;
  struct inet_diag_msg tcp;
  struct rtattr ulp, tls;
  struct field tx, rx;
};
int main(void) {
  struct reply r = {0};
  r.hdr.nlmsg_type = SOCK_DIAG_BY_FAMILY;
  r.hdr.nlmsg_len = sizeof r;
  r.tcp.id.idiag_cookie[0] = 1;
  r.ulp.rta_type = INET_DIAG_ULP_INFO;
  r.ulp.rta_len = sizeof r.ulp + sizeof r.tls + 2 * sizeof(struct field);
  r.tls.rta_type = INET_ULP_INFO_TLS;
  r.tls.rta_len = sizeof r.tls + 2 * sizeof(struct field);
  r.tx.attr = (struct rtattr){RTA_LENGTH(2), TLS_INFO_TXCONF};
  r.rx.attr = (struct rtattr){RTA_LENGTH(2), TLS_INFO_RXCONF};
  r.tx.value = TLS_CONF_HW;
  r.rx.value = TLS_CONF_SW;
  assert(parse_paths(&r.hdr, sizeof r, &r.tcp.id) == (2 | (1 << 2)));
  r.tx.value = TLS_CONF_SW;
  r.rx.value = TLS_CONF_HW;
  assert(parse_paths(&r.hdr, sizeof r, &r.tcp.id) == (1 | (2 << 2)));
  struct inet_diag_sockid other = {0};
  assert(!parse_paths(&r.hdr, sizeof r, &other));
  assert(!parse_paths(&r.hdr, sizeof r - 1, &r.tcp.id));
  r.tx.value = TLS_CONF_BASE;
  r.rx.attr.rta_len = RTA_LENGTH(1);
  assert(!parse_paths(&r.hdr, sizeof r, &r.tcp.id));
  assert(!kernel_paths(-1));
}

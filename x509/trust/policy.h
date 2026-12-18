#include "../dns.h"
static u8 lower(u8 x) { return x >= 'A' && x <= 'Z' ? x + 32 : x; }
static int dns_match(View name, const char *host) {
  if (name.n >= 3 && name.p[0] == '*' && name.p[1] == '.') {
    const char *dot = strchr(host, '.');
    if (!dot || dot == host || !strchr(dot + 1, '.'))
      return 0;
    host = dot + 1;
    take(&name, 2);
  }
  if (name.n != strlen(host))
    return 0;
  for (size_t i = 0; i < name.n; i++)
    if (!name.p[i] || lower(name.p[i]) != lower(host[i]))
      return 0;
  return 1;
}
static int matches_host(View oct, const char *host) {
  View names = der(&oct, 48);
  int matched = 0;
  u8 ip[16];
  int literal = strchr(host, ':') != NULL || strspn(host, "0123456789.") == strlen(host);
  int size = literal ? hio_address(host, ip) : 0;
  if (literal && !size)
    return 0;
  if (!literal && !hio_dns_host(view(host, strlen(host)), NULL, 0))
    return 0;
  while (names.n && !names.bad) {
    int tag = names.p[0];
    View name = der(&names, tag);
    if (!literal && tag == 0x82 && dns_match(name, host))
      matched = 1;
    if (literal && tag == 0x87 && same(name, ip, size))
      matched = 1;
  }
  return matched && done(names) && done(oct);
}
// Decode one extension and reject duplicates in the standard 2.5.29 range.
static int next_extension(View *list, u64 *seen, int *critical, View *oct) {
  View e = der(list, 48), oid = der(&e, 6);
  *critical = e.n && *e.p == 1;
  if (*critical && !same(der(&e, 1), "\xff", 1))
    return -1;
  *oct = der(&e, 4);
  if (!done(e))
    return -1;
  unsigned id = oid.n == 3 && oid.p[0] == 85 && oid.p[1] == 29 ? oid.p[2] : 255;
  if (id < 64) {
    if (*seen & (1ULL << id))
      return -1;
    *seen |= 1ULL << id;
  }
  return id;
}

int hio_cert_matches_name(View raw, const char *host) {
  Cert leaf;
  if (!parse_cert(raw, &leaf))
    return 0;
  View list = leaf.extensions;
  u64 seen = 0;
  int matched = 0;
  while (list.n && !list.bad) {
    View oct;
    int critical;
    int id = next_extension(&list, &seen, &critical, &oct);
    if (id < 0)
      return 0;
    if (id == 17)
      matched = matches_host(oct, host);
  }
  return done(list) && matched;
}

static int permitted(const Cert *cert, const char *host, int depth) {
  int64_t now = time(NULL);
  if (now == -1 || now < cert->not_before || now > cert->not_after)
    return 0;
  int ca = 0, matched = 0;
  View list = cert->extensions;
  u64 seen = 0;
  while (list.n && !list.bad) {
    View oct;
    int critical;
    int id = next_extension(&list, &seen, &critical, &oct);
    if (id < 0)
      return 0;
    if (id == 19) {
      View bc = der(&oct, 48);
      if (bc.n && *bc.p == 1) {
        ca = same(der(&bc, 1), "\xff", 1);
        if (!ca)
          return 0;
      }
      if (bc.n) {
        View path = der(&bc, 2);
        if (!ca || path.n != 1 || *path.p > 127 || depth - 1 > *path.p)
          return 0;
      }
      if (!done(oct) || !done(bc))
        return 0;
    } else if (id == 15) {
      View bits = der(&oct, 3);
      if (!done(oct) || bits.n < 2 || bits.p[0] > 7 || !(bits.p[1] & (depth ? 4 : 128)))
        return 0;
    } else if (id == 37) {
      View usages = der(&oct, 48);
      int ok = 0;
      while (usages.n && !usages.bad)
        ok |= same(der(&usages, 6), "\x2b\x06\x01\x05\x05\x07\x03\x01", 8);
      if (!ok || !done(usages) || !done(oct))
        return 0;
    } else if (id == 17 && !depth)
      matched = matches_host(oct, host);
    else if (critical || id == 30 || id == 36 || id == 54)
      return 0;
  }
  return done(list) && (depth ? ca : (!ca && matched));
}

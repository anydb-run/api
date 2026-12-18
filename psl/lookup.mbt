///|
#inline
fn ascii_lower_byte(b : Byte) -> Byte {
  if b >= b'A' && b <= b'Z' {
    (b.to_int() + 32).to_byte()
  } else {
    b
  }
}

///|
#inline
fn ascii_lower_u16(ch : UInt16) -> Int32 {
  let c = ch.to_int()
  if c >= 65 && c <= 90 {
    c + 32
  } else {
    c
  }
}

///|
#inline
fn read_uint64_le(b : Bytes, off : Int32) -> UInt64 {
  b[off].to_uint64() |
  (b[off + 1].to_uint64() << 8) |
  (b[off + 2].to_uint64() << 16) |
  (b[off + 3].to_uint64() << 24) |
  (b[off + 4].to_uint64() << 32) |
  (b[off + 5].to_uint64() << 40) |
  (b[off + 6].to_uint64() << 48) |
  (b[off + 7].to_uint64() << 56)
}

///|
#inline
fn read_node_u64(nodes : FixedArray[Bytes], idx : Int32) -> UInt64 {
  read_uint64_le(nodes[idx >> 10], (idx & 1023) << 3)
}

///|
#inline
fn read_uint16_le(b : Bytes, off : Int32) -> Int32 {
  b[off].to_int() | (b[off + 1].to_int() << 8)
}

///|
#inline
fn node_label_off(w : UInt64) -> Int32 {
  (w & 0xFFFFUL).to_int()
}

///|
#inline
fn node_label_len(w : UInt64) -> Int32 {
  ((w >> 16) & 0x3FUL).to_int()
}

///|
#inline
fn node_is_rule(w : UInt64) -> Bool {
  ((w >> 22) & 1UL) != 0UL
}

///|
#inline
fn node_has_wild(w : UInt64) -> Bool {
  ((w >> 23) & 1UL) != 0UL
}

///|
#inline
fn node_is_exc(w : UInt64) -> Bool {
  ((w >> 24) & 1UL) != 0UL
}

///|
#inline
fn node_child_start(w : UInt64) -> Int32 {
  ((w >> 25) & 0x3FFFUL).to_int()
}

///|
#inline
fn node_child_count(w : UInt64) -> Int32 {
  ((w >> 39) & 0xFFFUL).to_int()
}

///|
#inline
fn node_inline_key(w : UInt64) -> Int32 {
  ((w >> 56) & 0xFFUL).to_int()
}

///|
fn cmp_bytes_label(
  bv : BytesView,
  off : Int32,
  len : Int32,
  labels : Bytes,
  l_off : Int32,
  l_len : Int32,
) -> Int32 {
  let min = if len < l_len { len } else { l_len }
  for i in 0..<min {
    let ca = ascii_lower_byte(bv[off + i]).to_int()
    let cb = labels[l_off + i].to_int()
    if ca != cb {
      return ca - cb
    }
  }
  len - l_len
}

///|
fn cmp_ascii_str_label(
  s : StringView,
  off : Int32,
  len : Int32,
  labels : Bytes,
  l_off : Int32,
  l_len : Int32,
) -> Int32 {
  let min = if len < l_len { len } else { l_len }
  for i in 0..<min {
    let ca = ascii_lower_u16(s.unsafe_get(off + i))
    let cb = labels[l_off + i].to_int()
    if ca != cb {
      return ca - cb
    }
  }
  len - l_len
}

///|
fn find_root_bytes(
  table : PslTable,
  bv : BytesView,
  off : Int32,
  len : Int32,
) -> (Int32, UInt64) {
  let b0 = ascii_lower_byte(bv[off]).to_int()
  let bucket_off = b0 * 4
  let start = read_uint16_le(table.root_bucket, bucket_off)
  let count = read_uint16_le(table.root_bucket, bucket_off + 2)
  if count == 0 {
    return (-1, 0UL)
  }
  let b1 = if len >= 2 { ascii_lower_byte(bv[off + 1]).to_int() } else { 0 }
  let nodes = table.nodes
  let labels = table.labels
  let mut lo = start
  let mut hi = start + count
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let w = read_node_u64(nodes, mid)
    let k1 = node_inline_key(w)
    let cmp = if k1 != b1 {
      b1 - k1
    } else {
      cmp_bytes_label(
        bv,
        off,
        len,
        labels,
        node_label_off(w),
        node_label_len(w),
      )
    }
    if cmp == 0 {
      return (mid, w)
    } else if cmp < 0 {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  (-1, 0UL)
}

///|
fn find_child_bytes(
  table : PslTable,
  start : Int32,
  count : Int32,
  bv : BytesView,
  off : Int32,
  len : Int32,
) -> (Int32, UInt64) {
  if count == 0 {
    return (-1, 0UL)
  }
  let b0 = ascii_lower_byte(bv[off]).to_int()
  let nodes = table.nodes
  let labels = table.labels
  let mut lo = start
  let mut hi = start + count
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let w = read_node_u64(nodes, mid)
    let k0 = node_inline_key(w)
    let cmp = if k0 != b0 {
      b0 - k0
    } else {
      cmp_bytes_label(
        bv,
        off,
        len,
        labels,
        node_label_off(w),
        node_label_len(w),
      )
    }
    if cmp == 0 {
      return (mid, w)
    } else if cmp < 0 {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  (-1, 0UL)
}

///|
fn find_root_ascii(
  table : PslTable,
  s : StringView,
  off : Int32,
  len : Int32,
) -> (Int32, UInt64) {
  let b0 = ascii_lower_u16(s.unsafe_get(off))
  let bucket_off = b0 * 4
  let start = read_uint16_le(table.root_bucket, bucket_off)
  let count = read_uint16_le(table.root_bucket, bucket_off + 2)
  if count == 0 {
    return (-1, 0UL)
  }
  let b1 = if len >= 2 { ascii_lower_u16(s.unsafe_get(off + 1)) } else { 0 }
  let nodes = table.nodes
  let labels = table.labels
  let mut lo = start
  let mut hi = start + count
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let w = read_node_u64(nodes, mid)
    let k1 = node_inline_key(w)
    let cmp = if k1 != b1 {
      b1 - k1
    } else {
      cmp_ascii_str_label(
        s,
        off,
        len,
        labels,
        node_label_off(w),
        node_label_len(w),
      )
    }
    if cmp == 0 {
      return (mid, w)
    } else if cmp < 0 {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  (-1, 0UL)
}

///|
fn find_child_ascii(
  table : PslTable,
  start : Int32,
  count : Int32,
  s : StringView,
  off : Int32,
  len : Int32,
) -> (Int32, UInt64) {
  if count == 0 {
    return (-1, 0UL)
  }
  let b0 = ascii_lower_u16(s.unsafe_get(off))
  let nodes = table.nodes
  let labels = table.labels
  let mut lo = start
  let mut hi = start + count
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let w = read_node_u64(nodes, mid)
    let k0 = node_inline_key(w)
    let cmp = if k0 != b0 {
      b0 - k0
    } else {
      cmp_ascii_str_label(
        s,
        off,
        len,
        labels,
        node_label_off(w),
        node_label_len(w),
      )
    }
    if cmp == 0 {
      return (mid, w)
    } else if cmp < 0 {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  (-1, 0UL)
}

///|
fn has_valid_prefix_bytes(bv : BytesView, suf_start : Int32) -> Bool {
  if suf_start == 0 {
    return true
  }
  if bv[0] == b'.' {
    return false
  }
  for i in 0..<(suf_start - 1) {
    if bv[i] == b'.' && bv[i + 1] == b'.' {
      return false
    }
  }
  true
}

///|
fn has_valid_prefix_ascii(s : StringView, suf_start : Int32) -> Bool {
  if suf_start == 0 {
    return true
  }
  if s.unsafe_get(0).to_int() == 46 {
    return false
  }
  for i in 0..<(suf_start - 1) {
    if s.unsafe_get(i).to_int() == 46 && s.unsafe_get(i + 1).to_int() == 46 {
      return false
    }
  }
  true
}

///|
fn lookup_bytes_raw(
  table : PslTable,
  bv : BytesView,
) -> (Int32, Int32, Int32, Bool, Bool)? {
  let n = bv.length()
  if n == 0 || bv[0] == b'.' {
    return None
  }
  let is_fqdn = bv[n - 1] == b'.'
  let end_idx = if is_fqdn { n - 1 } else { n }
  if end_idx == 0 {
    return None
  }
  let mut cursor = end_idx
  let mut cur_node = -1
  let mut cur_child_start = 0
  let mut cur_child_count = 0
  let mut cur_has_wild = false
  let mut best_suf_start = -1
  let mut best_is_icann = false
  let mut prev_label_start = end_idx
  let mut last_label_start = -1

  for ;; {
    let mut p = cursor - 1
    while p >= 0 && bv[p] != b'.' {
      p -= 1
    }
    let cur_start = p + 1
    let label_len = cursor - cur_start
    if label_len == 0 || label_len > 63 {
      return None
    }
    if last_label_start < 0 {
      last_label_start = cur_start
    }
    if cur_has_wild {
      best_suf_start = cur_start
      best_is_icann = true
    }
    let (child_idx, w) = if cur_node < 0 {
      find_root_bytes(table, bv, cur_start, label_len)
    } else {
      find_child_bytes(
        table, cur_child_start, cur_child_count, bv, cur_start, label_len,
      )
    }
    if child_idx < 0 {
      break
    }
    if node_is_exc(w) {
      best_suf_start = prev_label_start
      best_is_icann = true
      break
    }
    if node_is_rule(w) {
      best_suf_start = cur_start
      best_is_icann = true
    }
    cur_node = child_idx
    cur_child_start = node_child_start(w)
    cur_child_count = node_child_count(w)
    cur_has_wild = node_has_wild(w)
    if cur_child_count == 0 && !cur_has_wild {
      break
    }
    prev_label_start = cur_start
    if cur_start == 0 {
      break
    }
    cursor = cur_start - 1
  }

  if best_suf_start < 0 {
    best_suf_start = last_label_start
    best_is_icann = false
  }
  if !has_valid_prefix_bytes(bv, best_suf_start) {
    return None
  }
  let dom_start = if best_suf_start == 0 {
    -1
  } else {
    let mut p = best_suf_start - 2
    while p >= 0 && bv[p] != b'.' {
      p -= 1
    }
    p + 1
  }
  Some((dom_start, best_suf_start, end_idx, is_fqdn, best_is_icann))
}

///|
fn lookup_ascii_raw(
  table : PslTable,
  s : StringView,
) -> (Int32, Int32, Int32, Bool, Bool)? {
  let n = s.length()
  if n == 0 || s.unsafe_get(0).to_int() == 46 {
    return None
  }
  let is_fqdn = s.unsafe_get(n - 1).to_int() == 46
  let end_idx = if is_fqdn { n - 1 } else { n }
  if end_idx == 0 {
    return None
  }
  let mut cursor = end_idx
  let mut cur_node = -1
  let mut cur_child_start = 0
  let mut cur_child_count = 0
  let mut cur_has_wild = false
  let mut best_suf_start = -1
  let mut best_is_icann = false
  let mut prev_label_start = end_idx
  let mut last_label_start = -1

  for ;; {
    let mut p = cursor - 1
    while p >= 0 && s.unsafe_get(p).to_int() != 46 {
      p -= 1
    }
    let cur_start = p + 1
    let label_len = cursor - cur_start
    if label_len == 0 || label_len > 63 {
      return None
    }
    if last_label_start < 0 {
      last_label_start = cur_start
    }
    if cur_has_wild {
      best_suf_start = cur_start
      best_is_icann = true
    }
    let (child_idx, w) = if cur_node < 0 {
      find_root_ascii(table, s, cur_start, label_len)
    } else {
      find_child_ascii(
        table, cur_child_start, cur_child_count, s, cur_start, label_len,
      )
    }
    if child_idx < 0 {
      break
    }
    if node_is_exc(w) {
      best_suf_start = prev_label_start
      best_is_icann = true
      break
    }
    if node_is_rule(w) {
      best_suf_start = cur_start
      best_is_icann = true
    }
    cur_node = child_idx
    cur_child_start = node_child_start(w)
    cur_child_count = node_child_count(w)
    cur_has_wild = node_has_wild(w)
    if cur_child_count == 0 && !cur_has_wild {
      break
    }
    prev_label_start = cur_start
    if cur_start == 0 {
      break
    }
    cursor = cur_start - 1
  }

  if best_suf_start < 0 {
    best_suf_start = last_label_start
    best_is_icann = false
  }
  if !has_valid_prefix_ascii(s, best_suf_start) {
    return None
  }
  let dom_start = if best_suf_start == 0 {
    -1
  } else {
    let mut p = best_suf_start - 2
    while p >= 0 && s.unsafe_get(p).to_int() != 46 {
      p -= 1
    }
    p + 1
  }
  Some((dom_start, best_suf_start, end_idx, is_fqdn, best_is_icann))
}

///|
#inline
fn is_pure_ascii(s : StringView) -> Bool {
  let mut acc = 0
  for i in 0..<s.length() {
    acc = acc | s.unsafe_get(i).to_int()
  }
  (acc & 0xFF80) == 0
}

///|
fn utf8_byte_to_utf16_offset(s : StringView, byte_target : Int32) -> Int32 {
  let mut bytes = 0
  let mut u16_pos = 0
  for ch in s {
    if bytes >= byte_target {
      return u16_pos
    }
    let cp = ch.to_int()
    if cp < 0x80 {
      bytes += 1
      u16_pos += 1
    } else if cp < 0x800 {
      bytes += 2
      u16_pos += 1
    } else if cp < 0x10000 {
      bytes += 3
      u16_pos += 1
    } else {
      bytes += 4
      u16_pos += 2
    }
  }
  u16_pos
}

///|
fn PslTable::domain_bounds(
  self : PslTable,
  name : StringView,
) -> (Int32, Int32, Int32, Bool)? {
  if is_pure_ascii(name) {
    match lookup_ascii_raw(self, name) {
      Some((dom, suf, end_idx, _, _)) if dom >= 0 =>
        Some((dom, suf, end_idx, true))
      _ => None
    }
  } else {
    let raw = @utf8.encode(name)
    match lookup_bytes_raw(self, raw) {
      Some((dom, suf, end_idx, _, _)) if dom >= 0 =>
        Some(
          (
            utf8_byte_to_utf16_offset(name, dom),
            utf8_byte_to_utf16_offset(name, suf),
            utf8_byte_to_utf16_offset(name, end_idx),
            false,
          ),
        )
      _ => None
    }
  }
}

///|
/// Find the public suffix of `name` using this table.
pub fn PslTable::suffix_bytes(
  self : PslTable,
  name : BytesView,
) -> SuffixBytes? {
  match lookup_bytes_raw(self, name) {
    Some((_, suf_start, _, is_fqdn, is_icann)) =>
      Some({ value: name[suf_start:], is_icann, is_fqdn, })
    None => None
  }
}

///|
/// Find the registrable domain of `name` using this table.
pub fn PslTable::domain_bytes(
  self : PslTable,
  name : BytesView,
) -> DomainBytes? {
  match lookup_bytes_raw(self, name) {
    Some((dom_start, suf_start, _, is_fqdn, is_icann)) if dom_start >= 0 =>
      Some({
        value: name[dom_start:],
        suffix: { value: name[suf_start:], is_icann, is_fqdn, },
      })
    _ => None
  }
}

///|
/// Find the public suffix of `name` using this table.
pub fn PslTable::suffix(self : PslTable, name : StringView) -> Suffix? {
  if is_pure_ascii(name) {
    match lookup_ascii_raw(self, name) {
      Some((_, suf_start, _, is_fqdn, is_icann)) =>
        Some({ value: name[suf_start:].to_owned(), is_icann, is_fqdn, })
      None => None
    }
  } else {
    let raw = @utf8.encode(name)
    match lookup_bytes_raw(self, raw) {
      Some((_, suf_start, _, is_fqdn, is_icann)) =>
        Some({ value: @utf8.decode_lossy(raw[suf_start:]), is_icann, is_fqdn, })
      None => None
    }
  }
}

///|
/// Find the registrable domain of `name` using this table.
pub fn PslTable::domain(self : PslTable, name : StringView) -> Domain? {
  if is_pure_ascii(name) {
    match lookup_ascii_raw(self, name) {
      Some((dom_start, suf_start, _, is_fqdn, is_icann)) if dom_start >= 0 =>
        Some({
          value: name[dom_start:].to_owned(),
          suffix: { value: name[suf_start:].to_owned(), is_icann, is_fqdn, },
        })
      _ => None
    }
  } else {
    let raw = @utf8.encode(name)
    match lookup_bytes_raw(self, raw) {
      Some((dom_start, suf_start, _, is_fqdn, is_icann)) if dom_start >= 0 =>
        Some({
          value: @utf8.decode_lossy(raw[dom_start:]),
          suffix: {
            value: @utf8.decode_lossy(raw[suf_start:]),
            is_icann,
            is_fqdn,
          },
        })
      _ => None
    }
  }
}

///|
/// Find the public suffix of `name` against the default ICANN table.
pub fn suffix(name : StringView) -> Suffix? {
  icann_table().suffix(name)
}

///|
/// Find the registrable domain of `name` against the default ICANN table.
pub fn domain(name : StringView) -> Domain? {
  icann_table().domain(name)
}

///|
/// Find the public suffix of `name` as a zero-copy `BytesView`.
pub fn suffix_bytes(name : BytesView) -> SuffixBytes? {
  icann_table().suffix_bytes(name)
}

///|
/// Find the registrable domain of `name` as a zero-copy `BytesView`.
pub fn domain_bytes(name : BytesView) -> DomainBytes? {
  icann_table().domain_bytes(name)
}

///|
/// Return the matched public suffix string if valid.
pub fn suffix_str(name : StringView) -> String? {
  match suffix(name) {
    Some(s) => Some(s.value)
    None => None
  }
}

///|
/// Return the registrable domain string if `name` has at least one label above its public suffix.
pub fn domain_str(name : StringView) -> String? {
  match domain(name) {
    Some(d) => Some(d.value)
    None => None
  }
}

///|
/// Zero-allocation slice returning the registrable domain as a `StringView` of `name`.
pub fn domain_view(name : StringView) -> StringView? {
  match icann_table().domain_bounds(name) {
    Some((dom_start, _, _, _)) => Some(name[dom_start:])
    None => None
  }
}

///|
/// Return `true` if `name` is a known ICANN public suffix itself (not a registrable domain).
pub fn is_public_suffix(name : StringView) -> Bool {
  match suffix(name) {
    Some(s) => s.is_icann && s.value.length() == name.length()
    None => false
  }
}

///|
fn make_test_bytes(len : Int32, fill : Byte) -> Bytes {
  Bytes::make(len, fill)
}

///|
fn with_byte_at(len : Int32, pos : Int32, val : Byte, fill : Byte) -> Bytes {
  let arr = FixedArray::make(len, fill)
  arr[pos] = val
  Bytes::from_array(arr[:])
}

///|
let simd_test_lengths : Array[Int32] = [
  0, 1, 7, 15, 16, 17, 31, 32, 33, 63, 64, 65, 255, 1024, 4096,
]

///|
let simd_unaligned_offsets : Array[Int32] = [0, 1, 3, 17]

///|
fn make_pattern_bytes(
  prefix_pad : Int32,
  len : Int32,
  fill : Byte,
) -> BytesView {
  let total = prefix_pad + len + 7
  let arr = FixedArray::make(total, b'X')
  for i in 0..<len {
    arr[prefix_pad + i] = fill
  }
  Bytes::from_array(arr[:])[prefix_pad:prefix_pad + len]
}

///|
fn make_bytes_with_patch(
  prefix_pad : Int32,
  len : Int32,
  fill : Byte,
  patch_at : Int32?,
  patch_bytes : Bytes,
) -> BytesView {
  let total = prefix_pad + len + 7
  let arr = FixedArray::make(total, b'X')
  for i in 0..<len {
    arr[prefix_pad + i] = fill
  }
  if patch_at is Some(pos) {
    for j in 0..<patch_bytes.length() {
      if pos + j < len {
        arr[prefix_pad + pos + j] = patch_bytes[j]
      }
    }
  }
  Bytes::from_array(arr[:])[prefix_pad:prefix_pad + len]
}

///|
fn assert_view_parity(
  view : BytesView,
  needle : Byte,
  other_same_case : BytesView,
  other_diff : BytesView,
) -> Unit raise {
  @simd.set_forced_fallback(false)
  let s_fb = @simd.find_byte(view, needle)
  let s_lf = @simd.find_lf(view)
  let s_crlf = @simd.find_crlf(view)
  let s_crlf2 = @simd.find_crlf2(view)
  let s_ascii = @simd.is_all_ascii(view)
  let s_ctl_f = @simd.has_bad_ctl(view, allow_tab=false)
  let s_ctl_t = @simd.has_bad_ctl(view, allow_tab=true)
  let s_scan = @simd.scan_field_value(view)
  let s_eq_same = @simd.eq_ascii_ignore_case(view, other_same_case)
  let s_eq_diff = @simd.eq_ascii_ignore_case(view, other_diff)

  @simd.set_forced_fallback(true)
  let f_fb = @simd.find_byte(view, needle)
  let f_lf = @simd.find_lf(view)
  let f_crlf = @simd.find_crlf(view)
  let f_crlf2 = @simd.find_crlf2(view)
  let f_ascii = @simd.is_all_ascii(view)
  let f_ctl_f = @simd.has_bad_ctl(view, allow_tab=false)
  let f_ctl_t = @simd.has_bad_ctl(view, allow_tab=true)
  let f_scan = @simd.scan_field_value(view)
  let f_eq_same = @simd.eq_ascii_ignore_case(view, other_same_case)
  let f_eq_diff = @simd.eq_ascii_ignore_case(view, other_diff)

  @simd.set_forced_fallback(false)

  assert_eq(s_fb, f_fb)
  assert_eq(s_lf, f_lf)
  assert_eq(s_crlf, f_crlf)
  assert_eq(s_crlf2, f_crlf2)
  assert_eq(s_ascii, f_ascii)
  assert_eq(s_ctl_f, f_ctl_f)
  assert_eq(s_ctl_t, f_ctl_t)
  assert_eq(s_scan, f_scan)
  assert_eq(s_eq_same, f_eq_same)
  assert_eq(s_eq_diff, f_eq_diff)
}

///|
test "simd level detection and forced fallback toggle" {
  let hw = @simd.detect_level()
  @simd.set_forced_fallback(false)
  assert_true(!@simd.is_forced_fallback())
  assert_eq(@simd.active_level(), hw)

  @simd.set_forced_fallback(true)
  assert_true(@simd.is_forced_fallback())
  assert_eq(@simd.active_level(), @simd.SimdLevel::Scalar)

  @simd.set_forced_fallback(false)
  assert_eq(@simd.active_level(), hw)
}

///|
test "simd vs scalar parity across vector boundaries (0..140 bytes)" {
  defer @simd.set_forced_fallback(false)

  assert_eq(@simd.find_byte(b"", b'a'), None)
  assert_eq(@simd.find_lf(b""), None)
  assert_eq(@simd.find_crlf(b"\r"), None)
  assert_eq(@simd.find_crlf2(b"\r\n\r"), None)
  assert_true(@simd.is_all_ascii(b""))
  assert_true(!@simd.has_bad_ctl(b""))
  assert_eq(@simd.scan_field_value(b""), { bad_ctl: false, non_ascii: false, })
  assert_true(@simd.eq_ascii_ignore_case(b"", b""))

  for len in 1..<=140 {
    let target_pos = len - 1
    let buf = with_byte_at(len, target_pos, b'Z', b'a')
    let sliced = (b"xx" + buf + b"yy")[2:2 + len]

    @simd.set_forced_fallback(false)
    let simd_fb = @simd.find_byte(sliced, b'Z')
    let simd_ascii = @simd.is_all_ascii(sliced)

    @simd.set_forced_fallback(true)
    let scal_fb = @simd.find_byte(sliced, b'Z')
    let scal_ascii = @simd.is_all_ascii(sliced)

    assert_eq(simd_fb, Some(target_pos))
    assert_eq(simd_fb, scal_fb)
    assert_true(simd_ascii)
    assert_eq(simd_ascii, scal_ascii)

    let hi_buf = with_byte_at(len, target_pos, b'\x80', b'a')
    @simd.set_forced_fallback(false)
    let simd_hi = @simd.is_all_ascii(hi_buf)
    @simd.set_forced_fallback(true)
    let scal_hi = @simd.is_all_ascii(hi_buf)
    assert_true(!simd_hi)
    assert_eq(simd_hi, scal_hi)
  }
}

///|
test "find_lf, find_crlf, find_crlf2 parity across boundaries" {
  defer @simd.set_forced_fallback(false)

  for n in 0..<=80 {
    let arr = FixedArray::make(n + 6, b'x')
    if n >= 3 {
      arr[1] = b'\n'
    }
    arr[n] = b'\r'
    arr[n + 1] = b'\n'
    arr[n + 2] = b'\r'
    arr[n + 3] = b'\n'
    arr[n + 4] = b'z'
    let data = Bytes::from_array(arr[:])
    let view = data[0:n + 5]

    @simd.set_forced_fallback(false)
    let s_lf = @simd.find_lf(view)
    let s_crlf = @simd.find_crlf(view)
    let s_crlf2 = @simd.find_crlf2(view)

    @simd.set_forced_fallback(true)
    let f_lf = @simd.find_lf(view)
    let f_crlf = @simd.find_crlf(view)
    let f_crlf2 = @simd.find_crlf2(view)

    assert_eq(s_lf, f_lf)
    assert_eq(s_crlf, Some(n))
    assert_eq(s_crlf, f_crlf)
    assert_eq(s_crlf2, Some(n))
    assert_eq(s_crlf2, f_crlf2)
  }
}

///|
test "has_bad_ctl, scan_field_value, eq_ascii_ignore_case parity" {
  defer @simd.set_forced_fallback(false)

  let long_ok = make_test_bytes(70, b'a') + b"\t" + make_test_bytes(70, b'Z')
  let long_non_ascii = make_test_bytes(70, b'a') +
    b"\xc3\xa9" +
    make_test_bytes(10, b'b')
  let long_ctl_del = make_test_bytes(70, b'a') + b"\x7f" + b"\x80"
  let long_ctl_nul = make_test_bytes(35, b'a') +
    b"\x00" +
    make_test_bytes(40, b'b')
  let long_hi_then_ctl = make_test_bytes(20, b'a') +
    b"\x80" +
    make_test_bytes(45, b'b') +
    b"\x01"

  let samples : Array[Bytes] = [
    long_ok, long_non_ascii, long_ctl_del, long_ctl_nul, long_hi_then_ctl, b"\t",
    b"\x00", b"\x1f", b"\x7f", b" ", b"abc\x80def",
  ]
  for s in samples {
    @simd.set_forced_fallback(false)
    let s1 = @simd.has_bad_ctl(s, allow_tab=false)
    let s2 = @simd.has_bad_ctl(s, allow_tab=true)
    let s3 = @simd.scan_field_value(s)

    @simd.set_forced_fallback(true)
    let f1 = @simd.has_bad_ctl(s, allow_tab=false)
    let f2 = @simd.has_bad_ctl(s, allow_tab=true)
    let f3 = @simd.scan_field_value(s)

    assert_eq(s1, f1)
    assert_eq(s2, f2)
    assert_eq(s3, f3)
  }

  let lhs = b"Content-Type: Application/Json; Charset=UTF-8; X-Custom-Header=AbCdEfGhIjKlMnOpQrStUvWxYz0123456789"
  let rhs = b"content-type: application/json; charset=utf-8; x-custom-header=abcdefghijklmnopqrstuvwxyz0123456789"
  let bad_punct = b"content-type: application/json; charset=utf-8; x-custom-header=abcdefghijklmnopqrstuvwxyz012345678\x19"
  let bad_at = b"content-type: application/json; charset=utf-8; x-custom-header=@bcdefghijklmnopqrstuvwxyz0123456789"

  @simd.set_forced_fallback(false)
  assert_true(@simd.eq_ascii_ignore_case(lhs, rhs))
  assert_true(!@simd.eq_ascii_ignore_case(lhs, bad_punct))
  assert_true(!@simd.eq_ascii_ignore_case(lhs, bad_at))
  assert_true(!@simd.eq_ascii_ignore_case(b"ab[", b"ab{"))

  @simd.set_forced_fallback(true)
  assert_true(@simd.eq_ascii_ignore_case(lhs, rhs))
  assert_true(!@simd.eq_ascii_ignore_case(lhs, bad_punct))
  assert_true(!@simd.eq_ascii_ignore_case(lhs, bad_at))
  assert_true(!@simd.eq_ascii_ignore_case(b"ab[", b"ab{"))
}

///|
test "simd active_level vs Scalar parity across unaligned offsets and large sizes" {
  defer @simd.set_forced_fallback(false)

  for offset in simd_unaligned_offsets {
    for len in simd_test_lengths {
      let v_ascii = make_pattern_bytes(offset, len, b'a')
      let v_upper = make_pattern_bytes(offset, len, b'A')
      let diff_pos : Int32? = if len > 0 { Some(len - 1) } else { None }
      let v_diff = make_bytes_with_patch(offset, len, b'a', diff_pos, b"b")
      assert_view_parity(v_ascii, b'z', v_upper, v_diff)

      if len >= 1 {
        let tail_z = make_bytes_with_patch(
          offset,
          len,
          b'm',
          Some(len - 1),
          b"Z",
        )
        assert_view_parity(tail_z, b'Z', tail_z, v_ascii)
      }
      if len >= 2 {
        let tail_crlf = make_bytes_with_patch(
          offset,
          len,
          b'm',
          Some(len - 2),
          b"\r\n",
        )
        assert_view_parity(tail_crlf, b'\n', tail_crlf, v_ascii)
      }
      if len >= 4 {
        let crlf2_at = if len >= 18 { len / 2 - 2 } else { len - 4 }
        let has_crlf2 = make_bytes_with_patch(
          offset,
          len,
          b'h',
          Some(crlf2_at),
          b"\r\n\r\n",
        )
        assert_view_parity(has_crlf2, b'\r', has_crlf2, v_ascii)
      }
      if len >= 1 {
        let pos = if len > 8 { len / 2 } else { len - 1 }
        for bad in [b'\x80', b'\xff', b'\t', b'\x00', b'\x1f', b'\x7f'] {
          let patched = make_bytes_with_patch(
            offset,
            len,
            b'k',
            Some(pos),
            Bytes::from_array([bad][:]),
          )
          assert_view_parity(patched, bad, patched, v_ascii)
        }
      }
    }
  }
}

///|
test "simd direct [1:], [3:], [17:] slice parity and boundary-spanning CRLF2" {
  defer @simd.set_forced_fallback(false)

  let base_len = 4160
  let raw_a = FixedArray::make(base_len, b'A')
  let raw_b = FixedArray::make(base_len, b'a')
  for i in 0..<base_len {
    raw_a[i] = (b'A'.to_int() + i % 26).to_byte()
    raw_b[i] = (b'a'.to_int() + i % 26).to_byte()
  }
  let buf_a = Bytes::from_array(raw_a[:])
  let buf_b = Bytes::from_array(raw_b[:])

  for start in [1, 3, 17] {
    for len in simd_test_lengths {
      let va = buf_a[start:start + len]
      let vb = buf_b[start:start + len]

      @simd.set_forced_fallback(false)
      let eq_simd = @simd.eq_ascii_ignore_case(va, vb)
      let sc_simd = @simd.scan_field_value(va)

      @simd.set_forced_fallback(true)
      let eq_scal = @simd.eq_ascii_ignore_case(va, vb)
      let sc_scal = @simd.scan_field_value(va)
      @simd.set_forced_fallback(false)

      assert_true(eq_simd)
      assert_eq(eq_simd, eq_scal)
      assert_eq(sc_simd, { bad_ctl: false, non_ascii: false, })
      assert_eq(sc_simd, sc_scal)
    }

    let arr = FixedArray::make(128, b'v')
    arr[start + 10] = b'\n'
    arr[start + 30] = b'\r'
    arr[start + 31] = b'\n'
    arr[start + 32] = b'\r'
    arr[start + 62] = b'\r'
    arr[start + 63] = b'\n'
    arr[start + 64] = b'\r'
    arr[start + 65] = b'\n'
    let view = Bytes::from_array(arr[:])[start:]

    @simd.set_forced_fallback(false)
    let s_lf = @simd.find_lf(view)
    let s_crlf = @simd.find_crlf(view)
    let s_crlf2 = @simd.find_crlf2(view)

    @simd.set_forced_fallback(true)
    let f_lf = @simd.find_lf(view)
    let f_crlf = @simd.find_crlf(view)
    let f_crlf2 = @simd.find_crlf2(view)
    @simd.set_forced_fallback(false)

    assert_eq(s_lf, Some(10))
    assert_eq(s_lf, f_lf)
    assert_eq(s_crlf, Some(30))
    assert_eq(s_crlf, f_crlf)
    assert_eq(s_crlf2, Some(62))
    assert_eq(s_crlf2, f_crlf2)
  }
}

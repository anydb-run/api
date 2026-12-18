///|
test "state wire round-trip and terminal flag" {
  let all = [
    @wire.State::Ok,
    StreamItem,
    StreamEnd,
    Err,
    Captcha,
    NeedSignin,
    NoPermission,
    RateLimit,
    Timeout,
    MissFunc,
    ArgsInvalid,
    BatchLimit,
    Internal,
    MiddlewareErr,
  ]
  for st in all {
    let b = st.to_byte()
    assert_eq(@wire.State::from_byte(b), Some(st))
    assert_eq(st.is_terminal(), !(st is StreamItem))
  }
  assert_eq(@wire.State::from_byte(b'\x7f'), None)
}

///|
test "frame encode and decode round-trip and errors" {
  let f1 = @wire.Frame(1U, Ok, b"hello")
  let f2 = @wire.Frame(300U, StreamItem, b"")
  let f3 = @wire.Frame(0U, BatchLimit, b"\x01\x02")
  let buf = @buf.ByteBuf()
  f1.encode_into(buf)
  f2.encode_into(buf)
  f3.encode_into(buf)
  let decoded = @wire.decode_frames(buf.to_bytes())
  assert_eq(decoded, [f1, f2, f3])

  // Non-minimal varint (0x80 0x00)
  let bad_varint : Result[Array[@wire.Frame], Error] = Ok(
    @wire.decode_frames(b"\x80\x00\x00\x00"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_varint is Err(@wire.NonMinimalVarint))

  // Unknown state byte (0x7f)
  let bad_state : Result[Array[@wire.Frame], Error] = Ok(
    @wire.decode_frames(b"\x01\x7f\x00"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_state is Err(@wire.BadState(b'\x7f')))

  // Truncated payload
  let trunc : Result[Array[@wire.Frame], Error] = Ok(
    @wire.decode_frames(b"\x01\x00\x05abc"),
  ) catch {
    e => Err(e)
  }
  assert_true(trunc is Err(@wire.Truncated))
}

///|
test "call_li icode round-trip and validation" {
  let batch = @wire.CallLi([1U], ["demo/echo"], [b"\xaa\xbb"], extra_li=[
    CallExtra(CaptchaAnswer, b"ans"),
  ])
  assert_eq(batch.check(), None)
  let raw = batch.icode_encode()
  let restored = @wire.CallLi::icode_decode(raw)
  assert_eq(restored, batch)

  // Empty batch -> ArgsInvalid
  assert_eq(@wire.CallLi([], [], []).check(), Some(ArgsInvalid))
  // Empty uri -> ArgsInvalid
  assert_eq(@wire.CallLi([1U], [""], [b""]).check(), Some(ArgsInvalid))
  // Zero call id -> ArgsInvalid
  assert_eq(@wire.CallLi([0U], ["a/b"], [b""]).check(), Some(ArgsInvalid))
  // Duplicate call id -> ArgsInvalid
  assert_eq(
    @wire.CallLi([1U, 1U], ["a/b", "a/c"], [b"", b""]).check(),
    Some(ArgsInvalid),
  )
  // Duplicate extra kind -> ArgsInvalid
  assert_eq(
    @wire.CallLi([1U], ["a/b"], [b""], extra_li=[
      { kind: b'\x02', data: b"a", },
      { kind: b'\x02', data: b"b", },
    ]).check(),
    Some(ArgsInvalid),
  )
  // Captcha answer shared across multiple calls -> ArgsInvalid
  assert_eq(
    @wire.CallLi([1U, 2U], ["a/b", "a/c"], [b"", b""], extra_li=[
      CallExtra(CaptchaAnswer, b"ans"),
    ]).check(),
    Some(ArgsInvalid),
  )
  // Batch limit exceeded -> BatchLimit
  assert_eq(
    @wire.CallLi([1U, 2U], ["a/b", "a/c"], [b"", b""]).check(batch_limit=1),
    Some(BatchLimit),
  )
  // Arg limit exceeded -> BatchLimit
  assert_eq(
    @wire.CallLi([1U], ["a/b"], [b"12345"]).check(max_arg_len=4),
    Some(BatchLimit),
  )
}

///|
test "frame encode, decode_view, iter_frames_view, and bounds" {
  let f1 = @wire.Frame(1U, Ok, b"hello")
  let f2 = @wire.Frame(300U, StreamItem, b"")
  let buf = @buf.ByteBuf()
  f1.encode_into(buf)
  f2.encode_into(buf)
  let raw = buf.to_bytes()
  assert_eq(f1.encode(), raw[0:8].to_owned())

  let (c1, s1, p1, next1) = @wire.Frame::decode_view(raw, 0)
  assert_eq(c1, 1U)
  assert_eq(s1, Ok)
  assert_eq(p1.to_owned(), b"hello")
  let (d2, next2) = @wire.Frame::decode(raw, next1)
  assert_eq(d2, f2)
  assert_eq(next2, raw.length())

  let seen : Array[(UInt32, @wire.State, Bytes)] = []
  @wire.iter_frames_view(raw, (cid, st, pv) => {
    seen.push((cid, st, pv.to_owned()))
    false
  })
  assert_eq(seen, [(1U, Ok, b"hello")])

  // Negative pos -> Truncated (must not read before slice)
  let sliced = raw[1:]
  let neg_res : Result[(@wire.Frame, Int32), Error] = Ok(
    @wire.Frame::decode(sliced, -1),
  ) catch {
    e => Err(e)
  }
  assert_true(neg_res is Err(@wire.Truncated))

  let neg_view : Result[(UInt32, @wire.State, BytesView, Int32), Error] = Ok(
    @wire.Frame::decode_view(sliced, -1),
  ) catch {
    e => Err(e)
  }
  assert_true(neg_view is Err(@wire.Truncated))

  // plen = 0x7FFF_FFFF (FF FF FF FF 07) must not wrap Int32 to negative
  let max_plen : Result[Array[@wire.Frame], Error] = Ok(
    @wire.decode_frames(b"\x01\x00\xff\xff\xff\xff\x07ab"),
  ) catch {
    e => Err(e)
  }
  assert_true(max_plen is Err(@wire.Truncated))

  // plen = 0x8000_0000 -> Overflow
  let over_plen : Result[Array[@wire.Frame], Error] = Ok(
    @wire.decode_frames(b"\x01\x00\x80\x80\x80\x80\x08ab"),
  ) catch {
    e => Err(e)
  }
  assert_true(over_plen is Err(@wire.Overflow))
}

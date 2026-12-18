///|
test "frame decoder splits across arbitrary chunks" {
  let f1 = @pg_proto.encode_frame(b'Z', b"I")
  let f2 = @pg_proto.encode_frame(b'C', b"SELECT 1\x00")
  let combined = @buffer.Buffer(capacity=f1.length() + f2.length())
  combined.write_bytesview(f1)
  combined.write_bytesview(f2)
  let raw = combined.to_bytes()
  let dec = @pg_proto.Decoder()
  assert_eq(dec.feed(raw[:3]), [])
  assert_eq(dec.pending_length(), 3)
  let got = dec.feed(raw[3:])
  assert_eq(got.length(), 2)
  assert_eq(got[0].tag, b'Z')
  assert_eq(got[0].payload, b"I")
  assert_eq(got[1].tag, b'C')
  assert_eq(@pg_proto.parse_command_complete(got[1].payload), "SELECT 1")
  assert_eq(@pg_proto.affected_rows_from_tag("INSERT 0 5"), 5L)
}

///|
test "scram-sha-256 rfc7677 handshake" {
  // RFC 7677 Section 3 test vector
  let (scram, initial_frame) = @pg_proto.ScramClient::start(
    "pencil",
    nonce="rOprNGfwEbeRWgbNEkqO",
  )
  assert_eq(initial_frame[0], b'p')
  let server_first = "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
  let final_frame = scram.reply(server_first)
  let expected_client_final = "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=qvT2SWdEH5Q06albL+hjSYuUhCG7VndFyzIb7CK4n9k="
  assert_eq(
    final_frame,
    @pg_proto.encode_frame(b'p', @utf8.encode(expected_client_final)),
  )
  assert_true(scram.verify("v=3HO6Qt1M4MKJrmlKaoOqLAI0/0TV0HZe7J9H3MBtSOg="))
  assert_false(scram.verify("v=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))
}

///|
test "md5 password message" {
  let msg = @pg_proto.md5_password_message(
    "secret", "alice", b"\x01\x02\x03\x04",
  )
  assert_eq(msg[0], b'p')
  let body = @utf8.decode_lossy(msg[5:msg.length() - 1])
  assert_true(body.has_prefix("md5"))
  assert_eq(body.length(), 35)
}

///|
test "ToParam, FromSql, bytea, jsonb, and 1D arrays" {
  let p1 : &@pg_proto.ToParam = 42L
  let p2 : &@pg_proto.ToParam = "hello, world"
  let p3 : &@pg_proto.ToParam = b"\xde\xad\xbe\xef"
  let p4 : &@pg_proto.ToParam = (
    [Some("a,b"), None, Some("c\"d")] : Array[String?])
  let params : Array[@pg_proto.Param] = [
    p1.to_param(),
    p2.to_param(),
    p3.to_param(),
    p4.to_param(),
  ]
  assert_eq(params[0].oid(), @pg_proto.OID_INT8)
  assert_eq(params[2].encode_text(), Some(b"\\xdeadbeef"))
  assert_eq(params[3].encode_text(), Some(b"{\"a,b\",NULL,\"c\\\"d\"}"))
  let decoded_bytea = @pg_proto.decode_value(
    b"\\xdeadbeef",
    @pg_proto.OID_BYTEA,
  )
  assert_eq(
    (@pg_proto.FromSql::from_value(decoded_bytea) : Bytes),
    b"\xde\xad\xbe\xef",
  )
  let decoded_arr = @pg_proto.decode_value(
    b"{\"a,b\",NULL,\"c\\\"d\"}",
    @pg_proto.OID_TEXT_ARRAY,
  )
  let strs : Array[String?] = @pg_proto.FromSql::from_value(decoded_arr)
  assert_eq(strs, [Some("a,b"), None, Some("c\"d")])
  let decoded_json = @pg_proto.decode_value(
    b"{\"ok\":true}",
    @pg_proto.OID_JSONB,
  )
  let j : @json.Json = @pg_proto.FromSql::from_value(decoded_json)
  assert_eq(j.stringify(), "{\"ok\":true}")
}

///|
test "sql transaction control guard and 1-RTT prepare+execute" {
  assert_true(@pg_proto.is_tx_control_sql("BEGIN"))
  assert_true(
    @pg_proto.is_tx_control_sql("  -- comment\n ; /* /* nested */ */ commit;"),
  )
  assert_true(@pg_proto.is_tx_control_sql("PREPARE /* c */ TRANSACTION 't1'"))
  assert_false(@pg_proto.is_tx_control_sql("SELECT 1"))
  assert_false(@pg_proto.is_tx_control_sql("PREPARE s1 AS SELECT 1"))
  let wire = @pg_proto.encode_prepare_and_execute("s1", "SELECT $1", [Int8(7L)])
  assert_eq(wire[0], b'P') // Parse
  assert_eq(wire[wire.length() - 5], b'S') // Sync
}

///|
test "cancel_request, copy frames, and binary FLOAT/UUID decoding" {
  let cr = @pg_proto.cancel_request(1234, 5678)
  assert_eq(cr.length(), 16)
  guard cr[:] is [i32be(len), i32be(code), i32be(pid), i32be(secret)] else {
    fail("bad CancelRequest encoding")
  }
  assert_eq((len, code, pid, secret), (16, 80877102, 1234, 5678))

  let copy_in_hdr = @pg_proto.parse_copy_response(
    b"\x00\x00\x02\x00\x00\x00\x01",
  )
  assert_eq(copy_in_hdr, (b'\x00', [0, 1]))
  let cd = @pg_proto.copy_data(b"row1\n")
  assert_eq(cd[0], b'd')
  assert_eq(@pg_proto.copy_done(), b"c\x00\x00\x00\x04")
  assert_eq(@pg_proto.copy_fail("err")[0], b'f')

  // IEEE-754 big-endian float4 (1.5 -> 0x3fc00000) & float8 (2.5 -> 0x4004000000000000)
  let f4 = @pg_proto.decode_value(
    b"\x3f\xc0\x00\x00",
    @pg_proto.OID_FLOAT4,
    format=1,
  )
  assert_true(f4 is Double(1.5))
  let f8 = @pg_proto.decode_value(
    b"\x40\x04\x00\x00\x00\x00\x00\x00",
    @pg_proto.OID_FLOAT8,
    format=1,
  )
  assert_true(f8 is Double(2.5))

  let uuid_bytes = b"\x55\x0e\x84\x00\xe2\x9b\x41\xd4\xa7\x16\x44\x66\x55\x44\x00\x00"
  let uuid = @pg_proto.decode_value(uuid_bytes, @pg_proto.OID_UUID, format=1)
  assert_true(uuid is Uuid("550e8400-e29b-41d4-a716-446655440000"))
}

///|
test "pg_proto round 2 regressions" {
  // E'...' escape strings, identifier '$', and \f/\v whitespace
  assert_true(@pg_proto.is_tx_control_sql("SELECT E'a\\'b'; COMMIT"))
  assert_true(@pg_proto.is_tx_control_sql("SELECT E'\\\\\\''; COMMIT"))
  assert_false(@pg_proto.is_tx_control_sql("SELECT E'a\\'; BEGIN'"))
  assert_true(@pg_proto.is_tx_control_sql("SELECT a$b$c FROM t; COMMIT"))
  assert_true(@pg_proto.is_tx_control_sql("\u{0c}BEGIN"))

  // Param::oid for Timestamp[] and nested [[NULL], [1]]
  assert_eq(
    @pg_proto.Param::Array([Timestamp("2025-01-01T00:00:00Z")]).oid(),
    @pg_proto.OID_TIMESTAMPTZ_ARRAY,
  )
  assert_eq(
    @pg_proto.Param::Array([Array([Null]), Array([Int4(1)])]).oid(),
    @pg_proto.OID_INT4_ARRAY,
  )

  // Unsigned OID binary decoding >= 2^31
  assert_eq(
    @pg_proto.decode_value(b"\x80\x00\x00\x01", @pg_proto.OID_OID, format=1),
    Int(2147483649L),
  )

  // Malformed PostgreSQL array literals rejected
  let bad_trailing : Result[@pg_proto.Value, _] = Ok(
    @pg_proto.decode_value(b"{1,}", @pg_proto.OID_INT4_ARRAY),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_trailing is Err(_))
  let bad_nested : Result[@pg_proto.Value, _] = Ok(
    @pg_proto.decode_value(b"{{1}x}", @pg_proto.OID_INT4_ARRAY),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_nested is Err(_))

  // Lossy Double -> Int rejected by FromSql
  let d = @pg_proto.Value::Double(1.5)
  let bad_i64 : Result[Int64, _] = Ok(@pg_proto.FromSql::from_value(d)) catch {
    e => Err(e)
  }
  assert_true(bad_i64 is Err(_))
  let bad_i32 : Result[Int32, _] = Ok(@pg_proto.FromSql::from_value(d)) catch {
    e => Err(e)
  }
  assert_true(bad_i32 is Err(_))
  let bad_i16 : Result[Int16, _] = Ok(@pg_proto.FromSql::from_value(d)) catch {
    e => Err(e)
  }
  assert_true(bad_i16 is Err(_))

  // SQL tx control guard handles $ identifiers and PREPARE E'...' backslash escapes
  assert_false(@pg_proto.is_tx_control_sql("SELECT end$1, begin$foo"))
  assert_true(@pg_proto.is_tx_control_sql("PREPARE E'foo\\'bar'; BEGIN"))
  assert_true(@pg_proto.is_tx_control_sql("PREPARE TRANSACTION 't1'"))
}

///|
test "BEGIN ATOMIC function bodies are not transaction control" {
  let create_fn =
    #|CREATE FUNCTION f() RETURNS int LANGUAGE sql
    #|BEGIN ATOMIC
    #|  SELECT 1;
    #|  SELECT 2;
    #|END
  assert_false(@pg_proto.is_tx_control_sql(create_fn))
  assert_false(@pg_proto.is_tx_control_sql(create_fn + ";"))
  assert_false(
    @pg_proto.is_tx_control_sql(
      "CREATE PROCEDURE p() LANGUAGE sql begin atomic end",
    ),
  )
  assert_false(
    @pg_proto.is_tx_control_sql(
      "CREATE FUNCTION g() RETURNS int LANGUAGE sql BEGIN ATOMIC SELECT CASE WHEN true THEN 1 END; END",
    ),
  )
  // Statements after the function body are still checked.
  assert_true(@pg_proto.is_tx_control_sql(create_fn + "; COMMIT"))
  assert_true(@pg_proto.is_tx_control_sql(create_fn + "; END"))
  assert_false(@pg_proto.is_tx_control_sql("SELECT 'begin atomic'; SELECT 1"))
  assert_true(@pg_proto.is_tx_control_sql("SELECT 'begin atomic'; END"))
}

///|
test "Text params use unspecified OID; arrays keep their OID" {
  assert_eq(@pg_proto.Param::Text("x").oid(), 0)
  assert_eq(@pg_proto.Param::Array([Text("x")]).oid(), @pg_proto.OID_TEXT_ARRAY)
  assert_eq(@pg_proto.Param::Json("{}").oid(), @pg_proto.OID_JSONB)
}

///|
test "parameter count above 32767 encodes as uint16; above 65535 is rejected" {
  let many : Array[@pg_proto.Param] = Array::make(40000, Int4(1))
  let wire = @pg_proto.encode_prepare_and_execute("s1", "SELECT 1", many)
  // Parse: tag(1) + len(4) + "s1\0"(3) + "SELECT 1\0"(9) then the uint16 count
  guard wire[17:] is [u16be(count), ..] else { fail("short Parse frame") }
  assert_eq(count, 40000U)
  let too_many : Array[@pg_proto.Param] = Array::make(
    @pg_proto.MAX_PARAMS + 1,
    Null,
  )
  let res : Result[Bytes, _] = Ok(
    @pg_proto.encode_prepare_and_execute("s1", "SELECT 1", too_many),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(ProtoError("too many parameters")))
}

///|
test "binary result encoding and text/binary decoding parity" {
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_BOOL))
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_INT8))
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_FLOAT8))
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_BYTEA))
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_UUID))
  assert_true(@pg_proto.supports_binary_result(@pg_proto.OID_JSONB))
  assert_false(@pg_proto.supports_binary_result(@pg_proto.OID_TEXT))
  assert_false(@pg_proto.supports_binary_result(@pg_proto.OID_TIMESTAMPTZ))

  // Wire check for per-column result format codes [1, 0] in Bind
  let wire = @buf.ByteBuf(capacity=64)
  @pg_proto.write_execute_prepared_into(wire, "s1", [], result_formats=[1, 0])
  let bytes = wire.to_bytes()
  // B(1) + len(4) + ""(1) + "s1\0"(3) + pfmt_cnt=0(2) + pval_cnt=0(2) = offset 13
  assert_eq(bytes[0], b'B')
  guard bytes[13:19] is [u16be(2U), u16be(1U), u16be(0U)] else {
    fail("expected [2, 1, 0] result format codes in Bind")
  }

  // Binary decode matches text decode across supported OIDs
  assert_eq(
    @pg_proto.decode_value(b"\x01", @pg_proto.OID_BOOL, format=1),
    @pg_proto.decode_value(b"t", @pg_proto.OID_BOOL, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(b"\xff\xfb", @pg_proto.OID_INT2, format=1),
    @pg_proto.decode_value(b"-5", @pg_proto.OID_INT2, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(b"\x00\x01\x00\x00", @pg_proto.OID_INT4, format=1),
    @pg_proto.decode_value(b"65536", @pg_proto.OID_INT4, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(
      b"\x80\x00\x00\x00\x00\x00\x00\x00",
      @pg_proto.OID_INT8,
      format=1,
    ),
    @pg_proto.decode_value(
      b"-9223372036854775808",
      @pg_proto.OID_INT8,
      format=0,
    ),
  )
  assert_eq(
    @pg_proto.decode_value(b"\x00\x00\x00\x19", @pg_proto.OID_OID, format=1),
    @pg_proto.decode_value(b"25", @pg_proto.OID_OID, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(b"\x3f\xc0\x00\x00", @pg_proto.OID_FLOAT4, format=1),
    @pg_proto.decode_value(b"1.5", @pg_proto.OID_FLOAT4, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(
      b"\x40\x09\x21\xfb\x54\x44\x2d\x18",
      @pg_proto.OID_FLOAT8,
      format=1,
    ),
    @pg_proto.decode_value(b"3.141592653589793", @pg_proto.OID_FLOAT8, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(b"\x00\xff\xab", @pg_proto.OID_BYTEA, format=1),
    @pg_proto.decode_value(b"\\x00ffab", @pg_proto.OID_BYTEA, format=0),
  )
  assert_eq(
    @pg_proto.decode_value(
      b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10",
      @pg_proto.OID_UUID,
      format=1,
    ),
    @pg_proto.decode_value(
      b"01020304-0506-0708-090a-0b0c0d0e0f10",
      @pg_proto.OID_UUID,
      format=0,
    ),
  )
  assert_eq(
    @pg_proto.decode_value(b"\x01{\"a\":1}", @pg_proto.OID_JSONB, format=1),
    @pg_proto.decode_value(b"{\"a\":1}", @pg_proto.OID_JSONB, format=0),
  )
}

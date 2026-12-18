///|
test "md5 rfc1321 vectors" {
  assert_eq(@crypto.md5_hex(b""), "d41d8cd98f00b204e9800998ecf8427e")
  assert_eq(@crypto.md5_hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72")
  assert_eq(
    @crypto.md5_hex(b"message digest"),
    "f96b697d7cb7938d525a2f31aaf161d0",
  )
}

///|
test "sha256 fips180-4 vectors" {
  assert_eq(
    @crypto.sha256_hex(b""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    @crypto.sha256_hex(b"abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
}

///|
test "sha1 fips180-4 vectors" {
  assert_eq(@crypto.sha1_hex(b""), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
  assert_eq(
    @crypto.sha1_hex(b"abc"),
    "a9993e364706816aba3e25717850c26c9cd0d89d",
  )
  assert_eq(
    @crypto.sha1_hex(
      b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
    ),
    "84983e441c3bd26ebaae4aa1f95129e5e54670f1",
  )
}

///|
test "hmac_sha256 rfc4231 vector 1" {
  let key = Bytes::make(20, b'\x0b')
  let data = b"Hi There"
  assert_eq(
    @crypto.hex_encode(@crypto.hmac_sha256(key, data)),
    "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
  )
}

///|
test "pbkdf2_hmac_sha256 rfc7677 scram vector" {
  // RFC 7677: password = "pencil", salt = base64("W22ZaJ0SNY7soEsUEjb6gQ=="), iter = 4096
  let salt = @crypto.base64_decode("W22ZaJ0SNY7soEsUEjb6gQ==")
  let salted = @crypto.pbkdf2_hmac_sha256(b"pencil", salt, 4096)
  assert_eq(
    @crypto.base64_encode(salted),
    "xKSVEDI6tPlSysH6mUQZOeeOp01r6B3fcJbodRPcYV0=",
  )
}

///|
test "constant_time_eq and random" {
  assert_true(@crypto.constant_time_eq(b"hello", b"hello"))
  assert_false(@crypto.constant_time_eq(b"hello", b"hellp"))
  assert_false(@crypto.constant_time_eq(b"hello", b"hell"))
  let r1 = @crypto.random_bytes(16)
  let r2 = @crypto.random_bytes(16)
  assert_eq(r1.length(), 16)
  assert_eq(r2.length(), 16)
  assert_false(r1 == r2)
}

///|
test "hex_decode roundtrip and validation" {
  assert_eq(@crypto.hex_decode(""), b"")
  assert_eq(@crypto.hex_decode("000fA1ff"), b"\x00\x0f\xa1\xff")
  let raw = b"\x01\x23\x45\x67\x89\xab\xcd\xef"
  assert_eq(@crypto.hex_decode(@crypto.hex_encode(raw)), raw)
  for bad in ["a", "abc", "zz", "0g", "中文"] {
    let err : @crypto.CryptoError? = try {
      ignore(@crypto.hex_decode(bad))
      None
    } catch {
      e => Some(e)
    }
    assert_true(err is Some(InvalidHex(_)))
  }
}

///|
test "base64url encode and strict decode" {
  assert_eq(@crypto.base64url_encode(b""), "")
  assert_eq(@crypto.base64url_decode(""), b"")
  for
    sample in [
      b"\x00", b"\xfb\xff", b"\xfb\xff\xbf", b"\x01\x02\x03\x04\x05\x06\x07\x08\x09\x0a\x0b\x0c\x0d\x0e\x0f\x10",
      b"hello-world-12345",
    ] {
    let enc = @crypto.base64url_encode(sample)
    assert_false(enc.contains("+"))
    assert_false(enc.contains("/"))
    assert_false(enc.contains("="))
    assert_eq(@crypto.base64url_decode(enc), sample)
  }
  assert_eq(@crypto.base64url_encode(b"\xfb\xff\xbf"), "-_-_")
  assert_eq(@crypto.base64url_decode("AAA"), b"\x00\x00")
  for bad in ["A", "AB==", "AA+A", "AA/A", "AB", "AAB", "AAA="] {
    let err : @crypto.CryptoError? = try {
      ignore(@crypto.base64url_decode(bad))
      None
    } catch {
      e => Some(e)
    }
    assert_true(err is Some(InvalidBase64(_)))
  }
}

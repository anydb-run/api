///|
/// PostgreSQL authentication message builders & SCRAM-SHA-256 adapter backed by `@scram`.

///|
const SCRAM_MECHANISM : String = "SCRAM-SHA-256"

///|
/// Encode a cleartext `PasswordMessage` (`'p'`) frontend frame.
pub fn password_message(password : String) -> Bytes {
  let out = @buf.ByteBuf(capacity=password.length() + 6)
  let len_off = begin_frame(out, b'p')
  write_cstring_into(out, password)
  end_frame(out, len_off)
  out.to_bytes()
}

///|
/// Encode an MD5-hashed `PasswordMessage` (`'p'`) using the 4-byte server `salt`.
pub fn md5_password_message(
  password : String,
  user : String,
  salt : BytesView,
) -> Bytes {
  let inner = @crypto.md5_hex(@utf8.encode(password + user))
  let buf = @buf.ByteBuf(capacity=inner.length() + salt.length())
  buf.write_string_utf8(inner)
  buf.write_bytesview(salt)
  let outer = @crypto.md5_hex(buf.view())
  let out = @buf.ByteBuf(capacity=9 + outer.length())
  let len_off = begin_frame(out, b'p')
  out.write_string_utf8("md5")
  write_cstring_into(out, outer)
  end_frame(out, len_off)
  out.to_bytes()
}

///|
fn sasl_initial_response(client_first : String) -> Bytes {
  let out = @buf.ByteBuf(
    capacity=SCRAM_MECHANISM.length() + 12 + client_first.length(),
  )
  let len_off = begin_frame(out, b'p')
  write_cstring_into(out, SCRAM_MECHANISM)
  let payload_len_off = out.length()
  out.write_uint32_be(0U)
  let start = out.length()
  out.write_string_utf8(client_first)
  out.patch_uint32_be(
    payload_len_off,
    (out.length() - start).reinterpret_as_uint(),
  )
  end_frame(out, len_off)
  out.to_bytes()
}

///|
fn sasl_final_response(client_final : String) -> Bytes {
  let out = @buf.ByteBuf(capacity=client_final.length() + 8)
  let len_off = begin_frame(out, b'p')
  out.write_string_utf8(client_final)
  end_frame(out, len_off)
  out.to_bytes()
}

///|
/// Stateful SCRAM-SHA-256 client handshake state machine.
pub struct ScramClient {
  priv wait_first : @scram.WaitServerFirst
  priv mut wait_final : @scram.WaitServerFinal?
}

///|
/// Start a SCRAM-SHA-256 authentication exchange with an optional deterministic `nonce`.
pub fn ScramClient::start(
  password : String,
  nonce? : String,
) -> (ScramClient, Bytes) {
  let (wait_first, client_first) = @scram.start(password, nonce?)
  ({ wait_first, wait_final: None, }, sasl_initial_response(client_first))
}

///|
/// Process the server-first SCRAM challenge and return the client-final `SASLResponse` frame.
pub fn ScramClient::reply(
  self : ScramClient,
  server_first : String,
  cache? : @scram.SaltedCache,
) -> Bytes raise ProtoError {
  let (wait_final, client_final) = self.wait_first.step(server_first, cache?) catch {
    err => raise ProtoError(err.message())
  }
  self.wait_final = Some(wait_final)
  sasl_final_response(client_final)
}

///|
/// Verify the server-final SCRAM signature (`v=...`) against the expected server signature.
pub fn ScramClient::verify(
  self : ScramClient,
  server_final : String,
) -> Bool raise ProtoError {
  guard self.wait_final is Some(wf) else {
    raise ProtoError("SCRAM verify called before reply")
  }
  wf.verify(server_final) catch {
    err => raise ProtoError(err.message())
  }
}

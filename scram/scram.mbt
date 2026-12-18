///|
/// RFC 5802 / RFC 7677 pure MoonBit SCRAM-SHA-256 typestate handshake
/// with optional LRU PBKDF2 salted-password cache.

///|
/// Errors raised during SCRAM-SHA-256 authentication.
#derive(Eq, Debug)
pub suberror ScramError {
  InvalidMessage(String)
  InvalidNonce(String)
  InvalidIterations(Int32)
  InvalidBase64(String)
  ServerError(String)
}

///|
/// Format the error as a human-readable message.
pub fn ScramError::message(self : ScramError) -> String {
  match self {
    InvalidMessage(msg) | InvalidBase64(msg) | ServerError(msg) => msg
    InvalidNonce(msg) => msg
    InvalidIterations(iter) => "invalid SCRAM iteration count: \{iter}"
  }
}

///|
#derive(Eq, Hash)
priv struct SaltedKey {
  password : String
  salt : String
  iterations : Int32
}

///|
/// Bounded LRU cache of PBKDF2-HMAC-SHA256 salted passwords keyed by `(password, salt, iterations)`.
/// Dramatically reduces CPU cost on frequent reconnects (e.g., serverless / Cloudflare Workers).
pub struct SaltedCache {
  priv lru : @lru.Lru[SaltedKey, Bytes]
}

///|
/// Create a `SaltedCache` with the given maximum entry `capacity`.
pub fn SaltedCache::SaltedCache(capacity~ : Int32 = 32) -> SaltedCache {
  { lru: Lru(capacity), }
}

///|
/// Return the number of cached salted passwords.
pub fn SaltedCache::length(self : SaltedCache) -> Int32 {
  self.lru.length()
}

///|
/// Remove all entries from the salted-password cache.
pub fn SaltedCache::clear(self : SaltedCache) -> Unit {
  self.lru.clear()
}

///|
/// Escape `=` and `,` in a SASL username per RFC 5802 (`=3D`, `=2C`).
pub fn sasl_escape(username : String) -> String {
  if !(username.find("=") is Some(_)) && !(username.find(",") is Some(_)) {
    return username
  }
  let sb = StringBuilder(capacity=username.length() + 4)
  for ch in username {
    match ch {
      '=' => sb.write_string("=3D")
      ',' => sb.write_string("=2C")
      _ => sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
/// Typestate awaiting the SCRAM `server-first-message`.
pub struct WaitServerFirst {
  priv password : String
  priv nonce : String
  priv client_first_bare : String
}

///|
/// Typestate awaiting the SCRAM `server-final-message`.
pub struct WaitServerFinal {
  priv expected_server_signature : Bytes
}

///|
priv struct ServerFirstAttrs {
  nonce : String
  salt : String
  iterations : Int32
}

///|
fn parse_server_first(msg : String) -> ServerFirstAttrs raise ScramError {
  let mut nonce : String? = None
  let mut salt : String? = None
  let mut iterations : Int32? = None
  for part in msg.split(",") {
    if part.strip_prefix("r=") is Some(v) {
      if nonce is Some(_) {
        raise InvalidMessage("duplicate SCRAM r= attribute")
      }
      nonce = Some(v.to_owned())
    } else if part.strip_prefix("s=") is Some(v) {
      if salt is Some(_) {
        raise InvalidMessage("duplicate SCRAM s= attribute")
      }
      if v.is_empty() {
        raise InvalidMessage("empty SCRAM salt")
      }
      salt = Some(v.to_owned())
    } else if part.strip_prefix("i=") is Some(v) {
      if iterations is Some(_) {
        raise InvalidMessage("duplicate SCRAM i= attribute")
      }
      iterations = Some(
        @string.parse_int(v) catch {
          _ => raise InvalidMessage("invalid SCRAM iteration count")
        },
      )
    } else if part.strip_prefix("m=") is Some(_) {
      raise InvalidMessage("unsupported SCRAM mandatory extension")
    }
  }
  guard (nonce, salt, iterations) is (Some(n), Some(s), Some(i)) else {
    raise InvalidMessage("incomplete SCRAM server-first message")
  }
  { nonce: n, salt: s, iterations: i, }
}

///|
fn xor_bytes(a : Bytes, b : Bytes) -> Bytes {
  Bytes::makei(a.length(), i => (a[i].to_int() ^ b[i].to_int()).to_byte())
}

///|
/// Initiate a SCRAM-SHA-256 handshake and return `(WaitServerFirst, client_first_message)`.
pub fn start(
  password : String,
  username~ : String = "",
  nonce? : String,
) -> (WaitServerFirst, String) {
  let n = match nonce {
    Some(v) => {
      if v.is_empty() || v.contains(",") {
        abort("SCRAM nonce must be non-empty and free of ','")
      }
      v
    }
    None => @crypto.base64_encode(@crypto.random_bytes(18))
  }
  let user_part = if username == "" { "" } else { sasl_escape(username) }
  let client_first_bare = "n=" + user_part + ",r=" + n
  ({ password, nonce: n, client_first_bare, }, "n,," + client_first_bare)
}

///|
/// Process `server_first` and return `(WaitServerFinal, client_final_message)`.
pub fn WaitServerFirst::step(
  self : WaitServerFirst,
  server_first : String,
  max_iterations~ : Int32 = 100000,
  cache? : SaltedCache,
) -> (WaitServerFinal, String) raise ScramError {
  let attrs = parse_server_first(server_first)
  if !attrs.nonce.has_prefix(self.nonce) ||
    attrs.nonce.length() <= self.nonce.length() {
    raise InvalidNonce("invalid SCRAM server nonce")
  }
  if attrs.iterations <= 0 || attrs.iterations > max_iterations {
    raise InvalidIterations(attrs.iterations)
  }
  let derive_salted = fn() -> Bytes raise ScramError {
    let salt = @crypto.base64_decode(attrs.salt) catch {
      InvalidBase64(msg) | InvalidHex(msg) => raise InvalidBase64(msg)
    }
    @crypto.pbkdf2_hmac_sha256(
      @utf8.encode(self.password),
      salt,
      attrs.iterations,
    )
  }
  let salted = match cache {
    Some(c) => {
      let cache_key : SaltedKey = {
        password: self.password,
        salt: attrs.salt,
        iterations: attrs.iterations,
      }
      match c.lru.get(cache_key) {
        Some(v) => v
        None => {
          let derived = derive_salted()
          ignore(c.lru.put(cache_key, derived))
          derived
        }
      }
    }
    None => derive_salted()
  }
  let client_key = @crypto.hmac_sha256(salted, b"Client Key")
  let stored_key = @crypto.sha256(client_key)
  let client_final_without_proof = "c=biws,r=" + attrs.nonce
  let auth_message = self.client_first_bare +
    "," +
    server_first +
    "," +
    client_final_without_proof
  let auth_bytes = @utf8.encode(auth_message)
  let client_signature = @crypto.hmac_sha256(stored_key, auth_bytes)
  let proof = xor_bytes(client_key, client_signature)
  let server_key = @crypto.hmac_sha256(salted, b"Server Key")
  let expected = @crypto.hmac_sha256(server_key, auth_bytes)
  let client_final = client_final_without_proof +
    ",p=" +
    @crypto.base64_encode(proof)
  ({ expected_server_signature: expected, }, client_final)
}

///|
/// Verify the server signature in `server_final` using constant-time comparison.
pub fn WaitServerFinal::verify(
  self : WaitServerFinal,
  server_final : String,
) -> Bool raise ScramError {
  let mut verifier : String? = None
  for part in server_final.split(",") {
    if part.strip_prefix("v=") is Some(v) {
      verifier = Some(v.to_owned())
    } else if part.strip_prefix("e=") is Some(err) {
      raise ServerError("SCRAM server error: \{err}")
    } else if part.strip_prefix("m=") is Some(_) {
      raise InvalidMessage("unsupported SCRAM mandatory extension")
    }
  }
  match verifier {
    Some(v) => {
      let actual = @crypto.base64_decode(v) catch {
        InvalidBase64(msg) | InvalidHex(msg) => raise InvalidBase64(msg)
      }
      @crypto.constant_time_eq(self.expected_server_signature, actual)
    }
    None => false
  }
}

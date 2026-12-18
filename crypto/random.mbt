///|
priv struct RandomHook {
  mut hook : ((Int32) -> Bytes)?
}

///|
let random_hook : RandomHook = { hook: None, }

///|
/// Register a custom CSPRNG source (e.g. WebCrypto on wasm-gc).
pub fn set_random_hook(f : (Int32) -> Bytes) -> Unit {
  random_hook.hook = Some(f)
}

///|
/// Return whether a cryptographic RNG is available (OS CSPRNG on native or registered `set_random_hook`).
pub fn has_csprng() -> Bool {
  random_hook.hook is Some(_) || @sysrand.is_csprng()
}

///|
/// Return `len` random bytes using the registered hook or platform default.
pub fn random_bytes(len : Int32) -> Bytes {
  if len <= 0 {
    return b""
  }
  match random_hook.hook {
    Some(f) => {
      let out = f(len)
      if out.length() != len {
        abort("random_hook returned \{out.length()} bytes, expected \{len}")
      }
      out
    }
    None => @sysrand.random_bytes(len)
  }
}

///|
/// Allowed origin policy for the `Cors` middleware.
#derive(Eq, Debug)
pub(all) enum CorsOrigin {
  Any
  Fixed(Array[String])
}

///|
/// Cross-Origin Resource Sharing (`Cors`) middleware handling preflight `OPTIONS`
/// requests and injecting `Access-Control-Allow-*` response headers.
pub struct Cors {
  priv origin : CorsOrigin
  priv credential : Bool
  priv methods : String
  priv headers : String
  priv max_age_str : String
}

///|
/// Create a `Cors` layer with permissive defaults (`CorsOrigin::Any`, credentials disabled).
pub fn Cors::Cors() -> Cors {
  {
    origin: Any,
    credential: false,
    methods: "GET, POST, PUT, DELETE, OPTIONS",
    headers: "Content-Type, Accept-Language",
    max_age_str: "86400",
  }
}

///|
/// Configure allowed origins.
pub fn Cors::with_origin(self : Cors, origin : CorsOrigin) -> Cors {
  { ..self, origin, }
}

///|
/// Enable or disable `Access-Control-Allow-Credentials: true`.
pub fn Cors::with_credential(self : Cors, credential : Bool) -> Cors {
  { ..self, credential, }
}

///|
/// Override `Access-Control-Allow-Methods`.
pub fn Cors::with_methods(self : Cors, methods : String) -> Cors {
  { ..self, methods, }
}

///|
/// Override `Access-Control-Allow-Headers`.
pub fn Cors::with_headers(self : Cors, headers : String) -> Cors {
  { ..self, headers, }
}

///|
/// Override `Access-Control-Max-Age` in seconds.
pub fn Cors::with_max_age(self : Cors, max_age : Int32) -> Cors {
  { ..self, max_age_str: max_age.to_string(), }
}

///|
fn Cors::allow_origin(self : Cors, req_origin : String?) -> String? {
  match self.origin {
    Any =>
      if self.credential {
        match req_origin {
          Some(o) if o != "" => Some(o)
          _ => None
        }
      } else {
        Some("*")
      }
    Fixed(list) =>
      match req_origin {
        Some(o) if list.contains(o) => Some(o)
        _ => None
      }
  }
}

///|
fn has_vary_token(raw : StringView) -> Bool {
  let len = raw.length()
  let mut pos = 0
  while pos < len {
    let mut comma = pos
    while comma < len && raw.unsafe_get(comma) != ',' {
      comma += 1
    }
    let mut s = pos
    let mut e = comma
    while s < e {
      let c = raw.unsafe_get(s)
      if c == ' ' || c == '\t' {
        s += 1
      } else {
        break
      }
    }
    while e > s {
      let c = raw.unsafe_get(e - 1)
      if c == ' ' || c == '\t' {
        e -= 1
      } else {
        break
      }
    }
    let tok = raw[s:e]
    if @base.ascii_eq_ignore_case(tok, "origin") || tok == "*" {
      return true
    }
    pos = comma + 1
  }
  false
}

///|
fn apply_vary_origin(cors : Cors, headers : @base.Headers) -> Unit {
  if !(cors.origin is Fixed(_) || cors.credential) {
    return
  }
  if headers.any("vary", v => has_vary_token(v)) {
    return
  }
  headers.append("Vary", "Origin")
}

///|
fn apply_cors_headers(
  cors : Cors,
  allow_val : String?,
  headers : @base.Headers,
) -> Unit {
  apply_vary_origin(cors, headers)
  match allow_val {
    Some(origin_val) => {
      headers.set("Access-Control-Allow-Origin", origin_val)
      if cors.credential {
        headers.set("Access-Control-Allow-Credentials", "true")
      }
    }
    None => ()
  }
}

///|
pub impl @srv.Layer for Cors with fn wrap(self, next) {
  @srv.FnService((req, sink) => {
    let origin_hdr = req.headers.get("origin")
    let allow_val = self.allow_origin(origin_hdr)
    if req.meth is @base.Options && origin_hdr is Some(_) {
      let h = @base.Headers()
      apply_cors_headers(self, allow_val, h)
      if allow_val is Some(_) {
        h.set("Access-Control-Allow-Methods", self.methods)
        h.set("Access-Control-Allow-Headers", self.headers)
        h.set("Access-Control-Max-Age", self.max_age_str)
      }
      @srv.send_empty(sink, @base.STATUS_NO_CONTENT, headers=h) catch {
        _ => ()
      }
      return
    }
    if allow_val is None && !(self.origin is Fixed(_) || self.credential) {
      next.handle(req, sink)
    } else {
      let wrapped = @srv.HeadHookSink(sink, (_, headers) => {
        apply_cors_headers(self, allow_val, headers)
      })
      next.handle(req, wrapped)
    }
  })
}

///|
pub extend Cors with @srv.Layer::{wrap}

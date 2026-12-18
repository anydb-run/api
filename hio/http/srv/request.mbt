///|
/// Incoming HTTP request passed through `Layer` middleware and `Service` handlers.
pub(all) struct Request {
  meth : @base.Method
  path : String
  query : String
  host : String
  headers : @base.Headers
  peer_ip : String
  body : &BodyReader
  attrs : @base.AttrMap
  env : (String) -> String?
}

///|
/// Construct a `Request` with optional `query`, `host`, `headers`, `peer_ip`, `body`, and `env`.
pub fn Request::Request(
  meth : @base.Method,
  path : String,
  query~ : String = "",
  host~ : String = "",
  headers~ : @base.Headers = @base.Headers(),
  peer_ip~ : String = "",
  body~ : &BodyReader = BytesBody(b""),
  env~ : (String) -> String? = _ => None,
) -> Request {
  {
    meth,
    path,
    query,
    host,
    headers,
    peer_ip,
    body,
    attrs: @base.AttrMap(),
    env,
  }
}

///|
/// Return a shallow copy of this request with `body` replaced (preserving `attrs` and `headers`).
pub fn Request::with_body(self : Request, body : &BodyReader) -> Request {
  {
    meth: self.meth,
    path: self.path,
    query: self.query,
    host: self.host,
    headers: self.headers,
    peer_ip: self.peer_ip,
    body,
    attrs: self.attrs,
    env: self.env,
  }
}

///|
/// Look up a runtime environment variable associated with this request.
pub fn Request::env_get(self : Request, key : String) -> String? {
  (self.env)(key)
}

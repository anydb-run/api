///|
/// Query one row containing the PEM chain and key. With SNI the first
/// parameter is the normalized DNS name, followed by any fixed parameters.
/// The TLS store compares both PEM fields with the last successful load.
/// The loader keeps no extra copy of a private key between queries.
pub struct Loader {
  priv query : async (Array[&@pg_proto.ToParam]) -> @pg.Row?
  priv params : Array[&@pg_proto.ToParam]
}

///|
/// Open a connection for the duration of each load.
pub fn Loader::new(
  cfg : @pg.Config,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> Loader {
  {
    params,
    query: args => {
      @pg.with_client(cfg, client => client.query_one(sql, params=args))
    },
  }
}

///|
/// Reuse a worker-local pool owned and closed by the application.
pub fn Loader::pooled(
  pool : @pg.Pool,
  sql : String,
  params~ : Array[&@pg_proto.ToParam] = [],
) -> Loader {
  { params, query: args => pool.query_one(sql, params=args), }
}

///|
pub impl @tls.CertLoader for Loader with fn load(self, host, _) {
  let args : Array[&@pg_proto.ToParam] = if host == "" {
    self.params
  } else {
    [host, ..self.params]
  }
  guard (self.query)(args) is Some(row) else { return None }
  Some(@tls.CertBundle::pem(row.decode(0), row.decode(1)))
}

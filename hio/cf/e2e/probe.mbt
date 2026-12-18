///|
/// Cloudflare Workers (`wasm-gc`) E2E probe module verifying non-JSPI
/// `@pg.PeerClient`, `@vk.PeerClient`, binary Valkey commands, `@exec.all`, `@exec.race`,
/// and `@exec.with_timeout_opt` under real `workerd` (`cloudflare:sockets`).

///|
fn init {
  @cf_sock.init_cf_sockets()
}

///|
/// Dispatch host callback events from the Cloudflare Worker JS shim to `@cf.on_event`.
#export_name("cf_on")
pub fn cf_on(kind : Int32, id : Int32, iv : Int32, sv : String) -> Unit {
  @cf.on_event(kind, id, iv, sv)
}

///|
fn parse_peers(arr : Json) -> Array[@peer.Peer] {
  let peers : Array[@peer.Peer] = []
  guard arr is Array(items) else { return peers }
  for item in items {
    match item {
      { "host": String(host), "port": Number(port, ..), .. } =>
        peers.push(Peer(host, port.to_int()))
      _ => ()
    }
  }
  peers
}

///|
fn json_str(obj : Json, key : String, default : String) -> String {
  match obj {
    Object(map) =>
      match map.get(key) {
        Some(String(s)) => s
        _ => default
      }
    _ => default
  }
}

///|
fn json_opt_str(obj : Json, key : String) -> String? {
  match obj {
    Object(map) =>
      match map.get(key) {
        Some(String(s)) if s != "" => Some(s)
        _ => None
      }
    _ => None
  }
}

///|
fn json_int(obj : Json, key : String, default : Int32) -> Int32 {
  match obj {
    Object(map) =>
      match map.get(key) {
        Some(Number(n, ..)) => n.to_int()
        _ => default
      }
    _ => default
  }
}

///|
fn parse_tls(raw : String) -> @trait.TlsMode {
  match raw.to_lower() {
    "direct" | "on" | "true" | "1" => On
    "starttls" | "require" | "prefer" => StartTls
    _ => Off
  }
}

///|
/// Start the Cloudflare Workers probe task with `config_json` and reply for `req_id`.
#export_name("start_probe")
pub fn start_probe(req_id : Int32, config_json : String) -> Unit {
  @cf.run_worker_task(req_id, () => {
    let cfg = @json.parse(config_json)
    let pg_peers = match cfg {
      Object(m) => parse_peers(m.get("pg_peers").unwrap_or(Json::null()))
      _ => []
    }
    let vk_peers = match cfg {
      Object(m) => parse_peers(m.get("vk_peers").unwrap_or(Json::null()))
      _ => []
    }
    let hedge_ms = json_int(cfg, "hedge_ms", 40)
    let pg_db = json_str(cfg, "pg_db", "demo")
    let pg_user = json_opt_str(cfg, "pg_user")
    let pg_pass = json_opt_str(cfg, "pg_pass")
    let pg_tls = parse_tls(json_str(cfg, "pg_tls", "off"))
    let vk_user = json_opt_str(cfg, "vk_user")
    let vk_pass = json_opt_str(cfg, "vk_pass")
    let vk_tls = parse_tls(json_str(cfg, "vk_tls", "off"))
    let pg_res : Ref[Json] = { val: Json::null(), }
    let vk_res : Ref[Json] = { val: Json::null(), }
    let rt_res : Ref[Json] = { val: Json::null(), }

    let _ = @exec.all([
      () => {
        if pg_peers.length() > 0 {
          let client = @pg.PeerClient::connect(
            PeerConfig(
              pg_peers,
              node=Config(
                "",
                database=pg_db,
                username=pg_user,
                password=pg_pass,
                tls=pg_tls,
                connect_timeout_ms=3000,
                query_timeout_ms=3000,
              ),
              hedge_ms~,
            ),
          )
          defer client.close()
          let active = client.active_peer()
          let q_res = @exec.all([
            () => client.read_only().query_scalar("SELECT version()"),
            () => {
              client.read_only().query_scalar("SELECT $1::text", params=["42"])
            },
          ])
          let peer_host = match active {
            Some(p) => "\{p.host}:\{p.port}"
            None => ""
          }
          pg_res.val = {
            "peer": Json::string(peer_host),
            "version": Json::string(q_res[0].unwrap_or("")),
            "param": Json::string(q_res[1].unwrap_or("")),
          }
        }
      },
      () => {
        if vk_peers.length() > 0 {
          let client = @vk.PeerClient::connect(
            PeerConfig(
              vk_peers,
              node=Config(
                "",
                username=vk_user,
                password=vk_pass,
                tls=vk_tls,
                connect_timeout_ms=3000,
                cmd_timeout_ms=3000,
              ),
              hedge_ms~,
            ),
          )
          defer client.close()
          let active = client.active_peer()
          let _ = @vk.set_ok(client, "cf_key", "cf_val")
          let _ = @vk.set_ok(client, b"cf:bin\x00", b"\x00\xfe\xff")
          let (pong, val, bin_val) : (String, String?, Bytes?) = @exec.join3(
            () => @vk.ping(client),
            () => @vk.get(client, "cf_key"),
            () => @vk.get(client, b"cf:bin\x00"),
          )
          let cnt = @vk.incr(client, "cf_cnt")
          let peer_host = match active {
            Some(p) => "\{p.host}:\{p.port}"
            None => ""
          }
          vk_res.val = {
            "peer": Json::string(peer_host),
            "ping": Json::string(pong),
            "val": Json::string(val.unwrap_or("")),
            "bin_ok": Json::boolean(bin_val == Some(b"\x00\xfe\xff")),
            "cnt": Json::number(cnt.to_double()),
          }
        }
      },
      () => {
        let race_winner = @exec.race([
          () => {
            @exec.sleep(150)
            "slow"
          },
          () => {
            @exec.sleep(5)
            "fast"
          },
        ])
        let timed = @exec.with_timeout_opt(10, () => {
          @exec.sleep(150)
          1
        })
        rt_res.val = {
          "race": Json::string(race_winner),
          "timeout_none": Json::boolean(timed is None),
        }
      },
    ])

    let result : Json = {
      "ok": Json::boolean(true),
      "runtime": Json::string("workerd-non-jspi"),
      "postgres": pg_res.val,
      "valkey": vk_res.val,
      "rt": rt_res.val,
    }
    result.stringify()
  })
}

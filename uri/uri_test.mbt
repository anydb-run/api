///|
test "HostPort::parse IPv4, hostname, IPv6, and validation" {
  assert_eq(@uri.HostPort::parse("db.internal"), {
    host: "db.internal",
    port: None,
  })
  assert_eq(@uri.HostPort::parse("10.0.0.1:5433", default_port=5432), {
    host: "10.0.0.1",
    port: Some(5433),
  })
  assert_eq(@uri.HostPort::parse("[::1]:6380", default_port=6379), {
    host: "::1",
    port: Some(6380),
  })
  assert_eq(@uri.HostPort::parse(" [2001:db8::1] ", default_port=5432), {
    host: "2001:db8::1",
    port: Some(5432),
  })
  assert_eq(@uri.HostPort::parse("::1", default_port=6379), {
    host: "::1",
    port: Some(6379),
  })
  let bad = try {
    ignore(@uri.HostPort::parse("host:99999"))
    false
  } catch {
    InvalidHostPort(_) => true
    _ => false
  }
  assert_true(bad)
}

///|
test "percent_encode and UTF-8 safe percent_decode" {
  let raw = "中文密码+a/b=c?"
  let enc = @uri.percent_encode(raw)
  assert_eq(@uri.percent_decode(enc), raw)
  assert_eq(@uri.percent_decode("plain_ascii"), "plain_ascii")
  assert_eq(
    @uri.percent_decode("hello+world", plus_as_space=true),
    "hello world",
  )
  assert_eq(@uri.percent_decode("a+b"), "a+b")
  let bad_pct = try {
    ignore(@uri.percent_decode("abc%2"))
    false
  } catch {
    InvalidPercentEncoding(_) => true
    _ => false
  }
  assert_true(bad_pct)
}

///|
test "Uri::parse full postgres, valkey, IPv6, and multi-host URLs" {
  let u1 = @uri.Uri::parse(
    "POSTGRES://alice:p%2Bw%2F%E4%B8%AD@db1.internal:5433,db2.internal/my%5Fdb?sslmode=require&timeout=5&tls=true#top",
  )
  assert_eq(u1.scheme, "postgres")
  assert_eq(u1.username, Some("alice"))
  assert_eq(u1.password, Some("p+w/中"))
  assert_eq(u1.host(), "db1.internal")
  assert_eq(u1.port(default=5432), 5433)
  assert_eq(u1.hosts.length(), 2)
  assert_eq(u1.hosts[1], { host: "db2.internal", port: None, })
  assert_eq(u1.path, "my_db")
  assert_eq(u1.query_get("sslmode"), Some("require"))
  assert_eq(u1.query_int("timeout"), Some(5))
  assert_eq(u1.query_bool("tls"), Some(true))
  assert_eq(u1.fragment, Some("top"))

  // Password-only Valkey URL with IPv6 host
  let u2 = @uri.Uri::parse("valkeys://:secret@[::1]:6380/2?tag=a&tag=b")
  assert_eq(u2.scheme, "valkeys")
  assert_eq(u2.username, None)
  assert_eq(u2.password, Some("secret"))
  assert_eq(u2.host(), "::1")
  assert_eq(u2.port(default=6379), 6380)
  assert_eq(u2.path, "2")
  assert_eq(u2.query_all("tag"), ["a", "b"])

  let bad_hp : Result[@uri.HostPort, _] = Ok(
    @uri.HostPort::parse("example.com:80:90"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_hp is Err(_))
  let bad_port : Result[@uri.HostPort, _] = Ok(
    @uri.HostPort::parse("example.com:+5432"),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_port is Err(_))
  let bad_scheme : Result[@uri.Uri, _] = Ok(@uri.Uri::parse("1bad://host/")) catch {
    e => Err(e)
  }
  assert_true(bad_scheme is Err(_))
}

///|
test "peer URLs preserve encoded credentials and comma-separated parameters" {
  let u = @uri.Uri::parse_peers(
    " postgres://u:a%2Cb@h1,h2/db?x=a,b, postgres://u:a%2Cb@[::1]:5544/db?x=a,b, ",
  )
  assert_eq(u.password, Some("a,b"))
  assert_eq(u.query_get("x"), Some("a,b"))
  assert_eq(u.hosts.length(), 3)
  assert_eq(u.hosts[2], { host: "::1", port: Some(5544), })
}

///|
test "peer URLs reject mismatched settings" {
  for
    other in [
      "redis://u:other@h2/1", "redis://u:p@h2/2", "rediss://u:p@h2/1", "redis://u:p@h2/1?connect_timeout=1",
    ] {
    let result = Ok(@uri.Uri::parse_peers("redis://u:p@h1/1," + other)) catch {
      e => Err(e)
    }
    assert_true(result is Err(InvalidUri(_)))
  }
}

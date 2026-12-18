///|
test "psl common internet domains and wildcards/exceptions" {
  assert_eq(@psl.domain_str("api.example.com"), Some("example.com"))
  assert_eq(@psl.domain_str("sub.api.example.co.uk"), Some("example.co.uk"))
  assert_eq(@psl.domain_str("a.b.example.com.cn"), Some("example.com.cn"))
  assert_eq(@psl.domain_str("co.uk"), None)
  assert_eq(@psl.domain_str("com.cn"), None)
  assert_true(@psl.is_public_suffix("co.uk"))
  assert_true(@psl.is_public_suffix("com"))
  assert_true(!@psl.is_public_suffix("example.com"))

  // Wildcard & exception (*.ck / !www.ck)
  assert_eq(@psl.suffix_str("a.ck"), Some("a.ck"))
  assert_eq(@psl.domain_str("x.a.ck"), Some("x.a.ck"))
  assert_eq(@psl.suffix_str("www.ck"), Some("ck"))
  assert_eq(@psl.domain_str("www.ck"), Some("www.ck"))
  assert_eq(@psl.domain_str("sub.www.ck"), Some("www.ck"))

  // Multi-level wildcard & exception (*.kawasaki.jp / !city.kawasaki.jp)
  assert_eq(@psl.suffix_str("foo.kawasaki.jp"), Some("foo.kawasaki.jp"))
  assert_eq(@psl.domain_str("a.foo.kawasaki.jp"), Some("a.foo.kawasaki.jp"))
  assert_eq(@psl.suffix_str("city.kawasaki.jp"), Some("kawasaki.jp"))
  assert_eq(@psl.domain_str("city.kawasaki.jp"), Some("city.kawasaki.jp"))
}

///|
test "psl icann flag, fqdn, case preservation, and bytes api" {
  let d1 = @psl.domain("WWW.Example.COM").unwrap()
  assert_eq(d1.to_string(), "Example.COM")
  assert_eq(d1.suffix().to_string(), "COM")
  assert_true(d1.suffix().is_icann())
  assert_true(!d1.suffix().is_fqdn())

  let d2 = @psl.domain("a.b.example.com.").unwrap()
  assert_eq(d2.to_string(), "example.com.")
  assert_eq(d2.suffix().to_string(), "com.")
  assert_true(d2.suffix().is_fqdn())

  let d3 = @psl.domain("foo.invalidtld").unwrap()
  assert_eq(d3.to_string(), "foo.invalidtld")
  assert_eq(d3.suffix().to_string(), "invalidtld")
  assert_true(!d3.suffix().is_icann())

  let db = @psl.domain_bytes(b"a.b.example.co.uk").unwrap()
  assert_eq(db.view().to_owned(), b"example.co.uk")
  assert_eq(db.suffix().view().to_owned(), b"co.uk")
  assert_eq(@psl.suffix_bytes(b"com").unwrap().view().to_owned(), b"com")
  assert_eq(@psl.domain_bytes(b"com"), None)
}

///|
test "psl idn utf8 and punycode" {
  let u = @psl.domain("www.食狮.公司.cn").unwrap()
  assert_eq(u.to_string(), "食狮.公司.cn")
  assert_eq(u.suffix().to_string(), "公司.cn")
  assert_true(u.suffix().is_icann())

  let p = @psl.domain("www.xn--85x722f.xn--55qx5d.cn").unwrap()
  assert_eq(p.to_string(), "xn--85x722f.xn--55qx5d.cn")
  assert_eq(p.suffix().to_string(), "xn--55qx5d.cn")
  assert_true(p.suffix().is_icann())
}

///|
test "psl tld, host_port_tld, url_tld, and registrable" {
  assert_eq(@psl.tld("a.b.example.com").to_owned(), "example.com")
  assert_eq(@psl.tld("127.0.0.1").to_owned(), "127.0.0.1")
  assert_eq(@psl.tld("co.uk").to_owned(), "co.uk")
  assert_eq(
    @psl.host_port_tld("api.example.com.cn:8443").to_owned(),
    "example.com.cn",
  )
  assert_eq(@psl.host_port_tld("[::1]:8080").to_owned(), "[::1]")
  assert_eq(
    @psl.url_tld("https://sub.example.co.uk:443/a/b?x=1").to_owned(),
    "example.co.uk",
  )

  assert_eq(
    @psl.registrable("api.example.com.cn").map(v => v.to_owned()),
    Some("example.com.cn"),
  )
  assert_eq(@psl.registrable("127.0.0.1"), None)
  assert_eq(@psl.registrable("[::1]"), None)
  assert_eq(@psl.registrable("localhost"), None)
  assert_eq(@psl.registrable("sub.LOCALHOST"), None)
  assert_eq(@psl.registrable("co.uk"), None)
  assert_eq(@psl.registrable(".example.com"), None)
  assert_eq(@psl.registrable("localhost."), None)
  assert_eq(@psl.registrable("sub.localhost."), None)
  assert_eq(@psl.registrable("evil.example.com;Path=/"), None)
  assert_eq(
    @psl.url_tld("https://user:pass@sub.example.com/a#b").to_owned(),
    "example.com",
  )
  assert_eq(
    @psl.url_host_port("https://sub.example.com#a/b").to_owned(),
    "sub.example.com",
  )
}

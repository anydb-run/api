///|
test "renewal boundary, short-lived certificates and failed loads" {
  let p = CertRefresh::default()
  assert_eq(p.delay_ms(604800L, false), 3600000)
  assert_eq(p.delay_ms(86402L, false), 2000)
  assert_eq(p.delay_ms(86400L, false), 300000)
  assert_eq(p.delay_ms(24L, false), 12000)
  assert_eq(p.delay_ms(1L, true), 1000)
  assert_eq(p.delay_ms(-1L, true), 300000)
  assert_eq(p.delay_ms(604800L, true), 300000)
}

///|
test "refresh spread keeps the renewal deadline and retry ceilings" {
  let p = CertRefresh::default()
  for
    (remaining, failed) in [
      (604800L, false),
      (86420L, false),
      (86400L, false),
      (604800L, true),
      (1L, false),
      (-1L, true),
    ] {
    let limit = p.delay_ms(remaining, failed)
    for _ in 0..<32 {
      let actual = p.next_ms(remaining, failed)
      assert_true(actual <= limit && actual >= limit - limit / 10)
    }
  }
  assert_eq(p.next_ms(86402L, false), 2000)
  assert_eq(p.next_ms(1L, true), 1000)
  let plan = p.stagger()
  assert_true(plan.renew_before_s >= 86400 && plan.renew_before_s <= 86760)
  let remaining = plan.renew_before_s.to_int64() + 120L
  assert_eq(plan.next_ms(remaining, false), 120000)
  let max = { ..p, renew_before_s: 2147483647, }
  assert_eq(max.stagger().renew_before_s, 2147483647)
}

///|
test "the PEM digest distinguishes chain, key and field boundaries" {
  let digest = CertBundle::pem(b"ab", b"cd").digest
  assert_true(digest is Some(value) && value.length() == 32)
  assert_eq(digest, CertBundle::pem(b"ab", b"cd").digest)
  assert_false(digest == CertBundle::pem(b"a", b"bcd").digest)
  assert_false(digest == CertBundle::pem(b"ab", b"cc").digest)
  assert_false(digest == CertBundle::pem(b"bb", b"cd").digest)
}

///|
test "unchanged PEM skips installation and failed candidates never update the digest" {
  let files = test_bundle("_build/tls-digest", "*.example.test")
  let pem = CertBundle::pem(b"chain", b"key")
  let mut installs = 0
  // Exercise the real PEM digest while counting calls to a valid test installer.
  let bundle : CertBundle = {
    ..pem,
    install: ctx => {
      installs += 1
      (files.install)(ctx)
    },
  }
  let source = NameSource::{ bundle, calls: [], delay: 0, }
  @exec.run_test(() => {
    let single = CertStore::open(ServerTls::single(source))
    let store = CertStore::open(ServerTls::new(source))
    let cache = store.names.unwrap()
    let name = "a.example.test"
    let first = store.resolve(name)
    let entry = cache.certs.peek(name)
    assert_eq(installs, 2)
    single.reload()
    assert_true(physical_equal(first, cache.load(store.cfg, name, entry)))
    assert_eq(installs, 2)
    source.bundle = CertBundle::pem(b"chain", b"other")
    for _ in 0..<2 {
      assert_true((Some(single.reload()) catch { _ => None }) is None)
      assert_true(
        (Some(cache.load(store.cfg, name, entry)) catch { _ => None }) is None,
      )
    }
    source.bundle = bundle
    single.reload()
    assert_true(physical_equal(first, cache.load(store.cfg, name, entry)))
    assert_eq(installs, 2)
    source.bundle = {
      ..bundle,
      digest: CertBundle::pem(b"new", b"key").digest,
    }
    single.reload()
    assert_false(physical_equal(first, cache.load(store.cfg, name, entry)))
    assert_eq(installs, 4)
  })
}

///|
priv struct TestLoader {
  initial : &CertLoader
  mut calls : Int32
  mut busy : Bool
  mut overlap : Bool
  mut saw_current : Bool
}

///|
impl CertLoader for TestLoader with fn load(self, host, current) {
  self.calls += 1
  self.overlap = self.overlap || self.busy
  self.busy = true
  defer {
    self.busy = false
  }
  self.saw_current = current is Some(_)
  match self.calls {
    1 => self.initial.load(host, current)
    2 => fail("temporary source failure")
    3 => {
      @exec.sleep(2000)
      Some(CertBundle::pem(b"", b""))
    }
    4 => Some(CertBundle::pem(b"bad chain", b"bad key"))
    _ => None
  }
}

///|
test "refresh is serialized, bounded and cancelled with the listener" {
  let (cfg, _) = generate_test_server_cfg("_build/tls-watch").unwrap()
  let loader = TestLoader::{
    initial: cfg.loader,
    calls: 0,
    busy: false,
    overlap: false,
    saw_current: false,
  }
  @exec.run_test(() => {
    let store = CertStore::open(
      ServerTls::single(loader, refresh={
        ..CertRefresh::default(),
        check_interval_s: 3,
        retry_s: 1,
        load_timeout_ms: 50,
      }),
    )
    assert_eq(loader.calls, 1)
    assert_false(loader.saw_current)
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => store.watch(), no_wait=true)
      @exec.sleep(2999)
      assert_eq(loader.calls, 1)
      @exec.sleep(3101)
      assert_eq(loader.calls, 5)
      assert_true(loader.saw_current)
      assert_false(loader.overlap)
      assert_true(store.context().cert_info() is Some(_))
    })
    assert_false(store.watching)
    @exec.sleep(5000) // virtual time
    assert_eq(loader.calls, 5)
    let session = store.context().accept_loaded().unwrap()
    session.close()
  })
}

///|
test "missing initial certificate prevents startup" {
  @exec.run_test(() => {
    let ok = try {
      ignore(CertStore::open(ServerTls::files("", "")))
      true
    } catch {
      _ => false
    }
    assert_false(ok)
  })
}

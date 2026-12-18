///|
priv struct NameSource {
  mut bundle : CertBundle
  calls : Array[String]
  mut delay : Int32
}

///|
fn NameSource::new(prefix : String) -> NameSource raise {
  { bundle: test_bundle(prefix, "*.example.test"), calls: [], delay: 0, }
}

///|
fn test_bundle(prefix : String, name : String) -> CertBundle raise {
  let chain = "\{prefix}_cert.pem"
  let secret = "\{prefix}_key.pem"
  assert_true(generate_test_cert_pem(chain, secret, common_name=name))
  CertBundle::files(chain, secret)
}

///|
impl CertLoader for NameSource with fn load(self, host, _) {
  self.calls.push(host)
  if self.delay > 0 {
    @exec.sleep(self.delay)
  }
  if host == "absent.test" {
    return None
  }
  Some(self.bundle)
}

///|
async fn rejected(store : CertStore, host : String) -> Bool {
  try {
    ignore(store.resolve(host))
    false
  } catch {
    _ => true
  }
}

///|
test "SNI is lazy, canonical and bounded; LRU eviction unlinks the refresh handle" {
  let source = NameSource::new("_build/sni-lru")
  @exec.run_test(() => {
    let store = CertStore::open(
      ServerTls::new(source, cache={
        ..CertCache::default(),
        capacity: 2,
        negative_capacity: 1,
      }),
    )
    let cache = store.names.unwrap()
    assert_true(source.calls.is_empty())
    assert_true(rejected(store, "../example.test"))
    assert_true(rejected(store, ""))
    assert_true(source.calls.is_empty())
    let a = store.resolve("A.example.test")
    ignore(store.resolve("b.example.test"))
    assert_true(physical_equal(a, store.resolve("a.example.test")))
    ignore(store.resolve("c.example.test"))
    assert_eq(source.calls, [
      "a.example.test", "b.example.test", "c.example.test",
    ])
    assert_false(cache.certs.contains("b.example.test"))
    assert_true(cache.certs.contains("a.example.test"))
    assert_eq(cache.due.length(), 2)
    ignore(store.resolve("b.example.test"))
    assert_eq(source.calls.length(), 4)
    assert_true(rejected(store, "nested.a.example.test"))
    assert_true(rejected(store, "absent.test"))
    assert_true(rejected(store, "ABSENT.test"))
    assert_eq(source.calls.length(), 6)
    assert_eq(cache.misses.length(), 1)
    assert_eq(cache.certs.length(), 2)
    assert_eq(cache.due.length(), 2)
    @exec.sleep(30001) // virtual time, just past the negative cache TTL
    assert_true(rejected(store, "absent.test"))
    assert_eq(source.calls.length(), 7)
  })
}

///|
test "SNI load slots count distinct names, not waiters" {
  let source = NameSource::new("_build/sni-slots")
  source.delay = 50
  @exec.run_test(() => {
    let store = CertStore::open(
      ServerTls::new(source, cache={ ..CertCache::default(), max_loading: 1, }),
    )
    @exec.with_task_group(tg => {
      for _ in 0..<2 {
        tg.spawn_bg(() => {
          let ctx = store.resolve("a.example.test")
          assert_true(ctx.matches_name("a.example.test"))
        })
      }
      @exec.sleep(10)
      assert_true(rejected(store, "b.example.test"))
      assert_eq(source.calls.length(), 1)
    })
    assert_eq(store.names.unwrap().pending.length(), 0)
    ignore(store.resolve("b.example.test"))
    assert_eq(source.calls.length(), 2)
  })
}

///|
test "SNI refresh retains the last valid identity and cannot revive an evicted entry" {
  let source = NameSource::new("_build/sni-refresh")
  @exec.run_test(() => {
    let store = CertStore::open(
      ServerTls::new(source, cache={ ..CertCache::default(), capacity: 1, }, refresh={
        ..CertRefresh::default(),
        check_interval_s: 2,
        retry_s: 1,
      }),
    )
    let cache = store.names.unwrap()
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => store.watch(), no_wait=true)
      @exec.sleep(1)
      let a = store.resolve("a.example.test")
      source.bundle = test_bundle("_build/sni-wrong", "other.test")
      @exec.sleep(2100)
      assert_eq(source.calls.length(), 2)
      assert_true(physical_equal(a, store.resolve("a.example.test")))
      source.bundle = test_bundle("_build/sni-renewed", "*.example.test")
      @exec.sleep(1000)
      assert_eq(source.calls.length(), 3)
      assert_false(physical_equal(a, store.resolve("a.example.test")))
      source.delay = 300
      @exec.sleep(2000)
      assert_eq(source.calls.length(), 4)
      source.delay = 0
      ignore(store.resolve("b.example.test"))
      @exec.sleep(500)
      assert_true(cache.certs.contains("b.example.test"))
      assert_false(cache.certs.contains("a.example.test"))
      assert_eq(cache.due.length(), 1)
    })
    assert_false(store.watching)
    assert_eq(source.calls.length(), 5)
  })
}

///|
test "a timed out SNI lookup is shared and can recover after a short backoff" {
  let source = NameSource::new("_build/sni-retry")
  source.delay = 100
  @exec.run_test(() => {
    let store = CertStore::open(
      ServerTls::new(source, refresh={
        ..CertRefresh::default(),
        load_timeout_ms: 30,
      }),
    )
    @exec.with_task_group(tg => {
      for _ in 0..<2 {
        tg.spawn_bg(() => assert_true(rejected(store, "a.example.test")))
      }
    })
    assert_eq(source.calls.length(), 1)
    assert_eq(store.names.unwrap().pending.length(), 0)
    source.delay = 0
    assert_true(rejected(store, "a.example.test"))
    assert_eq(source.calls.length(), 1)
    @exec.sleep(3000)
    ignore(store.resolve("a.example.test"))
    assert_eq(source.calls.length(), 2)
  })
}

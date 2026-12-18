///|
fn run_async(f : async () -> Unit noraise) -> Unit = "%async.run"

///|
async fn[T] suspend_with(cb : ((T) -> Unit) -> Unit) -> T noraise + nocancel = "%async.suspend"

///|
fn[T] block_on(
  f : async () -> T raise @captcha.CaptchaError,
) -> T raise @captcha.CaptchaError {
  let mut out : T? = None
  let mut err : @captcha.CaptchaError? = None
  run_async(() => {
    try {
      out = Some(f())
    } catch {
      e => err = Some(e)
    }
  })
  match err {
    Some(e) => raise e
    None =>
      match out {
        Some(v) => v
        None => abort("async call did not resolve")
      }
  }
}

///|
test "target coordinates match the Rust fixture" {
  // Exact cross-language fixture matching Rust `captcha_verify/tests/main.rs`
  let cfg : @captcha.Config = {
    ..@captcha.Config::default(),
    width: 320,
    height: 320,
  }
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x42')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x15')
  let targets = @captcha.targets(cfg, salt, seed, 2)
  assert_eq(targets, [
    { cx: 68, cy: 120, hit_r: 32, },
    { cx: 174, cy: 280, hit_r: 32, },
    { cx: 283, cy: 278, hit_r: 32, },
    { cx: 38, cy: 283, hit_r: 32, },
    { cx: 172, cy: 42, hit_r: 32, },
    { cx: 67, cy: 198, hit_r: 32, },
  ])
}

///|
test "create_verify_and_webp_animation" {
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x42')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x15')
  let store = @captcha.MemStore()
  let cap = @captcha.Captcha(store, salt)
  let cfg = cap.config
  let ch = block_on(() => cap.create_with_seed(seed))
  assert_eq(ch.seed, seed)
  assert_eq(ch.width, 318)
  assert_eq(ch.height, 318)
  assert_eq(ch.rounds.length(), 1)
  let round0 = ch.rounds[0]
  assert_eq(round0.kind, Icon)
  assert_eq(round0.tips.length(), 3)
  assert_true(round0.tips[0].has_prefix("<svg"))

  // Verify encoded animated WebP via @webp.AnimDecoder
  let dec = @webp.AnimDecoder(round0.webp, layout=Rgb8)
  assert_eq(dec.width(), 318)
  assert_eq(dec.height(), 318)
  assert_eq(dec.frame_count(), 12)
  let mut frames_decoded = 0
  while dec.next_frame() is Some(f) {
    assert_eq(f.duration_ms, 80)
    assert_eq(f.pixels.length(), 318 * 318 * 3)
    frames_decoded += 1
  }
  assert_eq(frames_decoded, 12)

  // Verify exact clicks succeed and second attempt raises Expired
  let targets = @captcha.targets(cfg, salt, seed, 1)
  let clicks : Array[@captcha.Click] = targets.map(t => { x: t.cx, y: t.cy, })
  block_on(() => cap.verify(seed, clicks))
  assert_true(
    try {
      block_on(() => cap.verify(seed, clicks))
      false
    } catch {
      Expired => true
      _ => false
    },
  )
}

///|
priv struct SuspendingStore {
  active : Map[Bytes, Bool]
  pending : Array[() -> Unit]
  mut last_ttl_s : Int32
  mut put_calls : Int32
  mut del_calls : Int32
}

///|
fn SuspendingStore::new() -> SuspendingStore {
  { active: {}, pending: [], last_ttl_s: -1, put_calls: 0, del_calls: 0, }
}

///|
impl @captcha.Store for SuspendingStore with fn put(self, seed, ttl_s~) {
  self.put_calls += 1
  self.last_ttl_s = ttl_s
  suspend_with(resume_fn => self.pending.push(() => resume_fn(())))
  self.active.set(seed, true)
}

///|
impl @captcha.Store for SuspendingStore with fn del(self, seed) {
  self.del_calls += 1
  suspend_with(resume_fn => self.pending.push(() => resume_fn(())))
  match self.active.get(seed) {
    Some(_) => {
      self.active.remove(seed)
      true
    }
    None => false
  }
}

///|
test "async_suspending_store_and_single_rtt" {
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x42')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x15')
  let cfg : @captcha.Config = {
    ..@captcha.Config::default(),
    width: 240,
    height: 240,
    ttl_s: 321,
    round_count: 2,
  }
  let store = SuspendingStore::new()
  let cap = @captcha.Captcha(store, salt, config=cfg)

  let mut created : @captcha.Challenge? = None
  run_async(() => {
    try {
      created = Some(cap.create_with_seed(seed))
    } catch {
      _ => ()
    }
  })
  // Suspended before put resolved; single task waiting in pending queue
  assert_true(created is None)
  assert_eq(store.pending.length(), 1)
  store.pending[0]()
  store.pending.clear()
  assert_eq(created.unwrap().rounds.length(), 2)
  assert_eq(store.last_ttl_s, 321)
  assert_eq(store.put_calls, 1)

  let targets = @captcha.targets(cfg, salt, seed, cfg.round_count)
  let clicks : Array[@captcha.Click] = targets.map(t => { x: t.cx, y: t.cy, })
  let mut verified = false
  run_async(() => {
    try {
      cap.verify(seed, clicks)
      verified = true
    } catch {
      _ => ()
    }
  })
  // Suspended on single atomic del() call
  assert_false(verified)
  assert_eq(store.pending.length(), 1)
  store.pending[0]()
  store.pending.clear()
  assert_true(verified)
  assert_eq(store.del_calls, 1)
}

///|
test "invalid salt, seed, round and click bounds" {
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x7f')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x33')

  // Invalid salt length in Captcha constructors
  assert_true(
    try {
      ignore(@captcha.Captcha(@captcha.MemStore(), b"short"))
      false
    } catch {
      InvalidLength => true
      _ => false
    },
  )
  let cap_default = @captcha.Captcha(@captcha.MemStore(), salt)
  let cfg = @captcha.Config::default()
  // Invalid seed length on create & verify
  assert_true(
    try {
      ignore(block_on(() => cap_default.create_with_seed(b"short_seed")))
      false
    } catch {
      InvalidLength => true
      _ => false
    },
  )
  assert_true(
    try {
      block_on(() => cap_default.verify(b"short_seed", []))
      false
    } catch {
      InvalidLength => true
      _ => false
    },
  )

  for rounds in [0, @captcha.MAX_ROUND + 1] {
    assert_true(
      try {
        ignore(@captcha.targets(cfg, salt, seed, rounds))
        false
      } catch {
        InvalidRound => true
        err => raise err
      },
    )
  }

  let invalid : Array[Array[@captcha.Click]] = [
    [{ x: 10, y: 10, }],
    Array::make(3, { x: -5, y: 400, }),
  ]
  for clicks in invalid {
    assert_true(
      try {
        @captcha.verify_clicks(cfg, salt, seed, clicks)
        false
      } catch {
        VerifyFail => true
        err => raise err
      },
    )
  }
}

///|
test "a wrong answer consumes the seed, including with sliced inputs" {
  let salt = Bytes::make(@captcha.SALT_LEN, b'\x11')
  let seed = Bytes::make(@captcha.SEED_LEN, b'\x22')
  let store = @captcha.MemStore()
  let cfg : @captcha.Config = { ..@captcha.Config::default(), round_count: 2, }
  let cap = @captcha.Captcha(store, salt, config=cfg)
  block_on(() => @captcha.Store::put(store, seed, ttl_s=cfg.ttl_s))

  // Wrong click consumes seed and raises VerifyFail
  let wrong : Array[@captcha.Click] = Array::make(6, { x: 0, y: 0, })
  assert_true(
    try {
      block_on(() => cap.verify(seed, wrong))
      false
    } catch {
      VerifyFail => true
      _ => false
    },
  )
  // Now expired
  assert_true(
    try {
      block_on(() => cap.verify(seed, wrong))
      false
    } catch {
      Expired => true
      _ => false
    },
  )

  // Invalid config
  let bad_cfg : @captcha.Config = { ..@captcha.Config::default(), width: 100, }
  assert_true(
    try {
      ignore(@captcha.targets(bad_cfg, salt, seed, 1))
      false
    } catch {
      InvalidConfig => true
      _ => false
    },
  )

  // Sliced BytesView (non-zero start_offset) and ArrayView[Click] parity
  let pad_salt = (b"AA" + salt + b"BB")[2:2 + salt.length()]
  let pad_seed = (b"CC" + seed + b"DD")[2:2 + seed.length()]
  let t2 = @captcha.targets(cfg, pad_salt, pad_seed, 2)
  assert_eq(t2, @captcha.targets(cfg, salt, seed, 2))
  let clicks2 : Array[@captcha.Click] = t2.map(t => { x: t.cx, y: t.cy, })
  try! @captcha.verify_clicks(cfg, pad_salt, pad_seed, clicks2)
  let store2 = @captcha.MemStore()
  let cap2 = try! @captcha.Captcha(store2, pad_salt, config=cfg)
  block_on(() => @captcha.Store::put(store2, seed, ttl_s=cfg.ttl_s))
  try! block_on(() => cap2.verify(seed, clicks2))
}

///|
test "memstore_capacity_and_mixed_ttl_eviction" {
  let mut now = 1_000L
  let store = @captcha.MemStore(max_entries=3, now_ms=() => now)
  // Fill to capacity (all unexpired until +10s / +5s / +20s)
  try! block_on(() => @captcha.Store::put(store, b"a", ttl_s=10))
  try! block_on(() => @captcha.Store::put(store, b"b", ttl_s=5))
  try! block_on(() => @captcha.Store::put(store, b"c", ttl_s=20))
  // Flood with another unexpired seed before min_exp: O(1) evicts oldest ("a")
  try! block_on(() => @captcha.Store::put(store, b"d", ttl_s=20))
  assert_false(try! block_on(() => @captcha.Store::del(store, b"a")))
  // Advance past "b" (+5s) only: scan purges expired "b" and updates min_exp to "c"/"d" (+20s)
  now = 7_000L
  try! block_on(() => @captcha.Store::put(store, b"e", ttl_s=30))
  assert_false(try! block_on(() => @captcha.Store::del(store, b"b")))
  assert_true(try! block_on(() => @captcha.Store::del(store, b"c")))
  assert_true(try! block_on(() => @captcha.Store::del(store, b"d")))
  assert_true(try! block_on(() => @captcha.Store::del(store, b"e")))
}

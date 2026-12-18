// Public API for flowing-light animated WebP CAPTCHA generation & click verification

///|
/// Prompt classification emitted by challenge rounds.
#derive(Eq, Debug)
pub(all) enum Kind {
  Icon
}

///|
/// One generated challenge round with three ordered SVG icon prompts and animated WebP bytes.
#derive(Eq, Debug)
pub struct Round {
  kind : Kind
  tips : Array[String]
  webp : Bytes
}

///|
/// Complete CAPTCHA challenge returned to the client.
#derive(Eq, Debug)
pub struct Challenge {
  seed : Bytes
  width : Int32
  height : Int32
  rounds : Array[Round]
}

///|
/// Derives ordered circular hitbox targets for `round_count` rounds without rendering any pixels.
pub fn targets(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  round_count : Int32,
) -> Array[Target] raise CaptchaError {
  cfg.validate()
  if salt.length() != SALT_LEN || seed.length() != SEED_LEN {
    raise InvalidLength
  }
  if round_count < 1 || round_count > MAX_ROUND {
    raise InvalidRound
  }
  let out : Array[Target] = Array(capacity=round_count * CLICK_COUNT)
  let hit_r = config_hit_radius(cfg)
  let sx = FixedArray::make(COUNT, 0)
  let sy = FixedArray::make(COUNT, 0)
  let si = FixedArray::make(COUNT, 0)
  let pick = FixedArray::make(CLICK_COUNT, 0)
  for round = 0; round < round_count; round = round + 1 {
    layout_fill(cfg, salt, seed, round, sx, sy, si, pick, false)
    for k = 0; k < CLICK_COUNT; k = k + 1 {
      let idx = pick.unsafe_get(k)
      out.push({ cx: sx.unsafe_get(idx), cy: sy.unsafe_get(idx), hit_r, })
    }
  }
  out
}

///|
/// Renders a single round's animated WebP and prompt SVG hints deterministically from `(salt, seed, round_idx)`.
pub fn generate_round(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  round_idx : Int32,
) -> Round raise CaptchaError {
  cfg.validate()
  if salt.length() != SALT_LEN || seed.length() != SEED_LEN {
    raise InvalidLength
  }
  if round_idx < 0 || round_idx >= MAX_ROUND {
    raise InvalidRound
  }
  render_round(cfg, salt, seed, round_idx)
}

///|
/// Pure Sans-I/O challenge generation: renders all configured rounds without touching any store.
pub fn create_challenge(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
) -> Challenge raise CaptchaError {
  cfg.validate()
  if salt.length() != SALT_LEN || seed.length() != SEED_LEN {
    raise InvalidLength
  }
  let rounds : Array[Round] = Array(capacity=cfg.round_count)
  for r = 0; r < cfg.round_count; r = r + 1 {
    rounds.push(render_round(cfg, salt, seed, r))
  }
  { seed: seed.to_owned(), width: cfg.width, height: cfg.height, rounds, }
}

///|
/// Pure Sans-I/O click verification: checks click bounds and ordered round hitboxes without touching any store.
pub fn verify_clicks(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  clicks : ArrayView[Click],
) -> Unit raise CaptchaError {
  cfg.validate()
  if salt.length() != SALT_LEN || seed.length() != SEED_LEN {
    raise InvalidLength
  }
  if clicks.length() != cfg.round_count * CLICK_COUNT {
    raise VerifyFail
  }
  for c in clicks {
    if c.x < 0 || c.x >= cfg.width || c.y < 0 || c.y >= cfg.height {
      raise VerifyFail
    }
  }
  let hit_r = config_hit_radius(cfg)
  let sx = FixedArray::make(COUNT, 0)
  let sy = FixedArray::make(COUNT, 0)
  let si = FixedArray::make(COUNT, 0)
  let pick = FixedArray::make(CLICK_COUNT, 0)
  for r = 0; r < cfg.round_count; r = r + 1 {
    layout_fill(cfg, salt, seed, r, sx, sy, si, pick, false)
    let off = r * CLICK_COUNT
    if !verify_round_coords(sx, sy, pick, hit_r, clicks[off:off + CLICK_COUNT]) {
      raise VerifyFail
    }
  }
}

///|
/// Stateful CAPTCHA generator and verifier backed by a `Store` and fixed startup `salt`.
pub struct Captcha[S] {
  store : S
  priv salt : Bytes
  config : Config
}

///|
/// Creates a CAPTCHA instance with validated `config` (default `Config::default()`) and a 32-byte `salt`.
pub fn[S] Captcha::Captcha(
  store : S,
  salt : BytesView,
  config~ : Config = Config::default(),
) -> Captcha[S] raise CaptchaError {
  config.validate()
  if salt.length() != SALT_LEN {
    raise InvalidLength
  }
  { store, salt: salt.to_owned(), config, }
}

///|
/// Generates a multi-round challenge from an explicit 16-byte `seed` and persists it asynchronously in `store`.
pub async fn[S : Store] Captcha::create_with_seed(
  self : Captcha[S],
  seed : Bytes,
) -> Challenge raise CaptchaError {
  let challenge = create_challenge(self.config, self.salt, seed)
  self.store.put(seed, ttl_s=self.config.ttl_s)
  challenge
}

///|
/// Atomically consumes `seed` (single store round-trip) and verifies ordered clicks across all rounds.
pub async fn[S : Store] Captcha::verify(
  self : Captcha[S],
  seed : Bytes,
  clicks : ArrayView[Click],
) -> Unit raise CaptchaError {
  if seed.length() != SEED_LEN {
    raise InvalidLength
  }
  if !self.store.del(seed) {
    raise Expired
  }
  verify_clicks(self.config, self.salt, seed, clicks)
}

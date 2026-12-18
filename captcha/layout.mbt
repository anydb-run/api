// Deterministic staggered-grid icon layout & target hitbox computation

///|
const COUNT : Int32 = 12

///|
const CLICK_COUNT : Int32 = 3

///|
#unsafe_cycle_free
priv struct Layout {
  slot_x : FixedArray[Int32]
  slot_y : FixedArray[Int32]
  slot_icon : FixedArray[Int32]
  pick : FixedArray[Int32]
}

///|
fn shuffle_ids(id : FixedArray[Int32], rng : WyRand) -> Unit {
  for i = 1; i < COUNT; i = i + 1 {
    let j = rng.gen_mod_u64((i + 1).to_uint64()).to_int()
    let tmp = id.unsafe_get(i)
    id.unsafe_set(i, id.unsafe_get(j))
    id.unsafe_set(j, tmp)
  }
}

///|
#inline
fn round_f32_pos(v : Float) -> Int32 {
  (v.to_double() + 0.5).floor().to_int()
}

///|
fn layout_fill(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  round_idx : Int32,
  slot_x : FixedArray[Int32],
  slot_y : FixedArray[Int32],
  slot_icon : FixedArray[Int32],
  pick : FixedArray[Int32],
  with_icons : Bool,
) -> Unit {
  let rng = WyRand::with_seed(derive_u64(salt, seed, Layout, round_idx))
  for i = 0; i < COUNT; i = i + 1 {
    slot_icon.unsafe_set(i, i)
  }
  shuffle_ids(slot_icon, rng)
  let left = rng.bool()
  let wf_div3 = Float::from_int(cfg.width) / 3.0F
  let hf_div4 = Float::from_int(cfg.height) / 4.0F
  for i = 0; i < COUNT; i = i + 1 {
    let row = i / 3
    let shift : Float = if (row % 2 == 0) == left { 0.37F } else { 0.63F }
    let x = Float::from_int(i % 3) + shift + 0.078F * (rng.f32() - 0.5F)
    let y = Float::from_int(row) + 0.5F + 0.084F * (rng.f32() - 0.5F)
    slot_x.unsafe_set(i, round_f32_pos(x * wf_div3))
    slot_y.unsafe_set(i, round_f32_pos(y * hf_div4))
  }
  if with_icons {
    // Copy shuffled icons before picking to match original two-step `shuffle_ids(id)` order
    let id = FixedArray::makei(COUNT, i => slot_icon.unsafe_get(i))
    shuffle_ids(id, rng)
    for k = 0; k < CLICK_COUNT; k = k + 1 {
      pick.unsafe_set(k, id.unsafe_get(k))
    }
  } else {
    // Reuse `slot_icon` directly as scratch when `slot_icon` isn't preserved
    shuffle_ids(slot_icon, rng)
    for k = 0; k < CLICK_COUNT; k = k + 1 {
      pick.unsafe_set(k, slot_icon.unsafe_get(k))
    }
  }
}

///|
fn Layout::new(
  cfg : Config,
  salt : BytesView,
  seed : BytesView,
  round_idx : Int32,
) -> Layout {
  let slot_x = FixedArray::make(COUNT, 0)
  let slot_y = FixedArray::make(COUNT, 0)
  let slot_icon = FixedArray::make(COUNT, 0)
  let pick = FixedArray::make(CLICK_COUNT, 0)
  layout_fill(cfg, salt, seed, round_idx, slot_x, slot_y, slot_icon, pick, true)
  { slot_x, slot_y, slot_icon, pick, }
}

///|
#inline
fn config_hit_radius(cfg : Config) -> Int32 {
  let scale = cfg.scale()
  let limit = (35.0F * scale).to_double().floor().to_int()
  let raw_r = round_f32_pos(30.0F * scale) + cfg.hit_pad
  if raw_r < limit {
    raw_r
  } else {
    limit
  }
}

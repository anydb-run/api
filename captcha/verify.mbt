// Circular click target and exact integer distance check

///|
/// Circular click hitbox target `(cx, cy, hit_r)`.
#derive(Eq, Debug)
pub(all) struct Target {
  cx : Int32
  cy : Int32
  hit_r : Int32
}

///|
/// 2D integer click coordinate `(x, y)` submitted by a user.
#derive(Eq, Debug)
pub(all) struct Click {
  x : Int32
  y : Int32
}

///|
#inline
fn in_circle(
  cx : Int32,
  cy : Int32,
  hit_r : Int32,
  x : Int32,
  y : Int32,
) -> Bool {
  let dx = x.to_int64() - cx.to_int64()
  let dy = y.to_int64() - cy.to_int64()
  let r = hit_r.to_int64()
  dx * dx + dy * dy <= r * r
}

///|
/// Returns whether pixel coordinate `(x, y)` lies within this target's circular hitbox.
#inline
pub fn Target::contains(self : Target, x : Int32, y : Int32) -> Bool {
  in_circle(self.cx, self.cy, self.hit_r, x, y)
}

///|
fn verify_round_coords(
  slot_x : FixedArray[Int32],
  slot_y : FixedArray[Int32],
  pick : FixedArray[Int32],
  hit_r : Int32,
  clicks : ArrayView[Click],
) -> Bool {
  for i in 0..<CLICK_COUNT {
    let idx = pick.unsafe_get(i)
    let c = clicks[i]
    if !in_circle(
        slot_x.unsafe_get(idx),
        slot_y.unsafe_get(idx),
        hit_r,
        c.x,
        c.y,
      ) {
      return false
    }
  }
  true
}

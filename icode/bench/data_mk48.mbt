///|
#icode._
#derive(Eq, Debug)
pub enum EntityType {
  ArleighBurke
  Bismarck
  Clemenceau
  Fletcher
  G5
  Iowa
  Kolkata
  Osa
  Yasen
  Zubr
}

///|
fn EntityType::is_sub(self : EntityType) -> Bool {
  self is Yasen
}

///|
fn EntityType::turret_count(self : EntityType) -> Int32 {
  match self {
    ArleighBurke => 1
    Bismarck | Clemenceau | Fletcher => 4
    G5 => 0
    Iowa => 3
    Kolkata => 1
    Osa => 2
    Yasen => 0
    Zubr => 3
  }
}

///|
fn EntityType::weapon_count(self : EntityType) -> Int32 {
  match self {
    ArleighBurke => 20
    Bismarck => 10
    Clemenceau => 16
    Fletcher => 18
    G5 => 2
    Iowa => 28
    Kolkata => 15
    Osa => 6
    Yasen => 14
    Zubr => 11
  }
}

///|
fn EntityType::generate(rng : Pcg32) -> EntityType {
  // Cumulative weights matching [2.14, 0.52, 0.97, 1.46, 13.16, 1.55, 0.83, 7.25, 4.06, 12.92]
  let total = 44.86
  let r = rng.gen_f64() * total
  if r < 2.14 {
    ArleighBurke
  } else if r < 2.66 {
    Bismarck
  } else if r < 3.63 {
    Clemenceau
  } else if r < 5.09 {
    Fletcher
  } else if r < 18.25 {
    G5
  } else if r < 19.80 {
    Iowa
  } else if r < 20.63 {
    Kolkata
  } else if r < 27.88 {
    Osa
  } else if r < 31.94 {
    Yasen
  } else {
    Zubr
  }
}

///|
fn gen_submerge(rng : Pcg32, t : EntityType) -> Bool {
  t.is_sub() && rng.gen_bool(0.9)
}

///|
fn gen_altitude(rng : Pcg32, t : EntityType) -> Int16 {
  if gen_submerge(rng, t) {
    Int16::from_int(rng.gen_range_int(-120, -35))
  } else {
    0
  }
}

///|
fn gen_velocity(rng : Pcg32) -> Int16 {
  let r = rng.gen_range_int(0, 100)
  if r <= 79 {
    Int16::from_int(rng.gen_range_int(140, 900))
  } else if r <= 89 {
    0
  } else {
    Int16::from_int(rng.gen_range_int(-225, -35))
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Transform {
  altitude : Int16
  angle : UInt16
  position : (Float, Float)
  velocity : Int16
}

///|
fn Transform::generate(rng : Pcg32, t : EntityType) -> Transform {
  let range : Float = Float::from_double(750.0)
  {
    altitude: gen_altitude(rng, t),
    angle: rng.gen_u16(),
    position: (
      rng.gen_range_f32(-range, range),
      rng.gen_range_f32(-range, range),
    ),
    velocity: gen_velocity(rng),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Guidance {
  angle : UInt16
  submerge : Bool
  velocity : Int16
}

///|
fn Guidance::generate(rng : Pcg32, t : EntityType) -> Guidance {
  {
    angle: rng.gen_u16(),
    submerge: gen_submerge(rng, t),
    velocity: gen_velocity(rng),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Contact {
  damage : Byte
  entity_id : UInt32
  entity_type : EntityType?
  guidance : Guidance
  player_id : UInt16?
  reloads : Array[Bool]
  transform : Transform
  turret_angles : Array[UInt16]
}

///|
fn Contact::generate(rng : Pcg32, player_count : Int32) -> Contact {
  let entity_count = player_count * 20
  let entity_type = EntityType::generate(rng)
  let is_visible = rng.gen_bool(0.7)
  let damage = if is_visible && rng.gen_bool(0.6) {
    b'\x00'
  } else {
    rng.gen_range_int(0, 200).to_byte()
  }
  let reloads : Array[Bool] = if is_visible {
    let p = rng.gen_f64()
    Array::makei(entity_type.weapon_count(), _ => rng.gen_bool(p))
  } else {
    []
  }
  let turret_angles : Array[UInt16] = if is_visible {
    let base_angle = rng.gen_u16().to_int()
    Array::makei(entity_type.turret_count(), _ => {
      if rng.gen_bool(0.75) {
        (base_angle + rng.gen_range_int(-200, 200)).to_uint16()
      } else {
        rng.gen_u16()
      }
    })
  } else {
    []
  }
  {
    damage,
    entity_id: rng.gen_range_int(0, entity_count).reinterpret_as_uint(),
    entity_type: if is_visible {
      Some(entity_type)
    } else {
      None
    },
    guidance: Guidance::generate(rng, entity_type),
    player_id: if is_visible {
      Some(rng.gen_range_int(0, player_count).to_uint16())
    } else {
      None
    },
    reloads,
    transform: Transform::generate(rng, entity_type),
    turret_angles,
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct TerrainUpdate {
  chunk_id : (Int16, Int16)
  data : Bytes
}

///|
fn TerrainUpdate::generate(rng : Pcg32, radius : Int32) -> TerrainUpdate {
  let is_new = rng.gen_bool(0.02)
  let len = if is_new {
    rng.gen_range_int(900, 1100)
  } else {
    rng.gen_range_int(3, 9)
  }
  let data = Bytes::makei(len, _ => rng.gen_u8())
  {
    chunk_id: (
      Int16::from_int(rng.gen_range_int(-radius, radius)),
      Int16::from_int(rng.gen_range_int(-radius, radius)),
    ),
    data,
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Update {
  contacts : Array[Contact]
  score : UInt32
  world_radius : Float
  terrain_updates : Array[TerrainUpdate]
}

///|
fn Update::generate(rng : Pcg32) -> Update {
  let player_count = rng.gen_range_int(200, 400)
  let world_radius = Float::from_double(
      (player_count.to_double() * 15000.0).sqrt(),
    ) +
    rng.gen_range_f32(Float::from_double(-50.0), Float::from_double(50.0))
  let terrain_radius = (world_radius.to_double() / 1600.0).ceil().to_int()
  let contact_n = rng.gen_range_int(20, 40)
  let terrain_n = rng.gen_range_int(3, 10)
  let f_s = rng.gen_f32()
  let f_s4 = f_s * f_s * f_s * f_s
  let score = (f_s4 * Float::from_double(5000.0)).to_int().reinterpret_as_uint() +
    rng.gen_range_int(0, 50).reinterpret_as_uint()
  {
    contacts: Array::makei(contact_n, _ => Contact::generate(rng, player_count)),
    score,
    world_radius,
    terrain_updates: Array::makei(terrain_n, _ => {
      TerrainUpdate::generate(rng, terrain_radius)
    }),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Updates {
  updates : Array[Update]
}

///|
pub fn gen_mk48(n : Int32) -> Updates {
  let rng = pi_rng()
  { updates: Array::makei(n, _ => Update::generate(rng)), }
}

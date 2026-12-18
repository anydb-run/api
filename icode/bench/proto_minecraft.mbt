///|
fn game_type_to_u32(v : GameType) -> UInt32 {
  match v {
    Survival => 0U
    Creative => 1U
    Adventure => 2U
    Spectator => 3U
  }
}

///|
fn game_type_from_u32(v : UInt32) -> GameType {
  match v {
    0U => Survival
    1U => Creative
    2U => Adventure
    _ => Spectator
  }
}

///|
priv struct PbVec3D {
  x : Double
  y : Double
  z : Double
}

///|
impl Default for PbVec3D with fn default() -> PbVec3D {
  { x: 0.0, y: 0.0, z: 0.0, }
}

///|
impl @protobuf.Sized for PbVec3D with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.x != 0.0 {
    size += 9U
  }
  if self.y != 0.0 {
    size += 9U
  }
  if self.z != 0.0 {
    size += 9U
  }
  size
}

///|
impl @protobuf.Write for PbVec3D with fn write(
  self : PbVec3D,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.x != 0.0 {
    writer |> @protobuf.write_varint(9UL)
    writer |> @protobuf.write_double(self.x)
  }
  if self.y != 0.0 {
    writer |> @protobuf.write_varint(17UL)
    writer |> @protobuf.write_double(self.y)
  }
  if self.z != 0.0 {
    writer |> @protobuf.write_varint(25UL)
    writer |> @protobuf.write_double(self.z)
  }
}

///|
impl @protobuf.Read for PbVec3D with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> PbVec3D raise {
  let mut x = 0.0
  let mut y = 0.0
  let mut z = 0.0
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => x = reader |> @protobuf.read_double()
      (2U, _) => y = reader |> @protobuf.read_double()
      (3U, _) => z = reader |> @protobuf.read_double()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { x, y, z, }
}

///|
priv struct PbUuid4 {
  a : UInt32
  b : UInt32
  c : UInt32
  d : UInt32
}

///|
impl Default for PbUuid4 with fn default() -> PbUuid4 {
  { a: 0U, b: 0U, c: 0U, d: 0U, }
}

///|
impl @protobuf.Sized for PbUuid4 with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.a != 0U {
    size += 5U
  }
  if self.b != 0U {
    size += 5U
  }
  if self.c != 0U {
    size += 5U
  }
  if self.d != 0U {
    size += 5U
  }
  size
}

///|
impl @protobuf.Write for PbUuid4 with fn write(
  self : PbUuid4,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.a != 0U {
    writer |> @protobuf.write_varint(13UL)
    writer |> @protobuf.write_fixed32(self.a)
  }
  if self.b != 0U {
    writer |> @protobuf.write_varint(21UL)
    writer |> @protobuf.write_fixed32(self.b)
  }
  if self.c != 0U {
    writer |> @protobuf.write_varint(29UL)
    writer |> @protobuf.write_fixed32(self.c)
  }
  if self.d != 0U {
    writer |> @protobuf.write_varint(37UL)
    writer |> @protobuf.write_fixed32(self.d)
  }
}

///|
impl @protobuf.Read for PbUuid4 with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> PbUuid4 raise {
  let mut a = 0U
  let mut b = 0U
  let mut c = 0U
  let mut d = 0U
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => a = reader |> @protobuf.read_fixed32()
      (2U, _) => b = reader |> @protobuf.read_fixed32()
      (3U, _) => c = reader |> @protobuf.read_fixed32()
      (4U, _) => d = reader |> @protobuf.read_fixed32()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { a, b, c, d, }
}

///|
pub impl Default for Item with fn default() -> Item {
  { count: Int16::from_int(0), slot: b'\x00', id: "", }
}

///|
pub impl @protobuf.Sized for Item with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.count != Int16::from_int(0) {
    size += @protobuf.size_of_field(1U, @protobuf.size_of(self.count.to_int()))
  }
  if self.slot != b'\x00' {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.slot.to_uint()))
  }
  if self.id != "" {
    size += @protobuf.size_of_length_delimited_field(
      3U,
      @protobuf.size_of(self.id),
    )
  }
  size
}

///|
pub impl @protobuf.Write for Item with fn write(
  self : Item,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.count != Int16::from_int(0) {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_int32(self.count.to_int())
  }
  if self.slot != b'\x00' {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(self.slot.to_uint())
  }
  if self.id != "" {
    writer |> @protobuf.write_varint(26UL)
    writer |> @protobuf.write_string(self.id)
  }
}

///|
pub impl @protobuf.Read for Item with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Item raise {
  let mut count = Int16::from_int(0)
  let mut slot = b'\x00'
  let mut id = ""
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => count = Int16::from_int(reader |> @protobuf.read_int32())
      (2U, _) => slot = (reader |> @protobuf.read_uint32()).to_byte()
      (3U, _) => id = reader |> @protobuf.read_string()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { count, slot, id, }
}

///|
pub impl Default for Abilities with fn default() -> Abilities {
  let z = Float::from_int(0)
  {
    walk_speed: z,
    fly_speed: z,
    may_fly: false,
    flying: false,
    invulnerable: false,
    may_build: false,
    instabuild: false,
  }
}

///|
pub impl @protobuf.Sized for Abilities with fn size_of(self) -> UInt32 {
  let z = Float::from_int(0)
  let mut size = 0U
  if self.walk_speed != z {
    size += 5U
  }
  if self.fly_speed != z {
    size += 5U
  }
  if self.may_fly {
    size += 2U
  }
  if self.flying {
    size += 2U
  }
  if self.invulnerable {
    size += 2U
  }
  if self.may_build {
    size += 2U
  }
  if self.instabuild {
    size += 2U
  }
  size
}

///|
pub impl @protobuf.Write for Abilities with fn write(
  self : Abilities,
  writer : &@protobuf.Writer,
) -> Unit raise {
  let z = Float::from_int(0)
  if self.walk_speed != z {
    writer |> @protobuf.write_varint(13UL)
    writer |> @protobuf.write_float(self.walk_speed)
  }
  if self.fly_speed != z {
    writer |> @protobuf.write_varint(21UL)
    writer |> @protobuf.write_float(self.fly_speed)
  }
  if self.may_fly {
    writer |> @protobuf.write_varint(24UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.flying {
    writer |> @protobuf.write_varint(32UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.invulnerable {
    writer |> @protobuf.write_varint(40UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.may_build {
    writer |> @protobuf.write_varint(48UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.instabuild {
    writer |> @protobuf.write_varint(56UL)
    writer |> @protobuf.write_bool(true)
  }
}

///|
pub impl @protobuf.Read for Abilities with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Abilities raise {
  let z = Float::from_int(0)
  let mut walk_speed = z
  let mut fly_speed = z
  let mut may_fly = false
  let mut flying = false
  let mut invulnerable = false
  let mut may_build = false
  let mut instabuild = false
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => walk_speed = reader |> @protobuf.read_float()
      (2U, _) => fly_speed = reader |> @protobuf.read_float()
      (3U, _) => may_fly = reader |> @protobuf.read_bool()
      (4U, _) => flying = reader |> @protobuf.read_bool()
      (5U, _) => invulnerable = reader |> @protobuf.read_bool()
      (6U, _) => may_build = reader |> @protobuf.read_bool()
      (7U, _) => instabuild = reader |> @protobuf.read_bool()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  {
    walk_speed,
    fly_speed,
    may_fly,
    flying,
    invulnerable,
    may_build,
    instabuild,
  }
}

///|
pub impl Default for Entity with fn default() -> Entity {
  let z = Float::from_int(0)
  {
    id: "",
    pos: (0.0, 0.0, 0.0),
    motion: (0.0, 0.0, 0.0),
    rotation: (z, z),
    fall_distance: z,
    fire: (0 : UInt16),
    air: (0 : UInt16),
    on_ground: false,
    no_gravity: false,
    invulnerable: false,
    portal_cooldown: 0,
    uuid: (0U, 0U, 0U, 0U),
    custom_name: None,
    custom_name_visible: false,
    silent: false,
    glowing: false,
  }
}

///|
pub impl @protobuf.Sized for Entity with fn size_of(self) -> UInt32 {
  let z = Float::from_int(0)
  let mut size = 0U
  if self.id != "" {
    size += @protobuf.size_of_length_delimited_field(
      1U,
      @protobuf.size_of(self.id),
    )
  }
  size += @protobuf.size_of_length_delimited_field(
    2U,
    @protobuf.size_of(PbVec3D::{ x: self.pos.0, y: self.pos.1, z: self.pos.2, }),
  )
  size += @protobuf.size_of_length_delimited_field(
    3U,
    @protobuf.size_of(PbVec3D::{
      x: self.motion.0,
      y: self.motion.1,
      z: self.motion.2,
    }),
  )
  size += @protobuf.size_of_length_delimited_field(
    4U,
    @protobuf.size_of(PbVec2F::{ x: self.rotation.0, y: self.rotation.1, }),
  )
  if self.fall_distance != z {
    size += 5U
  }
  if self.fire != (0 : UInt16) {
    size += @protobuf.size_of_field(6U, @protobuf.size_of(self.fire.to_uint()))
  }
  if self.air != (0 : UInt16) {
    size += @protobuf.size_of_field(7U, @protobuf.size_of(self.air.to_uint()))
  }
  if self.on_ground {
    size += 2U
  }
  if self.no_gravity {
    size += 2U
  }
  if self.invulnerable {
    size += 2U
  }
  if self.portal_cooldown != 0 {
    size += @protobuf.size_of_field(
      11U,
      @protobuf.size_of(self.portal_cooldown),
    )
  }
  size += @protobuf.size_of_length_delimited_field(
    12U,
    @protobuf.size_of(PbUuid4::{
      a: self.uuid.0,
      b: self.uuid.1,
      c: self.uuid.2,
      d: self.uuid.3,
    }),
  )
  match self.custom_name {
    Some(cn) =>
      size += @protobuf.size_of_length_delimited_field(
        13U,
        @protobuf.size_of(cn),
      )
    None => ()
  }
  if self.custom_name_visible {
    size += 2U
  }
  if self.silent {
    size += 2U
  }
  if self.glowing {
    size += 3U
  }
  size
}

///|
pub impl @protobuf.Write for Entity with fn write(
  self : Entity,
  writer : &@protobuf.Writer,
) -> Unit raise {
  let z = Float::from_int(0)
  if self.id != "" {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_string(self.id)
  }
  writer |> @protobuf.write_varint(18UL)
  writer
  |> @protobuf.write_message(PbVec3D::{
    x: self.pos.0,
    y: self.pos.1,
    z: self.pos.2,
  })
  writer |> @protobuf.write_varint(26UL)
  writer
  |> @protobuf.write_message(PbVec3D::{
    x: self.motion.0,
    y: self.motion.1,
    z: self.motion.2,
  })
  writer |> @protobuf.write_varint(34UL)
  writer
  |> @protobuf.write_message(PbVec2F::{
    x: self.rotation.0,
    y: self.rotation.1,
  })
  if self.fall_distance != z {
    writer |> @protobuf.write_varint(45UL)
    writer |> @protobuf.write_float(self.fall_distance)
  }
  if self.fire != (0 : UInt16) {
    writer |> @protobuf.write_varint(48UL)
    writer |> @protobuf.write_uint32(self.fire.to_uint())
  }
  if self.air != (0 : UInt16) {
    writer |> @protobuf.write_varint(56UL)
    writer |> @protobuf.write_uint32(self.air.to_uint())
  }
  if self.on_ground {
    writer |> @protobuf.write_varint(64UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.no_gravity {
    writer |> @protobuf.write_varint(72UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.invulnerable {
    writer |> @protobuf.write_varint(80UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.portal_cooldown != 0 {
    writer |> @protobuf.write_varint(88UL)
    writer |> @protobuf.write_int32(self.portal_cooldown)
  }
  writer |> @protobuf.write_varint(98UL)
  writer
  |> @protobuf.write_message(PbUuid4::{
    a: self.uuid.0,
    b: self.uuid.1,
    c: self.uuid.2,
    d: self.uuid.3,
  })
  match self.custom_name {
    Some(cn) => {
      writer |> @protobuf.write_varint(106UL)
      writer |> @protobuf.write_string(cn)
    }
    None => ()
  }
  if self.custom_name_visible {
    writer |> @protobuf.write_varint(112UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.silent {
    writer |> @protobuf.write_varint(120UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.glowing {
    writer |> @protobuf.write_varint(128UL)
    writer |> @protobuf.write_bool(true)
  }
}

///|
pub impl @protobuf.Read for Entity with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Entity raise {
  let z = Float::from_int(0)
  let mut id = ""
  let mut pos = (0.0, 0.0, 0.0)
  let mut motion = (0.0, 0.0, 0.0)
  let mut rotation = (z, z)
  let mut fall_distance = z
  let mut fire : UInt16 = (0 : UInt16)
  let mut air : UInt16 = (0 : UInt16)
  let mut on_ground = false
  let mut no_gravity = false
  let mut invulnerable = false
  let mut portal_cooldown = 0
  let mut uuid = (0U, 0U, 0U, 0U)
  let mut custom_name : String? = None
  let mut custom_name_visible = false
  let mut silent = false
  let mut glowing = false
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => id = reader |> @protobuf.read_string()
      (2U, _) => {
        let p : PbVec3D = reader |> @protobuf.read_message()
        pos = (p.x, p.y, p.z)
      }
      (3U, _) => {
        let m : PbVec3D = reader |> @protobuf.read_message()
        motion = (m.x, m.y, m.z)
      }
      (4U, _) => {
        let r : PbVec2F = reader |> @protobuf.read_message()
        rotation = (r.x, r.y)
      }
      (5U, _) => fall_distance = reader |> @protobuf.read_float()
      (6U, _) => fire = (reader |> @protobuf.read_uint32()).to_uint16()
      (7U, _) => air = (reader |> @protobuf.read_uint32()).to_uint16()
      (8U, _) => on_ground = reader |> @protobuf.read_bool()
      (9U, _) => no_gravity = reader |> @protobuf.read_bool()
      (10U, _) => invulnerable = reader |> @protobuf.read_bool()
      (11U, _) => portal_cooldown = reader |> @protobuf.read_int32()
      (12U, _) => {
        let u : PbUuid4 = reader |> @protobuf.read_message()
        uuid = (u.a, u.b, u.c, u.d)
      }
      (13U, _) => custom_name = Some(reader |> @protobuf.read_string())
      (14U, _) => custom_name_visible = reader |> @protobuf.read_bool()
      (15U, _) => silent = reader |> @protobuf.read_bool()
      (16U, _) => glowing = reader |> @protobuf.read_bool()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  {
    id,
    pos,
    motion,
    rotation,
    fall_distance,
    fire,
    air,
    on_ground,
    no_gravity,
    invulnerable,
    portal_cooldown,
    uuid,
    custom_name,
    custom_name_visible,
    silent,
    glowing,
  }
}

///|
pub impl Default for RecipeBook with fn default() -> RecipeBook {
  {
    recipes: [],
    to_be_displayed: [],
    is_filtering_craftable: false,
    is_gui_open: false,
    is_furnace_filtering_craftable: false,
    is_furnace_gui_open: false,
    is_blasting_furnace_filtering_craftable: false,
    is_blasting_furnace_gui_open: false,
    is_smoker_filtering_craftable: false,
    is_smoker_gui_open: false,
  }
}

///|
pub impl @protobuf.Sized for RecipeBook with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for r in self.recipes {
    size += @protobuf.size_of_length_delimited_field(1U, @protobuf.size_of(r))
  }
  for d in self.to_be_displayed {
    size += @protobuf.size_of_length_delimited_field(2U, @protobuf.size_of(d))
  }
  if self.is_filtering_craftable {
    size += 2U
  }
  if self.is_gui_open {
    size += 2U
  }
  if self.is_furnace_filtering_craftable {
    size += 2U
  }
  if self.is_furnace_gui_open {
    size += 2U
  }
  if self.is_blasting_furnace_filtering_craftable {
    size += 2U
  }
  if self.is_blasting_furnace_gui_open {
    size += 2U
  }
  if self.is_smoker_filtering_craftable {
    size += 2U
  }
  if self.is_smoker_gui_open {
    size += 2U
  }
  size
}

///|
pub impl @protobuf.Write for RecipeBook with fn write(
  self : RecipeBook,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for r in self.recipes {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_string(r)
  }
  for d in self.to_be_displayed {
    writer |> @protobuf.write_varint(18UL)
    writer |> @protobuf.write_string(d)
  }
  if self.is_filtering_craftable {
    writer |> @protobuf.write_varint(24UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_gui_open {
    writer |> @protobuf.write_varint(32UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_furnace_filtering_craftable {
    writer |> @protobuf.write_varint(40UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_furnace_gui_open {
    writer |> @protobuf.write_varint(48UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_blasting_furnace_filtering_craftable {
    writer |> @protobuf.write_varint(56UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_blasting_furnace_gui_open {
    writer |> @protobuf.write_varint(64UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_smoker_filtering_craftable {
    writer |> @protobuf.write_varint(72UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.is_smoker_gui_open {
    writer |> @protobuf.write_varint(80UL)
    writer |> @protobuf.write_bool(true)
  }
}

///|
pub impl @protobuf.Read for RecipeBook with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> RecipeBook raise {
  let recipes : Array[String] = []
  let to_be_displayed : Array[String] = []
  let mut is_filtering_craftable = false
  let mut is_gui_open = false
  let mut is_furnace_filtering_craftable = false
  let mut is_furnace_gui_open = false
  let mut is_blasting_furnace_filtering_craftable = false
  let mut is_blasting_furnace_gui_open = false
  let mut is_smoker_filtering_craftable = false
  let mut is_smoker_gui_open = false
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => recipes.push(reader |> @protobuf.read_string())
      (2U, _) => to_be_displayed.push(reader |> @protobuf.read_string())
      (3U, _) => is_filtering_craftable = reader |> @protobuf.read_bool()
      (4U, _) => is_gui_open = reader |> @protobuf.read_bool()
      (5U, _) =>
        is_furnace_filtering_craftable = reader |> @protobuf.read_bool()
      (6U, _) => is_furnace_gui_open = reader |> @protobuf.read_bool()
      (7U, _) =>
        is_blasting_furnace_filtering_craftable = reader
          |> @protobuf.read_bool()
      (8U, _) => is_blasting_furnace_gui_open = reader |> @protobuf.read_bool()
      (9U, _) => is_smoker_filtering_craftable = reader |> @protobuf.read_bool()
      (10U, _) => is_smoker_gui_open = reader |> @protobuf.read_bool()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  {
    recipes,
    to_be_displayed,
    is_filtering_craftable,
    is_gui_open,
    is_furnace_filtering_craftable,
    is_furnace_gui_open,
    is_blasting_furnace_filtering_craftable,
    is_blasting_furnace_gui_open,
    is_smoker_filtering_craftable,
    is_smoker_gui_open,
  }
}

///|
priv struct PbRootVehicle {
  uuid : PbUuid4
  entity : Entity
}

///|
impl Default for PbRootVehicle with fn default() -> PbRootVehicle {
  { uuid: Default::default(), entity: Default::default(), }
}

///|
impl @protobuf.Sized for PbRootVehicle with fn size_of(self) -> UInt32 {
  @protobuf.size_of_length_delimited_field(1U, @protobuf.size_of(self.uuid)) +
  @protobuf.size_of_length_delimited_field(2U, @protobuf.size_of(self.entity))
}

///|
impl @protobuf.Write for PbRootVehicle with fn write(
  self : PbRootVehicle,
  writer : &@protobuf.Writer,
) -> Unit raise {
  writer |> @protobuf.write_varint(10UL)
  writer |> @protobuf.write_message(self.uuid)
  writer |> @protobuf.write_varint(18UL)
  writer |> @protobuf.write_message(self.entity)
}

///|
impl @protobuf.Read for PbRootVehicle with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> PbRootVehicle raise {
  let mut uuid = Default::default()
  let mut entity = Default::default()
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => uuid = reader |> @protobuf.read_message()
      (2U, _) => entity = reader |> @protobuf.read_message()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { uuid, entity, }
}

///|
pub impl Default for Player with fn default() -> Player {
  let z = Float::from_int(0)
  {
    game_type: Survival,
    previous_game_type: Survival,
    score: 0L,
    dimension: "",
    selected_item_slot: 0U,
    selected_item: Default::default(),
    spawn_dimension: None,
    spawn_x: 0L,
    spawn_y: 0L,
    spawn_z: 0L,
    spawn_forced: None,
    sleep_timer: (0 : UInt16),
    food_exhaustion_level: z,
    food_saturation_level: z,
    food_tick_timer: 0U,
    xp_level: 0U,
    xp_p: z,
    xp_total: 0,
    xp_seed: 0,
    inventory: [],
    ender_items: [],
    abilities: Default::default(),
    entered_nether_position: None,
    root_vehicle: None,
    shoulder_entity_left: None,
    shoulder_entity_right: None,
    seen_credits: false,
    recipe_book: Default::default(),
  }
}

///|
pub impl @protobuf.Sized for Player with fn size_of(self) -> UInt32 {
  let z = Float::from_int(0)
  let mut size = 0U
  if self.game_type != Survival {
    size += @protobuf.size_of_field(
      1U,
      @protobuf.size_of(game_type_to_u32(self.game_type)),
    )
  }
  if self.previous_game_type != Survival {
    size += @protobuf.size_of_field(
      2U,
      @protobuf.size_of(game_type_to_u32(self.previous_game_type)),
    )
  }
  if self.score != 0L {
    size += @protobuf.size_of_field(3U, @protobuf.size_of(self.score))
  }
  if self.dimension != "" {
    size += @protobuf.size_of_length_delimited_field(
      4U,
      @protobuf.size_of(self.dimension),
    )
  }
  if self.selected_item_slot != 0U {
    size += @protobuf.size_of_field(
      5U,
      @protobuf.size_of(self.selected_item_slot),
    )
  }
  size += @protobuf.size_of_length_delimited_field(
    6U,
    @protobuf.size_of(self.selected_item),
  )
  match self.spawn_dimension {
    Some(sd) =>
      size += @protobuf.size_of_length_delimited_field(
        7U,
        @protobuf.size_of(sd),
      )
    None => ()
  }
  if self.spawn_x != 0L {
    size += @protobuf.size_of_field(8U, @protobuf.size_of(self.spawn_x))
  }
  if self.spawn_y != 0L {
    size += @protobuf.size_of_field(9U, @protobuf.size_of(self.spawn_y))
  }
  if self.spawn_z != 0L {
    size += @protobuf.size_of_field(10U, @protobuf.size_of(self.spawn_z))
  }
  match self.spawn_forced {
    Some(_) => size += 2U
    None => ()
  }
  if self.sleep_timer != (0 : UInt16) {
    size += @protobuf.size_of_field(
      12U,
      @protobuf.size_of(self.sleep_timer.to_uint()),
    )
  }
  if self.food_exhaustion_level != z {
    size += 5U
  }
  if self.food_saturation_level != z {
    size += 5U
  }
  if self.food_tick_timer != 0U {
    size += @protobuf.size_of_field(
      15U,
      @protobuf.size_of(self.food_tick_timer),
    )
  }
  if self.xp_level != 0U {
    size += @protobuf.size_of_field(16U, @protobuf.size_of(self.xp_level))
  }
  if self.xp_p != z {
    size += 6U
  }
  if self.xp_total != 0 {
    size += @protobuf.size_of_field(18U, @protobuf.size_of(self.xp_total))
  }
  if self.xp_seed != 0 {
    size += @protobuf.size_of_field(19U, @protobuf.size_of(self.xp_seed))
  }
  for item in self.inventory {
    size += @protobuf.size_of_length_delimited_field(
      20U,
      @protobuf.size_of(item),
    )
  }
  for item in self.ender_items {
    size += @protobuf.size_of_length_delimited_field(
      21U,
      @protobuf.size_of(item),
    )
  }
  size += @protobuf.size_of_length_delimited_field(
    22U,
    @protobuf.size_of(self.abilities),
  )
  match self.entered_nether_position {
    Some(p) =>
      size += @protobuf.size_of_length_delimited_field(
        23U,
        @protobuf.size_of(PbVec3D::{ x: p.0, y: p.1, z: p.2, }),
      )
    None => ()
  }
  match self.root_vehicle {
    Some((u, e)) =>
      size += @protobuf.size_of_length_delimited_field(
        24U,
        @protobuf.size_of(PbRootVehicle::{
          uuid: PbUuid4::{ a: u.0, b: u.1, c: u.2, d: u.3, },
          entity: e,
        }),
      )
    None => ()
  }
  match self.shoulder_entity_left {
    Some(e) =>
      size += @protobuf.size_of_length_delimited_field(
        25U,
        @protobuf.size_of(e),
      )
    None => ()
  }
  match self.shoulder_entity_right {
    Some(e) =>
      size += @protobuf.size_of_length_delimited_field(
        26U,
        @protobuf.size_of(e),
      )
    None => ()
  }
  if self.seen_credits {
    size += 3U
  }
  size += @protobuf.size_of_length_delimited_field(
    28U,
    @protobuf.size_of(self.recipe_book),
  )
  size
}

///|
pub impl @protobuf.Write for Player with fn write(
  self : Player,
  writer : &@protobuf.Writer,
) -> Unit raise {
  let z = Float::from_int(0)
  if self.game_type != Survival {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_uint32(game_type_to_u32(self.game_type))
  }
  if self.previous_game_type != Survival {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(game_type_to_u32(self.previous_game_type))
  }
  if self.score != 0L {
    writer |> @protobuf.write_varint(24UL)
    writer |> @protobuf.write_int64(self.score)
  }
  if self.dimension != "" {
    writer |> @protobuf.write_varint(34UL)
    writer |> @protobuf.write_string(self.dimension)
  }
  if self.selected_item_slot != 0U {
    writer |> @protobuf.write_varint(40UL)
    writer |> @protobuf.write_uint32(self.selected_item_slot)
  }
  writer |> @protobuf.write_varint(50UL)
  writer |> @protobuf.write_message(self.selected_item)
  match self.spawn_dimension {
    Some(sd) => {
      writer |> @protobuf.write_varint(58UL)
      writer |> @protobuf.write_string(sd)
    }
    None => ()
  }
  if self.spawn_x != 0L {
    writer |> @protobuf.write_varint(64UL)
    writer |> @protobuf.write_int64(self.spawn_x)
  }
  if self.spawn_y != 0L {
    writer |> @protobuf.write_varint(72UL)
    writer |> @protobuf.write_int64(self.spawn_y)
  }
  if self.spawn_z != 0L {
    writer |> @protobuf.write_varint(80UL)
    writer |> @protobuf.write_int64(self.spawn_z)
  }
  match self.spawn_forced {
    Some(sf) => {
      writer |> @protobuf.write_varint(88UL)
      writer |> @protobuf.write_bool(sf)
    }
    None => ()
  }
  if self.sleep_timer != (0 : UInt16) {
    writer |> @protobuf.write_varint(96UL)
    writer |> @protobuf.write_uint32(self.sleep_timer.to_uint())
  }
  if self.food_exhaustion_level != z {
    writer |> @protobuf.write_varint(109UL)
    writer |> @protobuf.write_float(self.food_exhaustion_level)
  }
  if self.food_saturation_level != z {
    writer |> @protobuf.write_varint(117UL)
    writer |> @protobuf.write_float(self.food_saturation_level)
  }
  if self.food_tick_timer != 0U {
    writer |> @protobuf.write_varint(120UL)
    writer |> @protobuf.write_uint32(self.food_tick_timer)
  }
  if self.xp_level != 0U {
    writer |> @protobuf.write_varint(128UL)
    writer |> @protobuf.write_uint32(self.xp_level)
  }
  if self.xp_p != z {
    writer |> @protobuf.write_varint(141UL)
    writer |> @protobuf.write_float(self.xp_p)
  }
  if self.xp_total != 0 {
    writer |> @protobuf.write_varint(144UL)
    writer |> @protobuf.write_int32(self.xp_total)
  }
  if self.xp_seed != 0 {
    writer |> @protobuf.write_varint(152UL)
    writer |> @protobuf.write_int32(self.xp_seed)
  }
  for item in self.inventory {
    writer |> @protobuf.write_varint(162UL)
    writer |> @protobuf.write_message(item)
  }
  for item in self.ender_items {
    writer |> @protobuf.write_varint(170UL)
    writer |> @protobuf.write_message(item)
  }
  writer |> @protobuf.write_varint(178UL)
  writer |> @protobuf.write_message(self.abilities)
  match self.entered_nether_position {
    Some(p) => {
      writer |> @protobuf.write_varint(186UL)
      writer |> @protobuf.write_message(PbVec3D::{ x: p.0, y: p.1, z: p.2, })
    }
    None => ()
  }
  match self.root_vehicle {
    Some((u, e)) => {
      writer |> @protobuf.write_varint(194UL)
      writer
      |> @protobuf.write_message(PbRootVehicle::{
        uuid: PbUuid4::{ a: u.0, b: u.1, c: u.2, d: u.3, },
        entity: e,
      })
    }
    None => ()
  }
  match self.shoulder_entity_left {
    Some(e) => {
      writer |> @protobuf.write_varint(202UL)
      writer |> @protobuf.write_message(e)
    }
    None => ()
  }
  match self.shoulder_entity_right {
    Some(e) => {
      writer |> @protobuf.write_varint(210UL)
      writer |> @protobuf.write_message(e)
    }
    None => ()
  }
  if self.seen_credits {
    writer |> @protobuf.write_varint(216UL)
    writer |> @protobuf.write_bool(true)
  }
  writer |> @protobuf.write_varint(226UL)
  writer |> @protobuf.write_message(self.recipe_book)
}

///|
pub impl @protobuf.Read for Player with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Player raise {
  let z = Float::from_int(0)
  let mut game_type = Survival
  let mut previous_game_type = Survival
  let mut score = 0L
  let mut dimension = ""
  let mut selected_item_slot = 0U
  let mut selected_item = Default::default()
  let mut spawn_dimension : String? = None
  let mut spawn_x = 0L
  let mut spawn_y = 0L
  let mut spawn_z = 0L
  let mut spawn_forced : Bool? = None
  let mut sleep_timer : UInt16 = (0 : UInt16)
  let mut food_exhaustion_level = z
  let mut food_saturation_level = z
  let mut food_tick_timer = 0U
  let mut xp_level = 0U
  let mut xp_p = z
  let mut xp_total = 0
  let mut xp_seed = 0
  let inventory : Array[Item] = []
  let ender_items : Array[Item] = []
  let mut abilities = Default::default()
  let mut entered_nether_position : (Double, Double, Double)? = None
  let mut root_vehicle : ((UInt32, UInt32, UInt32, UInt32), Entity)? = None
  let mut shoulder_entity_left : Entity? = None
  let mut shoulder_entity_right : Entity? = None
  let mut seen_credits = false
  let mut recipe_book = Default::default()
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) =>
        game_type = game_type_from_u32(reader |> @protobuf.read_uint32())
      (2U, _) =>
        previous_game_type = game_type_from_u32(
          reader |> @protobuf.read_uint32(),
        )
      (3U, _) => score = reader |> @protobuf.read_int64()
      (4U, _) => dimension = reader |> @protobuf.read_string()
      (5U, _) => selected_item_slot = reader |> @protobuf.read_uint32()
      (6U, _) => selected_item = reader |> @protobuf.read_message()
      (7U, _) => spawn_dimension = Some(reader |> @protobuf.read_string())
      (8U, _) => spawn_x = reader |> @protobuf.read_int64()
      (9U, _) => spawn_y = reader |> @protobuf.read_int64()
      (10U, _) => spawn_z = reader |> @protobuf.read_int64()
      (11U, _) => spawn_forced = Some(reader |> @protobuf.read_bool())
      (12U, _) => sleep_timer = (reader |> @protobuf.read_uint32()).to_uint16()
      (13U, _) => food_exhaustion_level = reader |> @protobuf.read_float()
      (14U, _) => food_saturation_level = reader |> @protobuf.read_float()
      (15U, _) => food_tick_timer = reader |> @protobuf.read_uint32()
      (16U, _) => xp_level = reader |> @protobuf.read_uint32()
      (17U, _) => xp_p = reader |> @protobuf.read_float()
      (18U, _) => xp_total = reader |> @protobuf.read_int32()
      (19U, _) => xp_seed = reader |> @protobuf.read_int32()
      (20U, _) => inventory.push(reader |> @protobuf.read_message())
      (21U, _) => ender_items.push(reader |> @protobuf.read_message())
      (22U, _) => abilities = reader |> @protobuf.read_message()
      (23U, _) => {
        let p : PbVec3D = reader |> @protobuf.read_message()
        entered_nether_position = Some((p.x, p.y, p.z))
      }
      (24U, _) => {
        let rv : PbRootVehicle = reader |> @protobuf.read_message()
        root_vehicle = Some(
          ((rv.uuid.a, rv.uuid.b, rv.uuid.c, rv.uuid.d), rv.entity),
        )
      }
      (25U, _) =>
        shoulder_entity_left = Some(reader |> @protobuf.read_message())
      (26U, _) =>
        shoulder_entity_right = Some(reader |> @protobuf.read_message())
      (27U, _) => seen_credits = reader |> @protobuf.read_bool()
      (28U, _) => recipe_book = reader |> @protobuf.read_message()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  {
    game_type,
    previous_game_type,
    score,
    dimension,
    selected_item_slot,
    selected_item,
    spawn_dimension,
    spawn_x,
    spawn_y,
    spawn_z,
    spawn_forced,
    sleep_timer,
    food_exhaustion_level,
    food_saturation_level,
    food_tick_timer,
    xp_level,
    xp_p,
    xp_total,
    xp_seed,
    inventory,
    ender_items,
    abilities,
    entered_nether_position,
    root_vehicle,
    shoulder_entity_left,
    shoulder_entity_right,
    seen_credits,
    recipe_book,
  }
}

///|
pub impl Default for Players with fn default() -> Players {
  { players: [], }
}

///|
pub impl @protobuf.Sized for Players with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for p in self.players {
    size += @protobuf.size_of_length_delimited_field(1U, @protobuf.size_of(p))
  }
  size
}

///|
pub impl @protobuf.Write for Players with fn write(
  self : Players,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for p in self.players {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_message(p)
  }
}

///|
pub impl @protobuf.Read for Players with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Players raise {
  let players : Array[Player] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => players.push(reader |> @protobuf.read_message())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { players, }
}

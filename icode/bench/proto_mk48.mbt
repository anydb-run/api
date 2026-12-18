///|
fn entity_type_to_u32(v : EntityType) -> UInt32 {
  match v {
    ArleighBurke => 0U
    Bismarck => 1U
    Clemenceau => 2U
    Fletcher => 3U
    G5 => 4U
    Iowa => 5U
    Kolkata => 6U
    Osa => 7U
    Yasen => 8U
    Zubr => 9U
  }
}

///|
fn entity_type_from_u32(v : UInt32) -> EntityType {
  match v {
    0U => ArleighBurke
    1U => Bismarck
    2U => Clemenceau
    3U => Fletcher
    4U => G5
    5U => Iowa
    6U => Kolkata
    7U => Osa
    8U => Yasen
    _ => Zubr
  }
}

///|
priv struct PbVec2F {
  x : Float
  y : Float
}

///|
impl Default for PbVec2F with fn default() -> PbVec2F {
  let z = Float::from_int(0)
  { x: z, y: z, }
}

///|
impl @protobuf.Sized for PbVec2F with fn size_of(self) -> UInt32 {
  let z = Float::from_int(0)
  let mut size = 0U
  if self.x != z {
    size += 5U
  }
  if self.y != z {
    size += 5U
  }
  size
}

///|
impl @protobuf.Write for PbVec2F with fn write(
  self : PbVec2F,
  writer : &@protobuf.Writer,
) -> Unit raise {
  let z = Float::from_int(0)
  if self.x != z {
    writer |> @protobuf.write_varint(13UL)
    writer |> @protobuf.write_float(self.x)
  }
  if self.y != z {
    writer |> @protobuf.write_varint(21UL)
    writer |> @protobuf.write_float(self.y)
  }
}

///|
impl @protobuf.Read for PbVec2F with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> PbVec2F raise {
  let z = Float::from_int(0)
  let mut x = z
  let mut y = z
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => x = reader |> @protobuf.read_float()
      (2U, _) => y = reader |> @protobuf.read_float()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { x, y, }
}

///|
pub impl Default for Transform with fn default() -> Transform {
  let z = Float::from_int(0)
  {
    altitude: Int16::from_int(0),
    angle: (0 : UInt16),
    position: (z, z),
    velocity: Int16::from_int(0),
  }
}

///|
pub impl @protobuf.Sized for Transform with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.altitude != Int16::from_int(0) {
    size += @protobuf.size_of_field(
      1U,
      @protobuf.size_of(self.altitude.to_int()),
    )
  }
  if self.angle != (0 : UInt16) {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.angle.to_uint()))
  }
  size += @protobuf.size_of_length_delimited_field(
    3U,
    @protobuf.size_of(PbVec2F::{ x: self.position.0, y: self.position.1, }),
  )
  if self.velocity != Int16::from_int(0) {
    size += @protobuf.size_of_field(
      4U,
      @protobuf.size_of(self.velocity.to_int()),
    )
  }
  size
}

///|
pub impl @protobuf.Write for Transform with fn write(
  self : Transform,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.altitude != Int16::from_int(0) {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_int32(self.altitude.to_int())
  }
  if self.angle != (0 : UInt16) {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(self.angle.to_uint())
  }
  writer |> @protobuf.write_varint(26UL)
  writer
  |> @protobuf.write_message(PbVec2F::{
    x: self.position.0,
    y: self.position.1,
  })
  if self.velocity != Int16::from_int(0) {
    writer |> @protobuf.write_varint(32UL)
    writer |> @protobuf.write_int32(self.velocity.to_int())
  }
}

///|
pub impl @protobuf.Read for Transform with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Transform raise {
  let z = Float::from_int(0)
  let mut altitude = Int16::from_int(0)
  let mut angle : UInt16 = (0 : UInt16)
  let mut pos_x = z
  let mut pos_y = z
  let mut velocity = Int16::from_int(0)
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => altitude = Int16::from_int(reader |> @protobuf.read_int32())
      (2U, _) => angle = (reader |> @protobuf.read_uint32()).to_uint16()
      (3U, _) => {
        let p : PbVec2F = reader |> @protobuf.read_message()
        pos_x = p.x
        pos_y = p.y
      }
      (4U, _) => velocity = Int16::from_int(reader |> @protobuf.read_int32())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { altitude, angle, position: (pos_x, pos_y), velocity, }
}

///|
pub impl Default for Guidance with fn default() -> Guidance {
  { angle: (0 : UInt16), submerge: false, velocity: Int16::from_int(0), }
}

///|
pub impl @protobuf.Sized for Guidance with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.angle != (0 : UInt16) {
    size += @protobuf.size_of_field(1U, @protobuf.size_of(self.angle.to_uint()))
  }
  if self.submerge {
    size += @protobuf.size_of_field(2U, 1U)
  }
  if self.velocity != Int16::from_int(0) {
    size += @protobuf.size_of_field(
      3U,
      @protobuf.size_of(self.velocity.to_int()),
    )
  }
  size
}

///|
pub impl @protobuf.Write for Guidance with fn write(
  self : Guidance,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.angle != (0 : UInt16) {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_uint32(self.angle.to_uint())
  }
  if self.submerge {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_bool(true)
  }
  if self.velocity != Int16::from_int(0) {
    writer |> @protobuf.write_varint(24UL)
    writer |> @protobuf.write_int32(self.velocity.to_int())
  }
}

///|
pub impl @protobuf.Read for Guidance with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Guidance raise {
  let mut angle : UInt16 = (0 : UInt16)
  let mut submerge = false
  let mut velocity = Int16::from_int(0)
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => angle = (reader |> @protobuf.read_uint32()).to_uint16()
      (2U, _) => submerge = reader |> @protobuf.read_bool()
      (3U, _) => velocity = Int16::from_int(reader |> @protobuf.read_int32())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { angle, submerge, velocity, }
}

///|
pub impl Default for Contact with fn default() -> Contact {
  {
    damage: b'\x00',
    entity_id: 0U,
    entity_type: None,
    guidance: Default::default(),
    player_id: None,
    reloads: [],
    transform: Default::default(),
    turret_angles: [],
  }
}

///|
pub impl @protobuf.Sized for Contact with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.damage != b'\x00' {
    size += @protobuf.size_of_field(
      1U,
      @protobuf.size_of(self.damage.to_uint()),
    )
  }
  if self.entity_id != 0U {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.entity_id))
  }
  match self.entity_type {
    Some(et) =>
      size += @protobuf.size_of_field(
        3U,
        @protobuf.size_of(entity_type_to_u32(et)),
      )
    None => ()
  }
  size += @protobuf.size_of_length_delimited_field(
    4U,
    @protobuf.size_of(self.guidance),
  )
  match self.player_id {
    Some(pid) =>
      size += @protobuf.size_of_field(5U, @protobuf.size_of(pid.to_uint()))
    None => ()
  }
  if !self.reloads.is_empty() {
    size += @protobuf.size_of_length_delimited_field(
      6U,
      self.reloads.length().reinterpret_as_uint(),
    )
  }
  size += @protobuf.size_of_length_delimited_field(
    7U,
    @protobuf.size_of(self.transform),
  )
  if !self.turret_angles.is_empty() {
    let mut ta_sz = 0U
    for a in self.turret_angles {
      ta_sz += @protobuf.size_of(a.to_uint())
    }
    size += @protobuf.size_of_length_delimited_field(8U, ta_sz)
  }
  size
}

///|
pub impl @protobuf.Write for Contact with fn write(
  self : Contact,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.damage != b'\x00' {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_uint32(self.damage.to_uint())
  }
  if self.entity_id != 0U {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(self.entity_id)
  }
  match self.entity_type {
    Some(et) => {
      writer |> @protobuf.write_varint(24UL)
      writer |> @protobuf.write_uint32(entity_type_to_u32(et))
    }
    None => ()
  }
  writer |> @protobuf.write_varint(34UL)
  writer |> @protobuf.write_message(self.guidance)
  match self.player_id {
    Some(pid) => {
      writer |> @protobuf.write_varint(40UL)
      writer |> @protobuf.write_uint32(pid.to_uint())
    }
    None => ()
  }
  if !self.reloads.is_empty() {
    writer |> @protobuf.write_varint(50UL)
    writer
    |> @protobuf.write_uint32(self.reloads.length().reinterpret_as_uint())
    for r in self.reloads {
      writer |> @protobuf.write_bool(r)
    }
  }
  writer |> @protobuf.write_varint(58UL)
  writer |> @protobuf.write_message(self.transform)
  if !self.turret_angles.is_empty() {
    writer |> @protobuf.write_varint(66UL)
    let mut ta_sz = 0U
    for a in self.turret_angles {
      ta_sz += @protobuf.size_of(a.to_uint())
    }
    writer |> @protobuf.write_uint32(ta_sz)
    for a in self.turret_angles {
      writer |> @protobuf.write_uint32(a.to_uint())
    }
  }
}

///|
pub impl @protobuf.Read for Contact with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Contact raise {
  let mut damage = b'\x00'
  let mut entity_id = 0U
  let mut entity_type : EntityType? = None
  let mut guidance = Default::default()
  let mut player_id : UInt16? = None
  let reloads : Array[Bool] = []
  let mut transform = Default::default()
  let turret_angles : Array[UInt16] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => damage = (reader |> @protobuf.read_uint32()).to_byte()
      (2U, _) => entity_id = reader |> @protobuf.read_uint32()
      (3U, _) =>
        entity_type = Some(
          entity_type_from_u32(reader |> @protobuf.read_uint32()),
        )
      (4U, _) => guidance = reader |> @protobuf.read_message()
      (5U, _) =>
        player_id = Some((reader |> @protobuf.read_uint32()).to_uint16())
      (6U, _) =>
        reloads.append(
          reader
          |> @protobuf.read_packed(r => r |> @protobuf.read_bool(), Some(1U)),
        )
      (7U, _) => transform = reader |> @protobuf.read_message()
      (8U, _) =>
        for
          v in (reader
          |> @protobuf.read_packed(r => r |> @protobuf.read_uint32(), None)) {
          turret_angles.push(v.to_uint16())
        }
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  {
    damage,
    entity_id,
    entity_type,
    guidance,
    player_id,
    reloads,
    transform,
    turret_angles,
  }
}

///|
priv struct PbChunkId {
  x : Int16
  y : Int16
}

///|
impl Default for PbChunkId with fn default() -> PbChunkId {
  { x: Int16::from_int(0), y: Int16::from_int(0), }
}

///|
impl @protobuf.Sized for PbChunkId with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.x != Int16::from_int(0) {
    size += @protobuf.size_of_field(1U, @protobuf.size_of(self.x.to_int()))
  }
  if self.y != Int16::from_int(0) {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.y.to_int()))
  }
  size
}

///|
impl @protobuf.Write for PbChunkId with fn write(
  self : PbChunkId,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.x != Int16::from_int(0) {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_int32(self.x.to_int())
  }
  if self.y != Int16::from_int(0) {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_int32(self.y.to_int())
  }
}

///|
impl @protobuf.Read for PbChunkId with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> PbChunkId raise {
  let mut x = Int16::from_int(0)
  let mut y = Int16::from_int(0)
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => x = Int16::from_int(reader |> @protobuf.read_int32())
      (2U, _) => y = Int16::from_int(reader |> @protobuf.read_int32())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { x, y, }
}

///|
pub impl Default for TerrainUpdate with fn default() -> TerrainUpdate {
  { chunk_id: (Int16::from_int(0), Int16::from_int(0)), data: b"", }
}

///|
pub impl @protobuf.Sized for TerrainUpdate with fn size_of(self) -> UInt32 {
  let mut size = @protobuf.size_of_length_delimited_field(
    1U,
    @protobuf.size_of(PbChunkId::{ x: self.chunk_id.0, y: self.chunk_id.1, }),
  )
  if !self.data.is_empty() {
    size += @protobuf.size_of_length_delimited_field(
      2U,
      @protobuf.size_of(self.data),
    )
  }
  size
}

///|
pub impl @protobuf.Write for TerrainUpdate with fn write(
  self : TerrainUpdate,
  writer : &@protobuf.Writer,
) -> Unit raise {
  writer |> @protobuf.write_varint(10UL)
  writer
  |> @protobuf.write_message(PbChunkId::{
    x: self.chunk_id.0,
    y: self.chunk_id.1,
  })
  if !self.data.is_empty() {
    writer |> @protobuf.write_varint(18UL)
    writer |> @protobuf.write_bytes(self.data)
  }
}

///|
pub impl @protobuf.Read for TerrainUpdate with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> TerrainUpdate raise {
  let mut cx = Int16::from_int(0)
  let mut cy = Int16::from_int(0)
  let mut data = b""
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => {
        let c : PbChunkId = reader |> @protobuf.read_message()
        cx = c.x
        cy = c.y
      }
      (2U, _) => data = reader |> @protobuf.read_bytes()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { chunk_id: (cx, cy), data, }
}

///|
pub impl Default for Update with fn default() -> Update {
  {
    contacts: [],
    score: 0U,
    world_radius: Float::from_int(0),
    terrain_updates: [],
  }
}

///|
pub impl @protobuf.Sized for Update with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for c in self.contacts {
    size += @protobuf.size_of_length_delimited_field(1U, @protobuf.size_of(c))
  }
  if self.score != 0U {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.score))
  }
  if self.world_radius != Float::from_int(0) {
    size += 5U
  }
  for t in self.terrain_updates {
    size += @protobuf.size_of_length_delimited_field(4U, @protobuf.size_of(t))
  }
  size
}

///|
pub impl @protobuf.Write for Update with fn write(
  self : Update,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for c in self.contacts {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_message(c)
  }
  if self.score != 0U {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(self.score)
  }
  if self.world_radius != Float::from_int(0) {
    writer |> @protobuf.write_varint(29UL)
    writer |> @protobuf.write_float(self.world_radius)
  }
  for t in self.terrain_updates {
    writer |> @protobuf.write_varint(34UL)
    writer |> @protobuf.write_message(t)
  }
}

///|
pub impl @protobuf.Read for Update with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Update raise {
  let contacts : Array[Contact] = []
  let mut score = 0U
  let mut world_radius = Float::from_int(0)
  let terrain_updates : Array[TerrainUpdate] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => contacts.push(reader |> @protobuf.read_message())
      (2U, _) => score = reader |> @protobuf.read_uint32()
      (3U, _) => world_radius = reader |> @protobuf.read_float()
      (4U, _) => terrain_updates.push(reader |> @protobuf.read_message())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { contacts, score, world_radius, terrain_updates, }
}

///|
pub impl Default for Updates with fn default() -> Updates {
  { updates: [], }
}

///|
pub impl @protobuf.Sized for Updates with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for u in self.updates {
    size += @protobuf.size_of_length_delimited_field(1U, @protobuf.size_of(u))
  }
  size
}

///|
pub impl @protobuf.Write for Updates with fn write(
  self : Updates,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for u in self.updates {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_message(u)
  }
}

///|
pub impl @protobuf.Read for Updates with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Updates raise {
  let updates : Array[Update] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => updates.push(reader |> @protobuf.read_message())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { updates, }
}

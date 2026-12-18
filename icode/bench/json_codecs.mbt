///|
fn j_num(n : Double) -> Json {
  Json::number(n)
}

///|
fn j_float(f : Float) -> Json {
  Json::number(f.to_double())
}

///|
fn j_int(i : Int32) -> Json {
  Json::number(i.to_double())
}

///|
fn j_uint(u : UInt32) -> Json {
  Json::number(u.to_double())
}

///|
fn j_i64(v : Int64) -> Json {
  Json::string(v.to_string())
}

///|
fn j_u64(v : UInt64) -> Json {
  Json::string(v.to_string())
}

///|
fn[T] req(
  obj : Map[String, Json],
  key : String,
  path : @json.JsonPath,
  f : (Json) -> T raise @json.JsonDecodeError,
) -> T raise @json.JsonDecodeError {
  match obj.get(key) {
    Some(v) => f(v)
    None => raise @json.JsonDecodeError((path, "missing field: " + key))
  }
}

///|
fn d_obj(
  j : Json,
  path : @json.JsonPath,
) -> Map[String, Json] raise @json.JsonDecodeError {
  guard j is Object(m) else {
    raise @json.JsonDecodeError((path, "expected object"))
  }
  m
}

///|
fn d_arr(
  j : Json,
  path : @json.JsonPath,
) -> Array[Json] raise @json.JsonDecodeError {
  guard j is Array(a) else {
    raise @json.JsonDecodeError((path, "expected array"))
  }
  a
}

///|
fn d_str(j : Json, path : @json.JsonPath) -> String raise @json.JsonDecodeError {
  guard j is String(s) else {
    raise @json.JsonDecodeError((path, "expected string"))
  }
  s
}

///|
fn d_bool(j : Json, path : @json.JsonPath) -> Bool raise @json.JsonDecodeError {
  match j {
    True => true
    False => false
    _ => raise @json.JsonDecodeError((path, "expected bool"))
  }
}

///|
fn d_num(j : Json, path : @json.JsonPath) -> Double raise @json.JsonDecodeError {
  guard j is Number(n, ..) else {
    raise @json.JsonDecodeError((path, "expected number"))
  }
  n
}

///|
fn d_f32(j : Json, path : @json.JsonPath) -> Float raise @json.JsonDecodeError {
  Float::from_double(d_num(j, path))
}

///|
fn d_byte(j : Json, path : @json.JsonPath) -> Byte raise @json.JsonDecodeError {
  d_num(j, path).to_int().to_byte()
}

///|
fn d_i16(j : Json, path : @json.JsonPath) -> Int16 raise @json.JsonDecodeError {
  Int16::from_int(d_num(j, path).to_int())
}

///|
fn d_u16(j : Json, path : @json.JsonPath) -> UInt16 raise @json.JsonDecodeError {
  d_num(j, path).to_int().to_uint16()
}

///|
fn d_i32(j : Json, path : @json.JsonPath) -> Int32 raise @json.JsonDecodeError {
  d_num(j, path).to_int()
}

///|
fn d_u32(j : Json, path : @json.JsonPath) -> UInt32 raise @json.JsonDecodeError {
  d_num(j, path).to_uint()
}

///|
fn d_i64(j : Json, path : @json.JsonPath) -> Int64 raise @json.JsonDecodeError {
  match j {
    String(s) =>
      @string.parse_int64(s) catch {
        _ => raise @json.JsonDecodeError((path, "bad i64 string"))
      }
    Number(n, ..) => n.to_int64()
    _ => raise @json.JsonDecodeError((path, "expected i64"))
  }
}

///|
fn d_u64(j : Json, path : @json.JsonPath) -> UInt64 raise @json.JsonDecodeError {
  match j {
    String(s) =>
      @string.parse_uint64(s) catch {
        _ => raise @json.JsonDecodeError((path, "bad u64 string"))
      }
    Number(n, ..) => n.to_uint64()
    _ => raise @json.JsonDecodeError((path, "expected u64"))
  }
}

///|
fn d_bytes(
  j : Json,
  path : @json.JsonPath,
) -> Bytes raise @json.JsonDecodeError {
  let a = d_arr(j, path)
  Bytes::makei(a.length(), i => d_num(a[i], path).to_int().to_byte())
}

///|
fn bytes_to_json(b : Bytes) -> Json {
  Json::array(Array::makei(b.length(), i => j_int(b[i].to_int())))
}

// ---- log ----

///|
pub impl @json.ToJson for Address with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=4)
  m["x0"] = j_int(self.x0.to_int())
  m["x1"] = j_int(self.x1.to_int())
  m["x2"] = j_int(self.x2.to_int())
  m["x3"] = j_int(self.x3.to_int())
  Json::object(m)
}

///|
pub impl @json.FromJson for Address with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    x0: req(m, "x0", path, v => d_byte(v, path)),
    x1: req(m, "x1", path, v => d_byte(v, path)),
    x2: req(m, "x2", path, v => d_byte(v, path)),
    x3: req(m, "x3", path, v => d_byte(v, path)),
  }
}

///|
pub impl @json.ToJson for Log with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=7)
  m["address"] = @json.to_json(self.address)
  m["identity"] = Json::string(self.identity)
  m["userid"] = Json::string(self.userid)
  m["date"] = Json::string(self.date)
  m["request"] = Json::string(self.request)
  m["code"] = j_int(self.code.to_int())
  m["size"] = j_u64(self.size)
  Json::object(m)
}

///|
pub impl @json.FromJson for Log with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    address: req(m, "address", path, v => @json.from_json(v, path~)),
    identity: req(m, "identity", path, v => d_str(v, path)),
    userid: req(m, "userid", path, v => d_str(v, path)),
    date: req(m, "date", path, v => d_str(v, path)),
    request: req(m, "request", path, v => d_str(v, path)),
    code: req(m, "code", path, v => d_u16(v, path)),
    size: req(m, "size", path, v => d_u64(v, path)),
  }
}

///|
pub impl @json.ToJson for Logs with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=1)
  m["logs"] = Json::array(self.logs.map(@json.to_json))
  Json::object(m)
}

///|
pub impl @json.FromJson for Logs with fn from_json(j, path) {
  let m = d_obj(j, path)
  let a = req(m, "logs", path, v => d_arr(v, path))
  let logs = Array::makei(a.length(), i => @json.from_json(a[i], path~))
  { logs, }
}

// ---- mesh ----

///|
pub impl @json.ToJson for Vector3 with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=3)
  m["x"] = j_float(self.x)
  m["y"] = j_float(self.y)
  m["z"] = j_float(self.z)
  Json::object(m)
}

///|
pub impl @json.FromJson for Vector3 with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    x: req(m, "x", path, v => d_f32(v, path)),
    y: req(m, "y", path, v => d_f32(v, path)),
    z: req(m, "z", path, v => d_f32(v, path)),
  }
}

///|
pub impl @json.ToJson for Triangle with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=4)
  m["v0"] = @json.to_json(self.v0)
  m["v1"] = @json.to_json(self.v1)
  m["v2"] = @json.to_json(self.v2)
  m["normal"] = @json.to_json(self.normal)
  Json::object(m)
}

///|
pub impl @json.FromJson for Triangle with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    v0: req(m, "v0", path, v => @json.from_json(v, path~)),
    v1: req(m, "v1", path, v => @json.from_json(v, path~)),
    v2: req(m, "v2", path, v => @json.from_json(v, path~)),
    normal: req(m, "normal", path, v => @json.from_json(v, path~)),
  }
}

///|
pub impl @json.ToJson for Mesh with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=1)
  m["triangles"] = Json::array(self.triangles.map(@json.to_json))
  Json::object(m)
}

///|
pub impl @json.FromJson for Mesh with fn from_json(j, path) {
  let m = d_obj(j, path)
  let a = req(m, "triangles", path, v => d_arr(v, path))
  { triangles: Array::makei(a.length(), i => @json.from_json(a[i], path~)), }
}

// ---- mk48 ----

///|
pub impl @json.ToJson for EntityType with fn to_json(self) {
  j_int(
    match self {
      ArleighBurke => 0
      Bismarck => 1
      Clemenceau => 2
      Fletcher => 3
      G5 => 4
      Iowa => 5
      Kolkata => 6
      Osa => 7
      Yasen => 8
      Zubr => 9
    },
  )
}

///|
pub impl @json.FromJson for EntityType with fn from_json(j, path) {
  match d_i32(j, path) {
    0 => ArleighBurke
    1 => Bismarck
    2 => Clemenceau
    3 => Fletcher
    4 => G5
    5 => Iowa
    6 => Kolkata
    7 => Osa
    8 => Yasen
    9 => Zubr
    _ => raise @json.JsonDecodeError((path, "bad EntityType"))
  }
}

///|
pub impl @json.ToJson for Transform with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=4)
  m["altitude"] = j_int(self.altitude.to_int())
  m["angle"] = j_int(self.angle.to_int())
  m["position"] = Json::array([
    j_float(self.position.0),
    j_float(self.position.1),
  ])
  m["velocity"] = j_int(self.velocity.to_int())
  Json::object(m)
}

///|
pub impl @json.FromJson for Transform with fn from_json(j, path) {
  let m = d_obj(j, path)
  let p = req(m, "position", path, v => d_arr(v, path))
  {
    altitude: req(m, "altitude", path, v => d_i16(v, path)),
    angle: req(m, "angle", path, v => d_u16(v, path)),
    position: (d_f32(p[0], path), d_f32(p[1], path)),
    velocity: req(m, "velocity", path, v => d_i16(v, path)),
  }
}

///|
pub impl @json.ToJson for Guidance with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=3)
  m["angle"] = j_int(self.angle.to_int())
  m["submerge"] = Json::boolean(self.submerge)
  m["velocity"] = j_int(self.velocity.to_int())
  Json::object(m)
}

///|
pub impl @json.FromJson for Guidance with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    angle: req(m, "angle", path, v => d_u16(v, path)),
    submerge: req(m, "submerge", path, v => d_bool(v, path)),
    velocity: req(m, "velocity", path, v => d_i16(v, path)),
  }
}

///|
pub impl @json.ToJson for Contact with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=8)
  m["damage"] = j_int(self.damage.to_int())
  m["entity_id"] = j_uint(self.entity_id)
  m["entity_type"] = match self.entity_type {
    Some(v) => @json.to_json(v)
    None => Json::null()
  }
  m["guidance"] = @json.to_json(self.guidance)
  m["player_id"] = match self.player_id {
    Some(v) => j_int(v.to_int())
    None => Json::null()
  }
  m["reloads"] = Json::array(self.reloads.map(Json::boolean))
  m["transform"] = @json.to_json(self.transform)
  m["turret_angles"] = Json::array(
    self.turret_angles.map(v => j_int(v.to_int())),
  )
  Json::object(m)
}

///|
pub impl @json.FromJson for Contact with fn from_json(j, path) {
  let m = d_obj(j, path)
  let et = req(m, "entity_type", path, v => {
    match v {
      Null => None
      _ => Some(@json.from_json(v, path~))
    }
  })
  let pid = req(m, "player_id", path, v => {
    match v {
      Null => None
      _ => Some(d_u16(v, path))
    }
  })
  let ra = req(m, "reloads", path, v => d_arr(v, path))
  let ta = req(m, "turret_angles", path, v => d_arr(v, path))
  {
    damage: req(m, "damage", path, v => d_byte(v, path)),
    entity_id: req(m, "entity_id", path, v => d_u32(v, path)),
    entity_type: et,
    guidance: req(m, "guidance", path, v => @json.from_json(v, path~)),
    player_id: pid,
    reloads: Array::makei(ra.length(), i => d_bool(ra[i], path)),
    transform: req(m, "transform", path, v => @json.from_json(v, path~)),
    turret_angles: Array::makei(ta.length(), i => d_u16(ta[i], path)),
  }
}

///|
pub impl @json.ToJson for TerrainUpdate with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=2)
  m["chunk_id"] = Json::array([
    j_int(self.chunk_id.0.to_int()),
    j_int(self.chunk_id.1.to_int()),
  ])
  m["data"] = bytes_to_json(self.data)
  Json::object(m)
}

///|
pub impl @json.FromJson for TerrainUpdate with fn from_json(j, path) {
  let m = d_obj(j, path)
  let c = req(m, "chunk_id", path, v => d_arr(v, path))
  {
    chunk_id: (d_i16(c[0], path), d_i16(c[1], path)),
    data: req(m, "data", path, v => d_bytes(v, path)),
  }
}

///|
pub impl @json.ToJson for Update with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=4)
  m["contacts"] = Json::array(self.contacts.map(@json.to_json))
  m["score"] = j_uint(self.score)
  m["world_radius"] = j_float(self.world_radius)
  m["terrain_updates"] = Json::array(self.terrain_updates.map(@json.to_json))
  Json::object(m)
}

///|
pub impl @json.FromJson for Update with fn from_json(j, path) {
  let m = d_obj(j, path)
  let ca = req(m, "contacts", path, v => d_arr(v, path))
  let ta = req(m, "terrain_updates", path, v => d_arr(v, path))
  {
    contacts: Array::makei(ca.length(), i => @json.from_json(ca[i], path~)),
    score: req(m, "score", path, v => d_u32(v, path)),
    world_radius: req(m, "world_radius", path, v => d_f32(v, path)),
    terrain_updates: Array::makei(ta.length(), i => {
      @json.from_json(ta[i], path~)
    }),
  }
}

///|
pub impl @json.ToJson for Updates with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=1)
  m["updates"] = Json::array(self.updates.map(@json.to_json))
  Json::object(m)
}

///|
pub impl @json.FromJson for Updates with fn from_json(j, path) {
  let m = d_obj(j, path)
  let a = req(m, "updates", path, v => d_arr(v, path))
  { updates: Array::makei(a.length(), i => @json.from_json(a[i], path~)), }
}

// ---- minecraft ----

///|
pub impl @json.ToJson for GameType with fn to_json(self) {
  j_int(
    match self {
      Survival => 0
      Creative => 1
      Adventure => 2
      Spectator => 3
    },
  )
}

///|
pub impl @json.FromJson for GameType with fn from_json(j, path) {
  match d_i32(j, path) {
    0 => Survival
    1 => Creative
    2 => Adventure
    3 => Spectator
    _ => raise @json.JsonDecodeError((path, "bad GameType"))
  }
}

///|
pub impl @json.ToJson for Item with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=3)
  m["count"] = j_int(self.count.to_int())
  m["slot"] = j_int(self.slot.to_int())
  m["id"] = Json::string(self.id)
  Json::object(m)
}

///|
pub impl @json.FromJson for Item with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    count: req(m, "count", path, v => d_i16(v, path)),
    slot: req(m, "slot", path, v => d_byte(v, path)),
    id: req(m, "id", path, v => d_str(v, path)),
  }
}

///|
pub impl @json.ToJson for Abilities with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=7)
  m["walk_speed"] = j_float(self.walk_speed)
  m["fly_speed"] = j_float(self.fly_speed)
  m["may_fly"] = Json::boolean(self.may_fly)
  m["flying"] = Json::boolean(self.flying)
  m["invulnerable"] = Json::boolean(self.invulnerable)
  m["may_build"] = Json::boolean(self.may_build)
  m["instabuild"] = Json::boolean(self.instabuild)
  Json::object(m)
}

///|
pub impl @json.FromJson for Abilities with fn from_json(j, path) {
  let m = d_obj(j, path)
  {
    walk_speed: req(m, "walk_speed", path, v => d_f32(v, path)),
    fly_speed: req(m, "fly_speed", path, v => d_f32(v, path)),
    may_fly: req(m, "may_fly", path, v => d_bool(v, path)),
    flying: req(m, "flying", path, v => d_bool(v, path)),
    invulnerable: req(m, "invulnerable", path, v => d_bool(v, path)),
    may_build: req(m, "may_build", path, v => d_bool(v, path)),
    instabuild: req(m, "instabuild", path, v => d_bool(v, path)),
  }
}

///|
fn j_vec3_f64(t : (Double, Double, Double)) -> Json {
  Json::array([j_num(t.0), j_num(t.1), j_num(t.2)])
}

///|
fn d_vec3_f64(
  j : Json,
  path : @json.JsonPath,
) -> (Double, Double, Double) raise @json.JsonDecodeError {
  let a = d_arr(j, path)
  (d_num(a[0], path), d_num(a[1], path), d_num(a[2], path))
}

///|
fn j_uuid(u : (UInt32, UInt32, UInt32, UInt32)) -> Json {
  Json::array([j_uint(u.0), j_uint(u.1), j_uint(u.2), j_uint(u.3)])
}

///|
fn d_uuid(
  j : Json,
  path : @json.JsonPath,
) -> (UInt32, UInt32, UInt32, UInt32) raise @json.JsonDecodeError {
  let a = d_arr(j, path)
  (d_u32(a[0], path), d_u32(a[1], path), d_u32(a[2], path), d_u32(a[3], path))
}

///|
pub impl @json.ToJson for Entity with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=16)
  m["id"] = Json::string(self.id)
  m["pos"] = j_vec3_f64(self.pos)
  m["motion"] = j_vec3_f64(self.motion)
  m["rotation"] = Json::array([
    j_float(self.rotation.0),
    j_float(self.rotation.1),
  ])
  m["fall_distance"] = j_float(self.fall_distance)
  m["fire"] = j_int(self.fire.to_int())
  m["air"] = j_int(self.air.to_int())
  m["on_ground"] = Json::boolean(self.on_ground)
  m["no_gravity"] = Json::boolean(self.no_gravity)
  m["invulnerable"] = Json::boolean(self.invulnerable)
  m["portal_cooldown"] = j_int(self.portal_cooldown)
  m["uuid"] = j_uuid(self.uuid)
  m["custom_name"] = match self.custom_name {
    Some(s) => Json::string(s)
    None => Json::null()
  }
  m["custom_name_visible"] = Json::boolean(self.custom_name_visible)
  m["silent"] = Json::boolean(self.silent)
  m["glowing"] = Json::boolean(self.glowing)
  Json::object(m)
}

///|
pub impl @json.FromJson for Entity with fn from_json(j, path) {
  let m = d_obj(j, path)
  let rot = req(m, "rotation", path, v => d_arr(v, path))
  {
    id: req(m, "id", path, v => d_str(v, path)),
    pos: req(m, "pos", path, v => d_vec3_f64(v, path)),
    motion: req(m, "motion", path, v => d_vec3_f64(v, path)),
    rotation: (d_f32(rot[0], path), d_f32(rot[1], path)),
    fall_distance: req(m, "fall_distance", path, v => d_f32(v, path)),
    fire: req(m, "fire", path, v => d_u16(v, path)),
    air: req(m, "air", path, v => d_u16(v, path)),
    on_ground: req(m, "on_ground", path, v => d_bool(v, path)),
    no_gravity: req(m, "no_gravity", path, v => d_bool(v, path)),
    invulnerable: req(m, "invulnerable", path, v => d_bool(v, path)),
    portal_cooldown: req(m, "portal_cooldown", path, v => d_i32(v, path)),
    uuid: req(m, "uuid", path, v => d_uuid(v, path)),
    custom_name: req(m, "custom_name", path, v => {
      match v {
        Null => None
        _ => Some(d_str(v, path))
      }
    }),
    custom_name_visible: req(m, "custom_name_visible", path, v => {
      d_bool(v, path)
    }),
    silent: req(m, "silent", path, v => d_bool(v, path)),
    glowing: req(m, "glowing", path, v => d_bool(v, path)),
  }
}

///|
pub impl @json.ToJson for RecipeBook with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=10)
  m["recipes"] = Json::array(self.recipes.map(Json::string))
  m["to_be_displayed"] = Json::array(self.to_be_displayed.map(Json::string))
  m["is_filtering_craftable"] = Json::boolean(self.is_filtering_craftable)
  m["is_gui_open"] = Json::boolean(self.is_gui_open)
  m["is_furnace_filtering_craftable"] = Json::boolean(
    self.is_furnace_filtering_craftable,
  )
  m["is_furnace_gui_open"] = Json::boolean(self.is_furnace_gui_open)
  m["is_blasting_furnace_filtering_craftable"] = Json::boolean(
    self.is_blasting_furnace_filtering_craftable,
  )
  m["is_blasting_furnace_gui_open"] = Json::boolean(
    self.is_blasting_furnace_gui_open,
  )
  m["is_smoker_filtering_craftable"] = Json::boolean(
    self.is_smoker_filtering_craftable,
  )
  m["is_smoker_gui_open"] = Json::boolean(self.is_smoker_gui_open)
  Json::object(m)
}

///|
pub impl @json.FromJson for RecipeBook with fn from_json(j, path) {
  let m = d_obj(j, path)
  let ra = req(m, "recipes", path, v => d_arr(v, path))
  let da = req(m, "to_be_displayed", path, v => d_arr(v, path))
  {
    recipes: Array::makei(ra.length(), i => d_str(ra[i], path)),
    to_be_displayed: Array::makei(da.length(), i => d_str(da[i], path)),
    is_filtering_craftable: req(m, "is_filtering_craftable", path, v => {
      d_bool(v, path)
    }),
    is_gui_open: req(m, "is_gui_open", path, v => d_bool(v, path)),
    is_furnace_filtering_craftable: req(
      m,
      "is_furnace_filtering_craftable",
      path,
      v => d_bool(v, path),
    ),
    is_furnace_gui_open: req(m, "is_furnace_gui_open", path, v => {
      d_bool(v, path)
    }),
    is_blasting_furnace_filtering_craftable: req(
      m,
      "is_blasting_furnace_filtering_craftable",
      path,
      v => d_bool(v, path),
    ),
    is_blasting_furnace_gui_open: req(m, "is_blasting_furnace_gui_open", path, v => {
      d_bool(v, path)
    }),
    is_smoker_filtering_craftable: req(
      m,
      "is_smoker_filtering_craftable",
      path,
      v => d_bool(v, path),
    ),
    is_smoker_gui_open: req(m, "is_smoker_gui_open", path, v => d_bool(v, path)),
  }
}

///|
pub impl @json.ToJson for Player with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=28)
  m["game_type"] = @json.to_json(self.game_type)
  m["previous_game_type"] = @json.to_json(self.previous_game_type)
  m["score"] = j_i64(self.score)
  m["dimension"] = Json::string(self.dimension)
  m["selected_item_slot"] = j_uint(self.selected_item_slot)
  m["selected_item"] = @json.to_json(self.selected_item)
  m["spawn_dimension"] = match self.spawn_dimension {
    Some(s) => Json::string(s)
    None => Json::null()
  }
  m["spawn_x"] = j_i64(self.spawn_x)
  m["spawn_y"] = j_i64(self.spawn_y)
  m["spawn_z"] = j_i64(self.spawn_z)
  m["spawn_forced"] = match self.spawn_forced {
    Some(b) => Json::boolean(b)
    None => Json::null()
  }
  m["sleep_timer"] = j_int(self.sleep_timer.to_int())
  m["food_exhaustion_level"] = j_float(self.food_exhaustion_level)
  m["food_saturation_level"] = j_float(self.food_saturation_level)
  m["food_tick_timer"] = j_uint(self.food_tick_timer)
  m["xp_level"] = j_uint(self.xp_level)
  m["xp_p"] = j_float(self.xp_p)
  m["xp_total"] = j_int(self.xp_total)
  m["xp_seed"] = j_int(self.xp_seed)
  m["inventory"] = Json::array(self.inventory.map(@json.to_json))
  m["ender_items"] = Json::array(self.ender_items.map(@json.to_json))
  m["abilities"] = @json.to_json(self.abilities)
  m["entered_nether_position"] = match self.entered_nether_position {
    Some(v) => j_vec3_f64(v)
    None => Json::null()
  }
  m["root_vehicle"] = match self.root_vehicle {
    Some((u, e)) => Json::array([j_uuid(u), @json.to_json(e)])
    None => Json::null()
  }
  m["shoulder_entity_left"] = match self.shoulder_entity_left {
    Some(e) => @json.to_json(e)
    None => Json::null()
  }
  m["shoulder_entity_right"] = match self.shoulder_entity_right {
    Some(e) => @json.to_json(e)
    None => Json::null()
  }
  m["seen_credits"] = Json::boolean(self.seen_credits)
  m["recipe_book"] = @json.to_json(self.recipe_book)
  Json::object(m)
}

///|
pub impl @json.FromJson for Player with fn from_json(j, path) {
  let m = d_obj(j, path)
  let ia = req(m, "inventory", path, v => d_arr(v, path))
  let ea = req(m, "ender_items", path, v => d_arr(v, path))
  {
    game_type: req(m, "game_type", path, v => @json.from_json(v, path~)),
    previous_game_type: req(m, "previous_game_type", path, v => {
      @json.from_json(v, path~)
    }),
    score: req(m, "score", path, v => d_i64(v, path)),
    dimension: req(m, "dimension", path, v => d_str(v, path)),
    selected_item_slot: req(m, "selected_item_slot", path, v => d_u32(v, path)),
    selected_item: req(m, "selected_item", path, v => @json.from_json(v, path~)),
    spawn_dimension: req(m, "spawn_dimension", path, v => {
      match v {
        Null => None
        _ => Some(d_str(v, path))
      }
    }),
    spawn_x: req(m, "spawn_x", path, v => d_i64(v, path)),
    spawn_y: req(m, "spawn_y", path, v => d_i64(v, path)),
    spawn_z: req(m, "spawn_z", path, v => d_i64(v, path)),
    spawn_forced: req(m, "spawn_forced", path, v => {
      match v {
        Null => None
        _ => Some(d_bool(v, path))
      }
    }),
    sleep_timer: req(m, "sleep_timer", path, v => d_u16(v, path)),
    food_exhaustion_level: req(m, "food_exhaustion_level", path, v => {
      d_f32(v, path)
    }),
    food_saturation_level: req(m, "food_saturation_level", path, v => {
      d_f32(v, path)
    }),
    food_tick_timer: req(m, "food_tick_timer", path, v => d_u32(v, path)),
    xp_level: req(m, "xp_level", path, v => d_u32(v, path)),
    xp_p: req(m, "xp_p", path, v => d_f32(v, path)),
    xp_total: req(m, "xp_total", path, v => d_i32(v, path)),
    xp_seed: req(m, "xp_seed", path, v => d_i32(v, path)),
    inventory: Array::makei(ia.length(), i => @json.from_json(ia[i], path~)),
    ender_items: Array::makei(ea.length(), i => @json.from_json(ea[i], path~)),
    abilities: req(m, "abilities", path, v => @json.from_json(v, path~)),
    entered_nether_position: req(m, "entered_nether_position", path, v => {
      match v {
        Null => None
        _ => Some(d_vec3_f64(v, path))
      }
    }),
    root_vehicle: req(m, "root_vehicle", path, v => {
      match v {
        Null => None
        _ => {
          let pair = d_arr(v, path)
          Some((d_uuid(pair[0], path), @json.from_json(pair[1], path~)))
        }
      }
    }),
    shoulder_entity_left: req(m, "shoulder_entity_left", path, v => {
      match v {
        Null => None
        _ => Some(@json.from_json(v, path~))
      }
    }),
    shoulder_entity_right: req(m, "shoulder_entity_right", path, v => {
      match v {
        Null => None
        _ => Some(@json.from_json(v, path~))
      }
    }),
    seen_credits: req(m, "seen_credits", path, v => d_bool(v, path)),
    recipe_book: req(m, "recipe_book", path, v => @json.from_json(v, path~)),
  }
}

///|
pub impl @json.ToJson for Players with fn to_json(self) {
  let m : Map[String, Json] = Map([], capacity=1)
  m["players"] = Json::array(self.players.map(@json.to_json))
  Json::object(m)
}

///|
pub impl @json.FromJson for Players with fn from_json(j, path) {
  let m = d_obj(j, path)
  let a = req(m, "players", path, v => d_arr(v, path))
  { players: Array::makei(a.length(), i => @json.from_json(a[i], path~)), }
}

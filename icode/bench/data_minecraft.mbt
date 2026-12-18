///|
#icode._
#derive(Eq, Debug)
pub enum GameType {
  Survival
  Creative
  Adventure
  Spectator
}

///|
fn GameType::generate(rng : Pcg32) -> GameType {
  match rng.gen_range_int(0, 4) {
    0 => Survival
    1 => Creative
    2 => Adventure
    _ => Spectator
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Item {
  count : Int16
  slot : Byte
  id : String
}

///|
fn Item::generate(rng : Pcg32) -> Item {
  let ids : Array[String] = [
    "dirt", "stone", "pickaxe", "sand", "gravel", "shovel", "chestplate", "steak",
  ]
  {
    count: rng.gen_i16(),
    slot: rng.gen_u8(),
    id: ids[rng.gen_range_int(0, ids.length())],
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Abilities {
  walk_speed : Float
  fly_speed : Float
  may_fly : Bool
  flying : Bool
  invulnerable : Bool
  may_build : Bool
  instabuild : Bool
}

///|
fn Abilities::generate(rng : Pcg32) -> Abilities {
  {
    walk_speed: rng.gen_f32(),
    fly_speed: rng.gen_f32(),
    may_fly: rng.gen_bool(0.5),
    flying: rng.gen_bool(0.5),
    invulnerable: rng.gen_bool(0.5),
    may_build: rng.gen_bool(0.5),
    instabuild: rng.gen_bool(0.5),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Entity {
  id : String
  pos : (Double, Double, Double)
  motion : (Double, Double, Double)
  rotation : (Float, Float)
  fall_distance : Float
  fire : UInt16
  air : UInt16
  on_ground : Bool
  no_gravity : Bool
  invulnerable : Bool
  portal_cooldown : Int32
  uuid : (UInt32, UInt32, UInt32, UInt32)
  custom_name : String?
  custom_name_visible : Bool
  silent : Bool
  glowing : Bool
}

///|
fn gen_uuid(rng : Pcg32) -> (UInt32, UInt32, UInt32, UInt32) {
  (rng.gen_u32(), rng.gen_u32(), rng.gen_u32(), rng.gen_u32())
}

///|
fn Entity::generate(rng : Pcg32) -> Entity {
  let ids : Array[String] = [
    "cow", "sheep", "zombie", "skeleton", "spider", "creeper", "parrot", "bee",
  ]
  let names : Array[String] = [
    "rainbow", "princess", "steve", "johnny", "missy", "coward", "fairy", "howard",
  ]
  let custom_name = if rng.gen_bool(0.5) {
    Some(names[rng.gen_range_int(0, names.length())])
  } else {
    None
  }
  {
    id: ids[rng.gen_range_int(0, ids.length())],
    pos: (rng.gen_f64(), rng.gen_f64(), rng.gen_f64()),
    motion: (rng.gen_f64(), rng.gen_f64(), rng.gen_f64()),
    rotation: (rng.gen_f32(), rng.gen_f32()),
    fall_distance: rng.gen_f32(),
    fire: rng.gen_u16(),
    air: rng.gen_u16(),
    on_ground: rng.gen_bool(0.5),
    no_gravity: rng.gen_bool(0.5),
    invulnerable: rng.gen_bool(0.5),
    portal_cooldown: rng.gen_i32(),
    uuid: gen_uuid(rng),
    custom_name,
    custom_name_visible: rng.gen_bool(0.5),
    silent: rng.gen_bool(0.5),
    glowing: rng.gen_bool(0.5),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct RecipeBook {
  recipes : Array[String]
  to_be_displayed : Array[String]
  is_filtering_craftable : Bool
  is_gui_open : Bool
  is_furnace_filtering_craftable : Bool
  is_furnace_gui_open : Bool
  is_blasting_furnace_filtering_craftable : Bool
  is_blasting_furnace_gui_open : Bool
  is_smoker_filtering_craftable : Bool
  is_smoker_gui_open : Bool
}

///|
fn RecipeBook::generate(rng : Pcg32) -> RecipeBook {
  let pool : Array[String] = [
    "pickaxe", "torch", "bow", "crafting table", "furnace", "shears", "arrow", "tnt",
  ]
  let rec_n = rng.gen_range_int(0, 30)
  let disp_n = rng.gen_range_int(0, 10)
  {
    recipes: Array::makei(rec_n, _ => pool[rng.gen_range_int(0, pool.length())]),
    to_be_displayed: Array::makei(disp_n, _ => {
      pool[rng.gen_range_int(0, pool.length())]
    }),
    is_filtering_craftable: rng.gen_bool(0.5),
    is_gui_open: rng.gen_bool(0.5),
    is_furnace_filtering_craftable: rng.gen_bool(0.5),
    is_furnace_gui_open: rng.gen_bool(0.5),
    is_blasting_furnace_filtering_craftable: rng.gen_bool(0.5),
    is_blasting_furnace_gui_open: rng.gen_bool(0.5),
    is_smoker_filtering_craftable: rng.gen_bool(0.5),
    is_smoker_gui_open: rng.gen_bool(0.5),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Player {
  game_type : GameType
  previous_game_type : GameType
  score : Int64
  dimension : String
  selected_item_slot : UInt32
  selected_item : Item
  spawn_dimension : String?
  spawn_x : Int64
  spawn_y : Int64
  spawn_z : Int64
  spawn_forced : Bool?
  sleep_timer : UInt16
  food_exhaustion_level : Float
  food_saturation_level : Float
  food_tick_timer : UInt32
  xp_level : UInt32
  xp_p : Float
  xp_total : Int32
  xp_seed : Int32
  inventory : Array[Item]
  ender_items : Array[Item]
  abilities : Abilities
  entered_nether_position : (Double, Double, Double)?
  root_vehicle : ((UInt32, UInt32, UInt32, UInt32), Entity)?
  shoulder_entity_left : Entity?
  shoulder_entity_right : Entity?
  seen_credits : Bool
  recipe_book : RecipeBook
}

///|
fn Player::generate(rng : Pcg32) -> Player {
  let dims : Array[String] = ["overworld", "nether", "end"]
  let inv_n = rng.gen_range_int(0, 40)
  let ender_n = rng.gen_range_int(0, 27)
  let spawn_dimension = if rng.gen_bool(0.5) {
    Some(dims[rng.gen_range_int(0, dims.length())])
  } else {
    None
  }
  let spawn_forced = if rng.gen_bool(0.5) {
    Some(rng.gen_bool(0.5))
  } else {
    None
  }
  let entered_nether_position = if rng.gen_bool(0.5) {
    Some((rng.gen_f64(), rng.gen_f64(), rng.gen_f64()))
  } else {
    None
  }
  let root_vehicle = if rng.gen_bool(0.5) {
    Some((gen_uuid(rng), Entity::generate(rng)))
  } else {
    None
  }
  let shoulder_entity_left = if rng.gen_bool(0.5) {
    Some(Entity::generate(rng))
  } else {
    None
  }
  let shoulder_entity_right = if rng.gen_bool(0.5) {
    Some(Entity::generate(rng))
  } else {
    None
  }
  {
    game_type: GameType::generate(rng),
    previous_game_type: GameType::generate(rng),
    score: rng.gen_i64(),
    dimension: dims[rng.gen_range_int(0, dims.length())],
    selected_item_slot: rng.gen_u32(),
    selected_item: Item::generate(rng),
    spawn_dimension,
    spawn_x: rng.gen_i64(),
    spawn_y: rng.gen_i64(),
    spawn_z: rng.gen_i64(),
    spawn_forced,
    sleep_timer: rng.gen_u16(),
    food_exhaustion_level: rng.gen_f32(),
    food_saturation_level: rng.gen_f32(),
    food_tick_timer: rng.gen_u32(),
    xp_level: rng.gen_u32(),
    xp_p: rng.gen_f32(),
    xp_total: rng.gen_i32(),
    xp_seed: rng.gen_i32(),
    inventory: Array::makei(inv_n, _ => Item::generate(rng)),
    ender_items: Array::makei(ender_n, _ => Item::generate(rng)),
    abilities: Abilities::generate(rng),
    entered_nether_position,
    root_vehicle,
    shoulder_entity_left,
    shoulder_entity_right,
    seen_credits: rng.gen_bool(0.5),
    recipe_book: RecipeBook::generate(rng),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Players {
  players : Array[Player]
}

///|
pub fn gen_players(n : Int32) -> Players {
  let rng = pi_rng()
  { players: Array::makei(n, _ => Player::generate(rng)), }
}

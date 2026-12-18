// Minimal wasm-gc browser FFI exports for local Web Worker CAPTCHA demos

///|
priv struct PuzzleState {
  width : Int32
  height : Int32
  tips : Array[String]
  mut webp : Bytes?
  mut targets : Array[@captcha.Target]?
}

///|
let slots : Array[PuzzleState?] = []

///|
fn get_slot(id : Int32) -> PuzzleState? {
  if id <= 0 || id > slots.length() {
    None
  } else {
    slots.unsafe_get(id - 1)
  }
}

///|
fn hit_target(
  t : @captcha.Target,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Bool {
  x >= 0 && x < w && y >= 0 && y < h && t.contains(x, y)
}

///|
/// Creates a one-shot local puzzle returning a positive handle ID, or `0` on invalid parameters.
#export_name("puzzle_new")
pub fn puzzle_new(
  width : Int32,
  height : Int32,
  quality : Int32,
  salt_latin1 : String,
  seed_latin1 : String,
) -> Int32 {
  let cfg : @captcha.Config = {
    ..@captcha.Config::default(),
    width,
    height,
    quality,
  }
  let salt = @buf.string_latin1_to_bytes(salt_latin1)
  let seed = @buf.string_latin1_to_bytes(seed_latin1)
  let (round, tgts) = (
    @captcha.generate_round(cfg, salt, seed, 0),
    @captcha.targets(cfg, salt, seed, 1),
  ) catch {
    _ => return 0
  }
  let st : PuzzleState = {
    width,
    height,
    tips: round.tips,
    webp: Some(round.webp),
    targets: Some(tgts),
  }
  for i = 0; i < slots.length(); i = i + 1 {
    if slots.unsafe_get(i) is None {
      slots.unsafe_set(i, Some(st))
      return i + 1
    }
  }
  slots.push(Some(st))
  slots.length()
}

///|
/// Returns the SVG prompt string for `index` (`0..2`), or `""` if out of range.
#export_name("puzzle_hint")
pub fn puzzle_hint(id : Int32, index : Int32) -> String {
  match get_slot(id) {
    Some(st) =>
      if index >= 0 && index < st.tips.length() {
        st.tips.unsafe_get(index)
      } else {
        ""
      }
    None => ""
  }
}

///|
/// Transfers and clears the animated WebP bytes encoded as a Latin-1 JS builtin string.
#export_name("puzzle_take_webp")
pub fn puzzle_take_webp(id : Int32) -> String {
  match get_slot(id) {
    Some(st) =>
      match st.webp {
        Some(bytes) => {
          st.webp = None
          @buf.bytes_latin1_to_string(bytes)
        }
        None => ""
      }
    None => ""
  }
}

///|
/// Consumes stored targets on first call and returns `1` if all three `(x, y)` hits match.
#export_name("puzzle_verify")
pub fn puzzle_verify(
  id : Int32,
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
  x2 : Int32,
  y2 : Int32,
) -> Int32 {
  match get_slot(id) {
    Some(st) =>
      match st.targets {
        Some(tgts) => {
          st.targets = None
          if tgts.length() == 3 &&
            hit_target(tgts.unsafe_get(0), x0, y0, st.width, st.height) &&
            hit_target(tgts.unsafe_get(1), x1, y1, st.width, st.height) &&
            hit_target(tgts.unsafe_get(2), x2, y2, st.width, st.height) {
            1
          } else {
            0
          }
        }
        None => 0
      }
    None => 0
  }
}

///|
/// Releases the puzzle slot held by `id`.
#export_name("puzzle_free")
pub fn puzzle_free(id : Int32) -> Unit {
  if id > 0 && id <= slots.length() {
    slots.unsafe_set(id - 1, None)
  }
}

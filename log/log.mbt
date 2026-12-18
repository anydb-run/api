///|
/// Log severity level ordered from most verbose (`Debug`) to disabled (`Off`).
#derive(Eq, Compare, Debug)
pub(all) enum Level {
  Debug
  Info
  Warn
  Error
  Off
}

///|
/// Convert `Level` to its integer severity (`0` for `Debug` .. `4` for `Off`).
pub fn Level::to_int(self : Level) -> Int32 {
  match self {
    Debug => 0
    Info => 1
    Warn => 2
    Error => 3
    Off => 4
  }
}

///|
/// Uppercase display label of `Level`.
pub fn Level::to_string(self : Level) -> String {
  match self {
    Debug => "DEBUG"
    Info => "INFO"
    Warn => "WARN"
    Error => "ERROR"
    Off => "OFF"
  }
}

///|
/// Lowercase label of `Level` (used in JSON logs).
pub fn Level::to_lower(self : Level) -> String {
  match self {
    Debug => "debug"
    Info => "info"
    Warn => "warn"
    Error => "error"
    Off => "off"
  }
}

///|
fn Level::padded(self : Level) -> String {
  match self {
    Debug => "DEBUG"
    Info => "INFO "
    Warn => "WARN "
    Error => "ERROR"
    Off => "OFF  "
  }
}

///|
/// Parse a case-insensitive log level string (`debug`, `info`, `warn`, `warning`, `error`, `off`).
pub fn Level::from_str(s : String) -> Level? {
  let clean = s.trim().to_lower()
  match clean {
    "debug" => Some(Debug)
    "info" => Some(Info)
    "warn" | "warning" => Some(Warn)
    "error" => Some(Error)
    "off" | "none" | "disabled" => Some(Off)
    _ => None
  }
}

///|
pub impl Show for Level with fn output(self, logger) {
  logger.write_string(self.to_string())
}

///|
/// Output encoding format for structured log records.
#derive(Eq, Debug)
pub(all) enum Format {
  Text
  Json
}

///|
/// Parse a case-insensitive log format (`text` or `json`).
pub fn Format::from_str(s : String) -> Format? {
  let clean = s.trim().to_lower()
  match clean {
    "text" | "logfmt" => Some(Text)
    "json" => Some(Json)
    _ => None
  }
}

///|
/// Typed field value inside a structured log record.
#derive(Eq, Debug)
pub(all) enum Val {
  Str(String)
  Int(Int64)
  Float1(Double)
  Bool(Bool)
}

///|
/// Single key-value field attached to a log record.
#derive(Eq, Debug)
pub(all) struct Field {
  key : String
  val : Val
}

///|
/// Create a string log field.
pub fn str(key : String, val : String) -> Field {
  { key, val: Str(val), }
}

///|
/// Create an `Int32` log field.
pub fn int(key : String, val : Int32) -> Field {
  { key, val: Int(val.to_int64()), }
}

///|
/// Create an `Int64` log field.
pub fn int64(key : String, val : Int64) -> Field {
  { key, val: Int(val), }
}

///|
/// Create a `UInt32` log field.
pub fn uint(key : String, val : UInt32) -> Field {
  { key, val: Int(val.to_int64()), }
}

///|
/// Create a `Bool` log field.
pub fn bool(key : String, val : Bool) -> Field {
  { key, val: Bool(val), }
}

///|
/// Format a non-negative duration in milliseconds with exactly 1 decimal place (e.g. `0.3`, `12.0`).
pub fn format_ms(val : Double) -> String {
  let clamped = if val < 0.0 || val != val { 0.0 } else { val }
  let tenths = (clamped * 10.0 + 0.5).to_int64()
  let whole = tenths / 10L
  let frac = tenths % 10L
  "\{whole}.\{frac}"
}

///|
/// Convert elapsed microseconds to milliseconds as `Double`.
pub fn us_to_ms(us : Int64) -> Double {
  if us <= 0L {
    0.0
  } else {
    us.to_double() / 1000.0
  }
}

///|
/// Create a duration field (`ms`) formatted with 1 decimal place.
pub fn ms(val : Double) -> Field {
  { key: "ms", val: Float1(val), }
}

///|
priv struct LogState {
  mut level : Level
  mut format : Format
  mut max_value_len : Int32
  scope_levels : Map[String, Level]
  slow_ms : Map[String, Double]
  mut sink : ((Level, String) -> Unit)?
  mut clock : (() -> Int64)?
}

///|
const DEFAULT_MAX_VALUE_LEN : Int32 = 256

///|
let state : LogState = {
  level: Off,
  format: Text,
  max_value_len: DEFAULT_MAX_VALUE_LEN,
  scope_levels: Map([]),
  slow_ms: Map([]),
  sink: None,
  clock: None,
}

///|
fn parse_nonneg_int64(s : String) -> Int64? {
  let clean = s.trim()
  if clean.is_empty() {
    return None
  }
  let mut acc = 0L
  for ch in clean {
    if ch < '0' || ch > '9' {
      return None
    }
    let d = (ch.to_int() - '0'.to_int()).to_int64()
    if acc > (0x7FFF_FFFF_FFFF_FFFFL - d) / 10L {
      return None
    }
    acc = acc * 10L + d
  }
  Some(acc)
}

///|
fn parse_nonneg_double(s : String) -> Double? {
  let clean = s.trim()
  if clean.is_empty() {
    return None
  }
  let mut int_part = 0.0
  let mut frac_part = 0.0
  let mut frac_scale = 0.1
  let mut seen_dot = false
  let mut seen_digit = false
  for ch in clean {
    if ch == '.' {
      if seen_dot {
        return None
      }
      seen_dot = true
    } else if ch >= '0' && ch <= '9' {
      seen_digit = true
      let d = (ch.to_int() - '0'.to_int()).to_double()
      if !seen_dot {
        int_part = int_part * 10.0 + d
      } else {
        frac_part += d * frac_scale
        frac_scale *= 0.1
      }
    } else {
      return None
    }
  }
  if !seen_digit {
    None
  } else {
    Some(int_part + frac_part)
  }
}

///|
/// Initialize global logging level and format.
pub fn setup(level~ : Level = Info, format~ : Format = Text) -> Unit {
  state.level = level
  state.format = format
}

///|
/// Initialize global logging configuration from environment variables (`LOG_LEVEL`, `LOG_FORMAT`,
/// `LOG_MAX_LEN`, `LOG_SLOW_MS`, `LOG_HTTP_SLOW_MS`, `LOG_RPC_SLOW_MS`, `LOG_PG_SLOW_MS`, `LOG_VK_SLOW_MS`).
pub fn init_from_env(
  env_get : (String) -> String?,
  default_level~ : Level = Info,
  default_format~ : Format = Text,
) -> Unit {
  let level = match env_get("LOG_LEVEL") {
    Some(raw) => Level::from_str(raw).unwrap_or(default_level)
    None => default_level
  }
  let format = match env_get("LOG_FORMAT") {
    Some(raw) => Format::from_str(raw).unwrap_or(default_format)
    None => default_format
  }
  state.level = level
  state.format = format
  if env_get("LOG_MAX_LEN") is Some(raw) &&
    parse_nonneg_int64(raw) is Some(n) &&
    n > 0L &&
    n <= 65536L {
    state.max_value_len = n.to_int()
  }
  if env_get("LOG_SLOW_MS") is Some(raw) && parse_nonneg_double(raw) is Some(v) {
    for scope in ["http", "rpc", "pg", "vk"] {
      state.slow_ms[scope] = v
    }
  }
  for
    pair in [
      ("LOG_HTTP_SLOW_MS", "http"),
      ("LOG_RPC_SLOW_MS", "rpc"),
      ("LOG_PG_SLOW_MS", "pg"),
      ("LOG_VK_SLOW_MS", "vk"),
    ] {
    if env_get(pair.0) is Some(raw) && parse_nonneg_double(raw) is Some(v) {
      state.slow_ms[pair.1] = v
    }
  }
}

///|
/// Reset global logger settings, scope overrides, slow thresholds, sink, and clock to defaults (`Off`).
pub fn reset() -> Unit {
  state.level = Off
  state.format = Text
  state.max_value_len = DEFAULT_MAX_VALUE_LEN
  state.scope_levels.clear()
  state.slow_ms.clear()
  state.sink = None
  state.clock = None
}

///|
/// Set the global minimum log level.
pub fn set_level(level : Level) -> Unit {
  state.level = level
}

///|
/// Return the global minimum log level.
pub fn get_level() -> Level {
  state.level
}

///|
/// Override the minimum log level for a specific `scope` (e.g. `"http"`, `"rpc"`, `"pg"`, `"vk"`).
pub fn set_scope_level(scope : String, level : Level) -> Unit {
  state.scope_levels[scope] = level
}

///|
/// Clear all per-scope level overrides.
pub fn clear_scope_levels() -> Unit {
  state.scope_levels.clear()
}

///|
/// Configure a slow-operation threshold in milliseconds for `scope` (`<= 0.0` disables slow promotion).
pub fn set_slow_ms(scope : String, threshold_ms : Double) -> Unit {
  if threshold_ms <= 0.0 || threshold_ms != threshold_ms {
    state.slow_ms.remove(scope)
  } else {
    state.slow_ms[scope] = threshold_ms
  }
}

///|
/// Return the configured slow-operation threshold in milliseconds for `scope` (`0.0` if unset).
pub fn slow_threshold_ms(scope : String) -> Double {
  state.slow_ms.get(scope).unwrap_or(0.0)
}

///|
/// Set the global log output format (`Text` or `Json`).
pub fn set_format(format : Format) -> Unit {
  state.format = format
}

///|
/// Return the current global log output format.
pub fn get_format() -> Format {
  state.format
}

///|
/// Set the maximum character length for truncated field values.
pub fn set_max_value_len(max_len : Int32) -> Unit {
  state.max_value_len = if max_len > 0 {
    max_len
  } else {
    DEFAULT_MAX_VALUE_LEN
  }
}

///|
/// Install a custom log sink callback receiving `(level, formatted_line)`.
pub fn set_sink(sink : (Level, String) -> Unit) -> Unit {
  state.sink = Some(sink)
}

///|
/// Restore the platform default log sink (`println` on native/js, no-op on wasm).
pub fn reset_sink() -> Unit {
  state.sink = None
}

///|
/// Register a millisecond epoch clock callback used to emit `"ts"` in JSON logs.
pub fn set_clock(clock : () -> Int64) -> Unit {
  state.clock = Some(clock)
}

///|
/// Remove the registered clock callback.
pub fn clear_clock() -> Unit {
  state.clock = None
}

///|
/// Return `true` when `level` is enabled under the global minimum level.
pub fn is_enabled(level : Level) -> Bool {
  state.level != Off && level != Off && level.to_int() >= state.level.to_int()
}

///|
/// Return `true` when `level` is enabled for `scope` (using scope override if configured).
pub fn is_scope_enabled(scope : String, level : Level) -> Bool {
  let effective = state.scope_levels.get(scope).unwrap_or(state.level)
  effective != Off && level != Off && level.to_int() >= effective.to_int()
}

///|
/// Collapse CR/LF/TAB whitespace to spaces and truncate `s` to `max_len` characters (`...` suffix).
pub fn truncate(s : String, max_len~ : Int32 = state.max_value_len) -> String {
  let sb = StringBuilder()
  let mut count = 0
  let mut truncated = false
  for ch in s {
    if max_len > 0 && count >= max_len {
      truncated = true
      break
    }
    let normalized = if ch == '\n' || ch == '\r' || ch == '\t' {
      ' '
    } else {
      ch
    }
    sb.write_char(normalized)
    count += 1
  }
  if truncated {
    sb.write_string("...")
  }
  sb.to_string()
}

///|
fn needs_quotes(s : String) -> Bool {
  if s.is_empty() {
    return true
  }
  for ch in s {
    if ch <= ' ' || ch == '"' || ch == '\\' || ch == '=' {
      return true
    }
  }
  false
}

///|
fn write_text_str(sb : StringBuilder, s : String) -> Unit {
  if !needs_quotes(s) {
    sb.write_string(s)
    return
  }
  sb.write_char('"')
  for ch in s {
    match ch {
      '"' => sb.write_string("\\\"")
      '\\' => sb.write_string("\\\\")
      '\n' => sb.write_string("\\n")
      '\r' => sb.write_string("\\r")
      '\t' => sb.write_string("\\t")
      _ => sb.write_char(ch)
    }
  }
  sb.write_char('"')
}

///|
fn hex_digit(n : Int32) -> Char {
  let v = n & 0xF
  if v < 10 {
    ('0'.to_int() + v).unsafe_to_char()
  } else {
    ('a'.to_int() + v - 10).unsafe_to_char()
  }
}

///|
fn write_json_str(sb : StringBuilder, s : String) -> Unit {
  sb.write_char('"')
  for ch in s {
    let code = ch.to_int()
    match ch {
      '"' => sb.write_string("\\\"")
      '\\' => sb.write_string("\\\\")
      '\n' => sb.write_string("\\n")
      '\r' => sb.write_string("\\r")
      '\t' => sb.write_string("\\t")
      _ if code < 0x20 => {
        sb.write_string("\\u00")
        sb.write_char(hex_digit((code >> 4) & 0xF))
        sb.write_char(hex_digit(code & 0xF))
      }
      _ => sb.write_char(ch)
    }
  }
  sb.write_char('"')
}

///|
/// Format a structured log record into a single line according to the active `Format`.
pub fn format_line(
  level : Level,
  scope : String,
  fields : ArrayView[Field],
) -> String {
  let sb = StringBuilder(capacity=128)
  match state.format {
    Text => {
      sb.write_string(level.padded())
      sb.write_string(" [")
      sb.write_string(scope)
      sb.write_char(']')
      for f in fields {
        sb.write_char(' ')
        sb.write_string(f.key)
        sb.write_char('=')
        match f.val {
          Str(s) => write_text_str(sb, s)
          Int(n) => sb.write_string(n.to_string())
          Float1(v) => sb.write_string(format_ms(v))
          Bool(b) => sb.write_string(if b { "true" } else { "false" })
        }
      }
    }
    Json => {
      sb.write_char('{')
      let mut first = true
      if state.clock is Some(now_fn) {
        sb.write_string("\"ts\":")
        sb.write_string(now_fn().to_string())
        first = false
      }
      if !first {
        sb.write_char(',')
      }
      sb.write_string("\"level\":")
      write_json_str(sb, level.to_lower())
      sb.write_string(",\"scope\":")
      write_json_str(sb, scope)
      for f in fields {
        sb.write_char(',')
        write_json_str(sb, f.key)
        sb.write_char(':')
        match f.val {
          Str(s) => write_json_str(sb, s)
          Int(n) => sb.write_string(n.to_string())
          Float1(v) => sb.write_string(format_ms(v))
          Bool(b) => sb.write_string(if b { "true" } else { "false" })
        }
      }
      sb.write_char('}')
    }
  }
  sb.to_string()
}

///|
/// Emit a structured log record if `level` is enabled for `scope`.
pub fn emit(level : Level, scope : String, fields : ArrayView[Field]) -> Unit {
  if !is_scope_enabled(scope, level) {
    return
  }
  let line = format_line(level, scope, fields)
  match state.sink {
    Some(f) => f(level, line)
    None => default_write(level, line)
  }
}

///|
/// Emit a `Debug` log record in `scope`.
pub fn debug(scope : String, fields : ArrayView[Field]) -> Unit {
  emit(Debug, scope, fields)
}

///|
/// Emit an `Info` log record in `scope`.
pub fn info(scope : String, fields : ArrayView[Field]) -> Unit {
  emit(Info, scope, fields)
}

///|
/// Emit a `Warn` log record in `scope`.
pub fn warn(scope : String, fields : ArrayView[Field]) -> Unit {
  emit(Warn, scope, fields)
}

///|
/// Emit an `Error` log record in `scope`.
pub fn error(scope : String, fields : ArrayView[Field]) -> Unit {
  emit(Error, scope, fields)
}

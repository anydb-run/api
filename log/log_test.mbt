///|
test "levels, scopes, format_ms, and formatting (text & json)" {
  @log.reset()
  defer @log.reset()

  assert_eq(@log.get_level(), Off)
  assert_false(@log.is_enabled(Error))

  assert_eq(@log.format_ms(0.0), "0.0")
  assert_eq(@log.format_ms(0.04), "0.0")
  assert_eq(@log.format_ms(0.06), "0.1")
  assert_eq(@log.format_ms(0.26), "0.3")
  assert_eq(@log.format_ms(1.25), "1.3")
  assert_eq(@log.format_ms(-1.0), "0.0")
  assert_eq(@log.format_ms(@log.us_to_ms(340L)), "0.3")
  assert_eq(@log.format_ms(@log.us_to_ms(1250L)), "1.3")

  let lines : Array[(@log.Level, String)] = []
  @log.set_sink((lv, line) => lines.push((lv, line)))
  @log.setup(level=Info, format=Text)

  @log.debug("http", [@log.str("ignored", "yes")])
  assert_eq(lines.length(), 0)

  @log.info("http", [
    @log.str("method", "GET"),
    @log.str("path", "/health"),
    @log.str("msg", "hello \"world\"\nline2"),
    @log.int("status", 200),
    @log.bool("ok", true),
    @log.ms(3.24),
  ])
  assert_eq(lines.length(), 1)
  assert_eq(lines[0].0, Info)
  assert_eq(
    lines[0].1,
    "INFO  [http] method=GET path=/health msg=\"hello \\\"world\\\"\\nline2\" status=200 ok=true ms=3.2",
  )

  // Scope override enables Debug for "pg" while global stays Info
  @log.set_scope_level("pg", Debug)
  @log.debug("pg", [@log.str("sql", "SELECT 1")])
  @log.debug("vk", [@log.str("cmd", "PING")])
  assert_eq(lines.length(), 2)
  assert_eq(lines[1].0, Debug)

  // JSON format + clock + control character escaping + Float1 ms
  lines.clear()
  @log.set_format(Json)
  @log.set_clock(() => 1700000000000L)
  @log.warn("rpc", [
    @log.str("fn", "todo.add"),
    @log.str("ctrl", "a\u0007b\\c"),
    @log.uint("id", 42U),
    @log.int64("n", 99L),
    @log.ms(0.41),
  ])
  assert_eq(lines.length(), 1)
  assert_eq(
    lines[0].1,
    "{\"ts\":1700000000000,\"level\":\"warn\",\"scope\":\"rpc\",\"fn\":\"todo.add\",\"ctrl\":\"a\\u0007b\\\\c\",\"id\":42,\"n\":99,\"ms\":0.4}",
  )
}

///|
test "truncate, init_from_env, slow promotion, and event helpers" {
  @log.reset()
  defer @log.reset()

  assert_eq(@log.truncate("a\nb\tc", max_len=10), "a b c")
  assert_eq(@log.truncate("abcdef", max_len=4), "abcd...")

  let env : Map[String, String] = Map([
    ("LOG_LEVEL", "info"),
    ("LOG_FORMAT", "text"),
    ("LOG_MAX_LEN", "16"),
    ("LOG_HTTP_SLOW_MS", "50"),
    ("LOG_PG_SLOW_MS", "0.5"),
  ])
  @log.init_from_env(k => env.get(k))
  assert_eq(@log.get_level(), Info)
  assert_eq(@log.get_format(), Text)
  assert_eq(@log.slow_threshold_ms("http"), 50.0)
  assert_eq(@log.slow_threshold_ms("pg"), 0.5)
  assert_eq(@log.slow_threshold_ms("vk"), 0.0)

  let out : Array[(@log.Level, String)] = []
  @log.set_sink((lv, line) => out.push((lv, line)))

  @log.log_http(
    meth="GET",
    path="/health",
    status=200,
    peer_ip="127.0.0.1",
    duration_ms=55.2,
  )
  @log.log_http(meth="GET", path="/missing", status=404, duration_ms=1.0)
  @log.log_http(meth="POST", path="/boom", status=500, duration_ms=2.3)
  @log.log_rpc(
    path="/todo",
    func_name="todo.add",
    func_id=2U,
    call_id=1U,
    args="{title: \"write docs\"}",
    state="ok",
    state_code=0,
    ok=true,
    peer_ip="127.0.0.1",
    duration_ms=4.1,
  )
  @log.log_rpc(
    path="/todo",
    func_name="todo.add",
    func_id=2U,
    call_id=2U,
    state="business error",
    state_code=3,
    ok=false,
    err="EmptyTitle",
    duration_ms=0.8,
  )
  @log.log_rpc(
    path="/todo",
    func_name="todo.boom",
    func_id=9U,
    call_id=3U,
    state="internal",
    state_code=103,
    ok=false,
    duration_ms=5.0,
  )
  @log.log_pg(
    host="127.0.0.1:5432",
    db="demo",
    sql="SELECT * FROM very_long_table_name",
    params="[$1=\"alice\"]",
    ok=true,
    duration_ms=0.6,
  )
  @log.log_vk(
    host="127.0.0.1:6379",
    cmd="SET",
    args="k v",
    ok=false,
    err="ERR readonly",
    duration_ms=7.0,
  )

  assert_eq(out.length(), 8)
  assert_eq(out[0].0, Warn)
  assert_true(out[0].1.contains("ms=55.2"))
  assert_true(out[0].1.contains("slow=true"))
  assert_eq(out[1].0, Warn)
  assert_true(out[1].1.contains("ok=false"))
  assert_true(out[1].1.contains("ms=1.0"))
  assert_eq(out[2].0, Error)
  assert_eq(out[3].0, Info)
  assert_true(out[3].1.contains("fn=todo.add"))
  assert_true(out[3].1.contains("ms=4.1"))
  assert_eq(out[4].0, Warn)
  assert_true(out[4].1.contains("err=EmptyTitle"))
  assert_true(out[4].1.contains("ms=0.8"))
  assert_eq(out[5].0, Error)
  assert_eq(out[6].0, Warn)
  assert_true(out[6].1.contains("ms=0.6"))
  assert_true(out[6].1.contains("slow=true"))
  assert_true(out[6].1.contains("..."))
  assert_eq(out[7].0, Error)
  assert_true(out[7].1.contains("cmd=SET"))
  assert_true(out[7].1.contains("ms=7.0"))
}

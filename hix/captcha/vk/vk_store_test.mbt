///|
fn run_async(f : async () -> Unit noraise) -> Unit = "%async.run"

///|
fn[T] block_on(
  f : async () -> T raise @cap_core.CaptchaError,
) -> T raise @cap_core.CaptchaError {
  let mut out : T? = None
  let mut err : @cap_core.CaptchaError? = None
  run_async(() => {
    try {
      out = Some(f())
    } catch {
      e => err = Some(e)
    }
  })
  match err {
    Some(e) => raise e
    None =>
      match out {
        Some(v) => v
        None => abort("async call did not resolve")
      }
  }
}

///|
priv struct MockVkExec {
  cmds : Array[Array[@vk_proto.Arg]]
  mut next_resp : @vk_proto.Resp
  mut fail_err : @vk_client.VkError?
}

///|
impl @vk_client.Executor for MockVkExec with fn cmd(self, args) {
  let rec : Array[@vk_proto.Arg] = Array(capacity=args.length())
  for a in args {
    rec.push(a.to_arg())
  }
  self.cmds.push(rec)
  match self.fail_err {
    Some(e) => raise e
    None => self.next_resp
  }
}

///|
impl @vk_client.Executor for MockVkExec with fn pipeline(self, batch) {
  let out : Array[@vk_proto.Resp] = Array(capacity=batch.length())
  for args in batch {
    out.push(@vk_client.Executor::cmd(self, args))
  }
  out
}

///|
test "vk_captcha_store put, del, custom prefix, and error conversion" {
  let exec : MockVkExec = { cmds: [], next_resp: Simple("OK"), fail_err: None, }
  let store = @vk.VkCaptchaStore(exec)
  let seed = b"\x00\x0f\xa1\xb2"
  try! block_on(() => @cap_core.Store::put(store, seed, ttl_s=120))
  assert_eq(exec.cmds.length(), 1)
  assert_eq(exec.cmds[0], [
    Text("SET"),
    Text("cap:000fa1b2"),
    Text("1"),
    Text("EX"),
    Int(120L),
  ])

  exec.next_resp = Int(1L)
  assert_true(try! block_on(() => @cap_core.Store::del(store, seed)))
  exec.next_resp = Int(0L)
  assert_false(try! block_on(() => @cap_core.Store::del(store, seed)))
  assert_eq(exec.cmds[1], [Text("DEL"), Text("cap:000fa1b2")])

  let custom = @vk.VkCaptchaStore(exec, prefix="c2:")
  exec.next_resp = Simple("OK")
  try! block_on(() => @cap_core.Store::put(custom, seed, ttl_s=60))
  assert_eq(exec.cmds[3][1], Text("c2:000fa1b2"))

  exec.fail_err = Some(Transport("down"))
  let put_err : Result[Unit, @cap_core.CaptchaError] = Ok(
    block_on(() => @cap_core.Store::put(store, seed, ttl_s=10)),
  ) catch {
    e => Err(e)
  }
  assert_eq(put_err, Err(StoreError("down")))
  let del_err : Result[Bool, @cap_core.CaptchaError] = Ok(
    block_on(() => @cap_core.Store::del(store, seed)),
  ) catch {
    e => Err(e)
  }
  assert_eq(del_err, Err(StoreError("down")))
}

///|
/// `close_graceful` writes a `Terminate` frame before closing an idle client.
async fn test_pg_close_graceful() -> Unit {
  let (c, s) = @mock.mock_pipe_pair()
  let got : Ref[Bytes] = { val: b"", }
  @exec.with_task_group() <| tg => {
    tg.spawn_bg(no_wait=true, () => {
      defer s.close()
      let _ = s.read() catch { _ => return }
      s.write(encode_auth_ok() + b"Z\x00\x00\x00\x05I")
      for ;; {
        let chunk = s.read() catch { _ => break }
        match chunk {
          Some(b) => got.val = got.val + b
          None => break
        }
      }
    })
    let client = @pg.Client::connect_with(
      c,
      Config("127.0.0.1", database="demo"),
    )
    client.close_graceful()
    assert_true(client.is_closed())
    @exec.sleep(10)
  }
  assert_eq(got.val, b"X\x00\x00\x00\x04")
}

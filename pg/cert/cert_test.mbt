///|
test "empty query result keeps current credentials and closes the database connection" {
  @exec.run_test(() => {
    let (client, server) = @mock.mock_pipe()
    defer server.close()
    let dialer = @mock.MockDialer((_, _, _, _) => client)
    let cfg = @pg.Config(
      "localhost",
      database="test",
      username=Some("test"),
      dialer=Some(dialer),
    )
    let loader = @cert.Loader::new(
      cfg, "SELECT chain, key FROM certificates WHERE host = $1",
    )
    @exec.with_task_group(tg => {
      tg.spawn_bg(() => {
        assert_true(server.read() is Some(_))
        server.write(@pg_proto.encode_frame(b'R', b"\x00\x00\x00\x00"))
        server.write(@pg_proto.encode_frame(b'Z', b"I"))
        let query = server.read().unwrap()
        assert_true(@utf8.decode_lossy(query).contains("app.example.test"))
        server.write(@pg_proto.encode_frame(b'C', b"SELECT 0\x00"))
        server.write(@pg_proto.encode_frame(b'Z', b"I"))
        assert_true(server.read() is Some(msg) && msg[0] == b'X')
      })
      assert_true(
        @tls.CertLoader::load(loader, "app.example.test", None) is None,
      )
    })
  })
}

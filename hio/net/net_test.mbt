///|
test "NetError::message and TlsMode conversions" {
  let e1 : @net.NetError = ConnectFailed("refused")
  assert_eq(e1.message(), "refused")
  let e2 : @net.NetError = Closed
  assert_eq(e2.message(), "connection closed")
  assert_eq(@net.TlsMode::Off.to_int(), 0)
  assert_eq(@net.TlsMode::On.to_int(), 1)
  assert_eq(@net.TlsMode::StartTls.to_int(), 2)
  assert_eq(@net.TlsMode::from_int(1), On)
  assert_eq(@net.TlsMode::from_int(2), StartTls)
  assert_eq(@net.TlsMode::from_int(99), Off)
}

///|
test "pg error is_transport classification" {
  assert_true(PgError::Closed.is_transport())
  assert_true(PgError::Transport("eof").is_transport())
  assert_false(PgError::Timeout.is_transport())
  assert_false(PgError::Auth("bad pass").is_transport())
}

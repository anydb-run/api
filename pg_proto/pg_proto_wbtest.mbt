///|
test "parse_error extracts SQLSTATE and fields" {
  let payload = b"SERROR\x00VERROR\x00C23505\x00Mduplicate key\x00DKey exists\x00nusers_pkey\x00\x00"
  let err = parse_error(payload)
  assert_eq(err.code, "23505")
  assert_eq(err.message, "duplicate key")
  assert_eq(err.detail, Some("Key exists"))
  assert_eq(err.constraint, Some("users_pkey"))
}

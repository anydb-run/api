///|
test "scram-sha-256 RFC 7677 vector, sasl_escape, and SaltedCache" {
  assert_eq(@scram.sasl_escape("alice"), "alice")
  assert_eq(@scram.sasl_escape("a=b,c=d"), "a=3Db=2Cc=3Dd")

  let cache = @scram.SaltedCache(capacity=4)
  assert_eq(cache.length(), 0)
  let (st1, first_msg) = @scram.start("pencil", nonce="rOprNGfwEbeRWgbNEkqO")
  assert_eq(first_msg, "n,,n=,r=rOprNGfwEbeRWgbNEkqO")
  let server_first = "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
  let (st2, client_final) = st1.step(server_first, cache~)
  let expected_final = "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=qvT2SWdEH5Q06albL+hjSYuUhCG7VndFyzIb7CK4n9k="
  assert_eq(client_final, expected_final)
  assert_eq(cache.length(), 1)
  assert_true(st2.verify("v=3HO6Qt1M4MKJrmlKaoOqLAI0/0TV0HZe7J9H3MBtSOg="))
  assert_false(st2.verify("v=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))

  // Second run hits SaltedCache and produces identical proof
  let (st1b, _) = @scram.start("pencil", nonce="rOprNGfwEbeRWgbNEkqO")
  let (_, client_final_cached) = st1b.step(server_first, cache~)
  assert_eq(client_final_cached, expected_final)
  cache.clear()
  assert_eq(cache.length(), 0)
}

///|
test "scram-sha-256 error cases" {
  let (st1, _) = @scram.start("secret", nonce="abc123")
  let bad_nonce = try {
    ignore(st1.step("r=wrongnonce,s=AAAA,i=4096"))
    false
  } catch {
    InvalidNonce(_) => true
    _ => false
  }
  assert_true(bad_nonce)

  let bad_iter = try {
    ignore(st1.step("r=abc123srv,s=AAAA,i=999999", max_iterations=10000))
    false
  } catch {
    InvalidIterations(999999) => true
    _ => false
  }
  assert_true(bad_iter)

  let (_, _) = @scram.start("secret", username="user=1,test", nonce="xyz")
  let (s1, _) = @scram.start("secret", nonce="xyz")
  let (s2, _) = s1.step("r=xyz123,s=AAAA,i=1")
  let srv_err = try {
    ignore(s2.verify("e=invalid-proof"))
    false
  } catch {
    ServerError(_) => true
    _ => false
  }
  assert_true(srv_err)

  // Reject duplicate attributes, empty salt, and m= in server-final
  for bad_msg in ["r=xyz123,r=xyz456,s=AAAA,i=1", "r=xyz123,s=,i=1"] {
    let bad = try {
      ignore(s1.step(bad_msg))
      false
    } catch {
      InvalidMessage(_) => true
      _ => false
    }
    assert_true(bad)
  }
  let bad_final = try {
    ignore(s2.verify("m=ext,v=AAAA"))
    false
  } catch {
    InvalidMessage(_) => true
    _ => false
  }
  assert_true(bad_final)
}

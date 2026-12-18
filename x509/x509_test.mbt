///|
test "bad paths and malformed chains fail closed" {
  assert_true(@x509.TrustStore::from_pem_file("") is None)
  assert_true(@x509.TrustStore::from_pem_file("x\u0000y") is None)
  if @x509.TrustStore::system() is Some(store) {
    assert_false(store.verify("localhost", [b"\x30\x00"]))
    assert_false(store.verify("localhost", []))
  }
}

///|
/// Public test certificates, valid 2020–2099. The P-521 root signs an RSA
/// intermediate with SHA-512. That intermediate signs the P-384 TLS leaf
/// using PSS with SHA-384. No private keys are needed for verification.
test "mixed algorithms, alternate intermediates, wildcard and trust isolation" {
  let pem =
    #|-----BEGIN CERTIFICATE-----
    #|MIIB2zCCATygAwIBAgIBATAKBggqhkjOPQQDBDAQMQ4wDAYDVQQDEwV0ZXN0MTAgFw0yMDAxMDEw
    #|MDAwMDBaGA8yMDk5MDEwMTAwMDAwMFowEDEOMAwGA1UEAxMFdGVzdDEwgZswEAYHKoZIzj0CAQYF
    #|K4EEACMDgYYABADv7DmQKN6KMFO/7VHY0LkTl3Iq1uM+7O9eAZDiHQszYxRPcfvH9na5hlug3Evf
    #|vkeiKrkDLLq0iCV880sU+YNyRgC+vaHn3T1xOm+9/X7eiaV/l8Q/2eOnvw1FJngviNNwDhbMK+2g
    #|GYQOZd7R2S6EKaquosSydYQSNez6Ou5HffP+5KNCMEAwDgYDVR0PAQH/BAQDAgIEMA8GA1UdEwEB
    #|/wQFMAMBAf8wHQYDVR0OBBYEFLaxkzke7zu6rWFmmuAAlznK/Uf4MAoGCCqGSM49BAMEA4GMADCB
    #|iAJCAVLZjBB3fxpK3bEHi1GOJa4TlanwK2kOo35Zg7G6LWM4p57XdrJ1jdk9cke66JP9d5mPsWP2
    #|RDt8sAM2bZZq02/3AkIAp9kpBhyuiOkZbrQxh67GXHFsrERnq4u0KtCYL0znQ8Np+GWRaBTWObuX
    #|A1lBIolWSDw/B6wxbgQFNkEWnFFrMFA=
    #|-----END CERTIFICATE-----
  let issuer_text =
    #|MIICgzCCAeWgAwIBAgIBAjAKBggqhkjOPQQDBDAQMQ4wDAYDVQQDEwV0ZXN0MTAgFw0yMDAxMDEw
    #|MDAwMDBaGA8yMDk5MDEwMTAwMDAwMFowEDEOMAwGA1UEAxMFdGVzdDIwggEiMA0GCSqGSIb3DQEB
    #|AQUAA4IBDwAwggEKAoIBAQDbq3PyuPHjFTXqwIctSZ/8Ezq46th4LYvV54oZAPrIUjQxQabIqaRk
    #|3POEsRFA4dlmez0xdYQahF8irD3m5tJiFdTcvlIDeR75EtMLiG7bmn9Vo1Oo7xoRpvs+XF9OFZSF
    #|dFtgOLekqIqjlhi0sQOI3Y378Z1X97+r/TcR8uY63kR67syRyCMMcmHnW5lbCRbVy7e2L89qnu23
    #|Im+tXI6F3/5k1DCkQ0MzVkRsT2r3kYfjKTQ+9MvRrEhf3tTRecwiX0MHbJKA8Q+o/lOdqPmpVKAx
    #|nNHa6I7kgSM1sLaNJk2gs0LO0FJvMy2BaE4kIX49pQLHuDoAtE+fZ3YsRTs5AgMBAAGjYzBhMA4G
    #|A1UdDwEB/wQEAwICBDAPBgNVHRMBAf8EBTADAQH/MB0GA1UdDgQWBBSvnLRAuwPWm2qj0mfAdJ+v
    #|/fNFRTAfBgNVHSMEGDAWgBS2sZM5Hu87uq1hZprgAJc5yv1H+DAKBggqhkjOPQQDBAOBiwAwgYcC
    #|QgHK49W+IdlZdZ2LneDPpSlECbB9wTSHTZyMLB/96W5I5p+YBOqGSQgLPXXj31BI8nerj6XSpWD3
    #|21lHXa0+ieO02wJBGdWJM6Q3n+JAXXwLaPsogOPdw8koLZ/UU5M9BuTa8AeLLpEndOk1DxLwgkJm
    #|/eje5iebaVxiLzgHYNGKSBOATE8=
  let issuer = @base64.decode(issuer_text, ignore_whitespace=true)
  let leaf_text =
    #|MIIC0zCCAYegAwIBAgIBAzBBBgkqhkiG9w0BAQowNKAPMA0GCWCGSAFlAwQCAgUAoRwwGgYJKoZI
    #|hvcNAQEIMA0GCWCGSAFlAwQCAgUAogMCATAwEDEOMAwGA1UEAxMFdGVzdDIwIBcNMjAwMTAxMDAw
    #|MDAwWhgPMjA5OTAxMDEwMDAwMDBaMBAxDjAMBgNVBAMTBXRlc3QzMHYwEAYHKoZIzj0CAQYFK4EE
    #|ACIDYgAEvtxAIZ+YIgOYTHgpJunfTYi0ODR0cQLMQKHewlZiI49Z+ykKvoQq8k0XMIg0t5TyqakV
    #|lwT593tL/Pz6APrIg1g7SHerh6a6IiyMnfbsvX2FuI68BqWh5NrZRiLltvVuo3wwejAOBgNVHQ8B
    #|Af8EBAMCB4AwEwYDVR0lBAwwCgYIKwYBBQUHAwEwDAYDVR0TAQH/BAIwADAfBgNVHSMEGDAWgBSv
    #|nLRAuwPWm2qj0mfAdJ+v/fNFRTAkBgNVHREEHTAbgglsb2NhbGhvc3SCDioudGVzdC5leGFtcGxl
    #|MEEGCSqGSIb3DQEBCjA0oA8wDQYJYIZIAWUDBAICBQChHDAaBgkqhkiG9w0BAQgwDQYJYIZIAWUD
    #|BAICBQCiAwIBMAOCAQEAU8d9nWzrdohnHuXnJ9LC/XJbWMqfEYY4k+IpzXulJndODK8tfOywiuxj
    #|o2Ci994EMOV5JxJB718ZLE7xvWV9x1mVDhMswgi6LjUTL2McJOvvFb1JL2WLg2gVlZFRkMYtr8+G
    #|ua4vf9uK+QzC5CdQ+QMI1xNcs0kExiH07afSetNGyErjegzOa7MxbKF6VoHP5x44+/0XtNmyhSQx
    #|qFjfB96lYc3wuFzZkcrtHYbeRdZs6sX/xr1O9VbvOk12Uvvf28nvaFHJDMEmZcKGgcYiVVDJls6P
    #|rZA5DXZzggifymG6VHwqYzcLJQmX8emI8rhLAM7isckbStD5v2qO5+aYrg==
  let leaf = @base64.decode(leaf_text, ignore_whitespace=true)
  let roots = @x509.TrustStore::from_pem(pem + "\n" + pem).unwrap()
  assert_eq(roots.root_count(), Some(1))
  assert_eq(roots.skipped(), 0)
  assert_true(roots.verify("localhost", [leaf, issuer]))
  assert_true(roots.verify("localhost", [leaf, leaf, issuer]))
  assert_false(roots.verify("a..test.example", [leaf, issuer]))
  assert_false(roots.verify("*.test.example", [leaf, issuer]))
  assert_false(
    roots.verify("localhost", Array::make(@x509.max_chain_length + 1, leaf)[:]),
  )
  assert_true(roots.verify("API.Test.example", [leaf, issuer]))
  assert_false(roots.verify("a.b.test.example", [leaf, issuer]))
  assert_false(roots.verify("localhost", [leaf]))
  assert_false(roots.verify("localhost", [issuer, leaf]))
  assert_false(@x509.empty.verify("localhost", [leaf, issuer]))
  let bad = FixedArray::make(leaf.length(), b'\x00')
  bad.blit_from_bytesview(0, leaf)
  bad[leaf.length() - 1] = bad[leaf.length() - 1] ^ b'\x01'
  assert_false(
    roots.verify("localhost", [bad.unsafe_reinterpret_as_bytes(), issuer]),
  )
}

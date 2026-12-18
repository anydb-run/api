///|
test "bench HTTP compression headers" (b : @bench.T) {
  let h = @base.Headers::from_array([
    ("Host", "localhost"),
    ("Connection", "keep-alive"),
    ("User-Agent", "mobile"),
    ("Accept", "*/*"),
    ("Accept-Language", "zh-CN"),
    ("Cache-Control", "no-cache"),
  ])
  b.bench(name="no coding", () => b.keep(@compress.negotiate_zstd(h)))
  h.append("Accept-Encoding", "gzip, deflate, br, zstd")
  b.bench(name="browser", () => b.keep(@compress.negotiate_zstd(h)))
  h.set("Accept-Encoding", "gzip, zstd;q=0.95, identity;q=0.2")
  b.bench(name="weighted", () => b.keep(@compress.negotiate_zstd(h)))
  let resp = @base.Headers::from_array([
    ("Content-Type", "application/octet-stream"),
    ("Cache-Control", "private"),
    ("ETag", "v1"),
    ("Content-Length", "4096"),
    ("Vary", "Origin, Accept-Encoding"),
  ])
  b.bench(name="binary policy and Vary", () => {
    b.keep(@compress.is_head_eligible(Get, 200, resp))
    @compress.ensure_vary_accept_encoding(resp)
  })
}

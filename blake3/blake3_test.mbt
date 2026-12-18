///|
fn pattern_bytes(len : Int32) -> Bytes {
  Bytes::makei(len, i => (i % 251).to_byte())
}

///|
let vec_key : Bytes = b"whats the Elvish word for friend"

///|
let vec_ctx : String = "BLAKE3 2019-12-27 16:29:52 test vectors context"

///|
test "official test vectors across chunk and batch boundaries" {
  let cases : Array[(Int32, String, String, String)] = [
    (
      0, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262", "92b2b75604ed3c761f9d6f62392c8a9227ad0ea3f09573e783f1498a4ed60d26",
      "2cc39783c223154fea8dfb7c1b1660f2ac2dcbd1c1de8277b0b0dd39b7e50d7d",
    ),
    (
      128, "f17e570564b26578c33bb7f44643f539624b05df1a76c81f30acd548c44b45ef", "b04fe15577457267ff3b6f3c947d93be581e7e3a4b018679125eaf86f6a628ec",
      "81720f34452f58a0120a58b6b4608384b5c51d11f39ce97161a0c0e442ca0225",
    ),
    (
      129, "683aaae9f3c5ba37eaaf072aed0f9e30bac0865137bae68b1fde4ca2aebdcb12", "d4a64dae6cdccbac1e5287f54f17c5f985105457c1a2ec1878ebd4b57e20d38f",
      "938d2d4435be30eafdbb2b7031f7857c98b04881227391dc40db3c7b21f41fc1",
    ),
    (
      1023, "10108970eeda3eb932baac1428c7a2163b0e924c9a9e25b35bba72b28f70bd11", "c951ecdf03288d0fcc96ee3413563d8a6d3589547f2c2fb36d9786470f1b9d6e",
      "74a16c1c3d44368a86e1ca6df64be6a2f64cce8f09220787450722d85725dea5",
    ),
    (
      1024, "42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7", "75c46f6f3d9eb4f55ecaaee480db732e6c2105546f1e675003687c31719c7ba4",
      "7356cd7720d5b66b6d0697eb3177d9f8d73a4a5c5e968896eb6a689684302706",
    ),
    (
      1025, "d00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444", "357dc55de0c7e382c900fd6e320acc04146be01db6a8ce7210b7189bd664ea69",
      "effaa245f065fbf82ac186839a249707c3bddf6d3fdda22d1b95a3c970379bcb",
    ),
    (
      2048, "e776b6028c7cd22a4d0ba182a8bf62205d2ef576467e838ed6f2529b85fba24a", "879cf1fa2ea0e79126cb1063617a05b6ad9d0b696d0d757cf053439f60a99dd1",
      "7b2945cb4fef70885cc5d78a87bf6f6207dd901ff239201351ffac04e1088a23",
    ),
    (
      2049, "5f4d72f40d7a5f82b15ca2b2e44b1de3c2ef86c426c95c1af0b6879522563030", "9f29700902f7c86e514ddc4df1e3049f258b2472b6dd5267f61bf13983b78dd5",
      "2ea477c5515cc3dd606512ee72bb3e0e758cfae7232826f35fb98ca1bcbdf273",
    ),
    (
      3072, "b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2", "044a0e7b172a312dc02a4c9a818c036ffa2776368d7f528268d2e6b5df191770",
      "050df97f8c2ead654d9bb3ab8c9178edcd902a32f8495949feadcc1e0480c46b",
    ),
    (
      3073, "7124b49501012f81cc7f11ca069ec9226cecb8a2c850cfe644e327d22d3e1cd3", "68dede9bef00ba89e43f31a6825f4cf433389fedae75c04ee9f0cf16a427c95a",
      "72613c9ec9ff7e40f8f5c173784c532ad852e827dba2bf85b2ab4b76f7079081",
    ),
    (
      4096, "015094013f57a5277b59d8475c0501042c0b642e531b0a1c8f58d2163229e969", "",
      "",
    ),
  ]
  for item in cases {
    let (len, exp_h, exp_k, exp_d) = item
    let data = pattern_bytes(len)
    let h = @blake3.hash(data)
    assert_eq(@crypto.hex_encode(h), exp_h)
    let view : BytesView = data
    assert_eq(@blake3.hash(view), h)

    // Streaming Hasher parity
    let sr = try! @blake3.Hasher()
    let mut off = 0
    while off < len {
      let step = if len - off > 137 { 137 } else { len - off }
      sr.update(data[off:off + step])
      off += step
    }
    assert_eq(sr.finalize(), h)

    if exp_k != "" {
      let kh = try! @blake3.keyed_hash(vec_key, data)
      assert_eq(@crypto.hex_encode(kh), exp_k)
      let ks = try! @blake3.Hasher::keyed(vec_key)
      ks.update(data)
      assert_eq(ks.finalize(), kh)
    }
    if exp_d != "" {
      let dh = @blake3.derive_key(vec_ctx, data)
      assert_eq(@crypto.hex_encode(dh), exp_d)
      let ds = try! @blake3.Hasher::derive_key(vec_ctx)
      ds.update(data)
      assert_eq(ds.finalize(), dh)
    }
  }
  assert_eq(@blake3.empty_hash().length(), @blake3.OUT_LEN)
  // Official 131-byte XOF vector for 4096-byte input
  let data_4096 = pattern_bytes(4096)
  let xof = try! @blake3.hash_xof(data_4096, 131)
  assert_eq(
    @crypto.hex_encode(xof),
    "015094013f57a5277b59d8475c0501042c0b642e531b0a1c8f58d2163229e9690289e9409ddb1b99768eafe1623da896faf7e1114bebeadc1be30829b6f8af707d85c298f4f0ff4d9438aef948335612ae921e76d411c3a9111df62d27eaf871959ae0062b5492a0feb98ef3ed4af277f5395172dbe5c311918ea0074ce0036454f620",
  )
  let hx = try! @blake3.Hasher()
  hx.update(data_4096)
  assert_eq(try! hx.finalize_xof(131), xof)
}

///|
test "large tree sizes across SIMD batch_chunk boundaries" {
  // 64 KiB = 1 full 64-chunk SIMD batch
  // 70 KiB = 64-chunk batch + 4-chunk SIMD + 2 scalar chunks
  // 200 KiB = 3 full batches + 8 chunks
  for n in [0, 63, 64, 65, 4097, 65536, 71680, 204800] {
    let data = pattern_bytes(n)
    let h = @blake3.hash(data)
    let st = try! @blake3.Hasher()
    st.update(data)
    assert_eq(st.finalize(), h)
    // Verify hash_xof(32) matches hash
    assert_eq(try! @blake3.hash_xof(data, 32), h)
  }
}

///|
test "b3_tree 1 MiB block sub-hashes, part_hash, Merger, and Hasher::with_callback" {
  let bs = @blake3.MIN_SIZE
  let input = pattern_bytes(2 * bs + 131)
  for total in [bs, 2 * bs, 2 * bs + 131] {
    let data = input[:total]
    let expected_root = @blake3.hash(data)
    let (root_from_blocks, block_li) = try! @blake3.hash_blocks(data)
    assert_eq(root_from_blocks, expected_root)

    let cb_offs : Array[Int64] = []
    let cb_lens : Array[Int32] = []
    let cb_hashes : Array[Bytes] = []
    let st = try! @blake3.Hasher::with_callback((off, len, h) => {
      cb_offs.push(off)
      cb_lens.push(len)
      cb_hashes.push(h)
    })
    // Feed in uneven chunks across block boundaries
    let mut pos = 0
    while pos < total {
      let step = if total - pos > 100_003 { 100_003 } else { total - pos }
      st.update(data[pos:pos + step])
      pos += step
    }
    assert_eq(st.finalize(), expected_root)
    assert_eq(cb_hashes, block_li)

    // Verify independent part_hash matches every block sub-hash
    let is_only = total <= bs
    let merger = @blake3.Merger()
    let mut idx = 0
    let mut off = 0
    while off < total {
      let blen = if total - off > bs { bs } else { total - off }
      assert_eq(cb_offs[idx], off.to_int64())
      assert_eq(cb_lens[idx], blen)
      let blk_bytes = data[off:off + blen]
      let ph = try! @blake3.part_hash(off.to_int64(), is_only, blk_bytes)
      assert_eq(ph, block_li[idx])
      try! merger.push(ph)
      off += blen
      idx += 1
    }
    assert_eq(merger.count(), idx.to_int64())
    assert_eq(merger.finalize(), expected_root)
    assert_eq(try! @blake3.merge_root(block_li), expected_root)
  }
}

///|
test "hash_uint64_block matches full hash first 8 bytes LE" {
  let msg = pattern_bytes(60)
  let h = @blake3.hash(msg)
  let expected_u64 = h[0].to_uint64() |
    (h[1].to_uint64() << 8) |
    (h[2].to_uint64() << 16) |
    (h[3].to_uint64() << 24) |
    (h[4].to_uint64() << 32) |
    (h[5].to_uint64() << 40) |
    (h[6].to_uint64() << 48) |
    (h[7].to_uint64() << 56)
  fn rd(b : Bytes, off : Int32) -> UInt32 {
    let mut w = 0U
    for i = 0; i < 4; i = i + 1 {
      if off + i < b.length() {
        w = w | (b[off + i].to_uint() << (i * 8))
      }
    }
    w
  }
  let got = @blake3.hash_uint64_block(
    rd(msg, 0),
    rd(msg, 4),
    rd(msg, 8),
    rd(msg, 12),
    rd(msg, 16),
    rd(msg, 20),
    rd(msg, 24),
    rd(msg, 28),
    rd(msg, 32),
    rd(msg, 36),
    rd(msg, 40),
    rd(msg, 44),
    rd(msg, 48),
    rd(msg, 52),
    rd(msg, 56),
    rd(msg, 60),
    60,
  )
  assert_eq(got, expected_u64)
}

///|
test "error handling and reset" {
  let bad_bs = try {
    let _ = @blake3.hash_blocks(b"abc", block_size=1024)
    false
  } catch {
    InvalidBlockSize => true
    _ => false
  }
  assert_true(bad_bs)

  let bad_bs_pow = try {
    let _ = @blake3.hash_blocks(b"abc", block_size=3 * @blake3.MIN_SIZE)
    false
  } catch {
    InvalidBlockSize => true
    _ => false
  }
  assert_true(bad_bs_pow)

  let bad_off = try {
    let _ = @blake3.part_hash(123L, false, b"abc")
    false
  } catch {
    InvalidOffset => true
    _ => false
  }
  assert_true(bad_off)

  let bad_key = try {
    let _ = @blake3.keyed_hash(b"short", b"abc")
    false
  } catch {
    InvalidLength => true
    _ => false
  }
  assert_true(bad_key)

  let bad_merge = try {
    let _ = @blake3.merge_root([b"short"])
    false
  } catch {
    InvalidLength => true
    _ => false
  }
  assert_true(bad_merge)

  let h = try! @blake3.Hasher()
  h.update(b"dirty")
  assert_false(h.is_empty())
  h.reset()
  assert_true(h.is_empty())
  assert_eq(h.finalize(), @blake3.empty_hash())
}

///|
test "Merger SIMD reduction and count() across > 64 digests" {
  let leaves : Array[Bytes] = Array::makei(131, i => {
    @blake3.hash(Bytes::makei(32, j => ((i * 37 + j * 13) & 255).to_byte()))
  })
  // Reference streaming stack merger (same mathematical tree, pushing sequentially)
  for n in [0, 1, 2, 7, 8, 9, 16, 17, 32, 33, 48, 63, 64, 65, 96, 100, 128, 131] {
    let sub : Array[Bytes] = Array::makei(n, i => leaves[i])
    let m = @blake3.Merger()
    for d in sub {
      try! m.push(d)
    }
    assert_eq(m.count(), n.to_int64())
    assert_eq(try! @blake3.merge_root(sub), m.finalize())
  }
  // Verify Hasher large streaming (64 KiB + 8 KiB + unaligned batches) matches one-shot hash
  let big = pattern_bytes(300_000)
  let expected = @blake3.hash(big)
  let sh = try! @blake3.Hasher()
  sh.update(big[0:13])
  sh.update(big[13:150_000])
  sh.update(big[150_000:250_000])
  sh.update(big[250_000:])
  assert_eq(sh.count(), 300_000L)
  assert_eq(sh.finalize(), expected)

  // Sliced BytesView / StringView / ArrayView with non-zero start_offset
  let padded = b"XXXX" + pattern_bytes(1300) + b"YYYY"
  let sliced = padded[4:padded.length() - 4]
  assert_eq(@blake3.hash(sliced), @blake3.hash(pattern_bytes(1300)))
  assert_eq(
    try! @blake3.hash_xof(sliced, 48),
    try! @blake3.hash_xof(pattern_bytes(1300), 48),
  )
  let padded_key = b"ZZ" + vec_key + b"WW"
  let sliced_key = padded_key[2:padded_key.length() - 2]
  assert_eq(
    try! @blake3.keyed_hash(sliced_key, sliced),
    try! @blake3.keyed_hash(vec_key, pattern_bytes(1300)),
  )
  let padded_ctx = "__" + vec_ctx + "__"
  let sliced_ctx = padded_ctx[2:padded_ctx.length() - 2]
  assert_eq(
    @blake3.derive_key(sliced_ctx, sliced),
    @blake3.derive_key(vec_ctx, pattern_bytes(1300)),
  )
  assert_eq(
    try! @blake3.merge_root(leaves[1:10]),
    try! @blake3.merge_root(Array::makei(9, i => leaves[i + 1])),
  )
}

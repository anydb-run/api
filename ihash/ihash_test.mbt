///|
test "hash32/64/128/256 match Rust ihash golden vectors across all tiers" {
  let data = Bytes::makei(65600, i => ((i * 73 + 19) & 255).to_byte())
  let fixed = FixedArray::makei(65600, i => ((i * 73 + 19) & 255).to_byte())
  let cases : Array[(Int32, String)] = [
    (0, "56b0fa90ea60424767aa3fdb8045d60eac11e10984a868f75bf039d5ad3859d9"),
    (1, "c20372b97156460f4092dadedfc3e2d3934730713c742554fd7e3d5fe5cb1075"),
    (7, "215320b11cfed78297313fa90a902a187714d742d997f8b6bc849ae50f8215e8"),
    (15, "50e6ac110604eeccb3ac76143ed55ef3d05e8160065d7794b45e4894d70aaa63"),
    (16, "f1cb431840b2f130e8913d5e41eaf3c31c15729f2957f7b08046ff2c3bc70cfb"),
    (17, "b568b36e5077ad4614497ca112a6ce5ee09975a2d2ab8f634f37227866f4c7a9"),
    (31, "6d1a6b055b42b6b29791861be6ef12efc151138d26118d72d69edbc52d429b2d"),
    (32, "a65cf293c54f031cb983cede95ad103d2c6f9d1df81ce1f838806ca2402f7e70"),
    (33, "87212a63ce82882d40587cc27264038c1d596619ee1ac5a58f7469e1449b03ca"),
    (63, "e971570489e06e0acb6e0286de916eb43e132cc314a65e3420842554f9e3c84d"),
    (64, "17d27a05d18373114ac8b7a4065eb88b258d53dcb120670a976e142f24bb08b0"),
    (65, "63460ec42bc020fe9eb12357b8f59f16a63410c4f7dcd9e6c37b115a4a7feb27"),
    (127, "fe4eb0d54ad111eb77db169a94e3acab0c71b7b1111a70e175eada61fb0c9faa"),
    (128, "22cf0f3c9b18bf5c1b6a3eae39b06939df1b977ce1dc811f5fed606df4fd7cf5"),
    (129, "05b0bf7751101572b8973f44ccacfa15a692e0d2defa5405e2bf6e3555416777"),
    (192, "3db770b0cf8f20b3aa33d4164813dec9c53f1b4c908ff2e3ca3f13d45b15d642"),
    (256, "92a0f48cf6d49470747beb88d3f4262e61f3bce4afca97ccf9149d8bc7ce8d3b"),
    (511, "48e5119425dbc25a3073aa2a6f9bd778dbb7ffee6874c053c9db3f79c993f91b"),
    (512, "dfd4dda30314f612dfd9c022db81c39ed92bd0ad8745059fe622f3211a528452"),
    (513, "0f065db374c65abc6017b5907068dd377a2c6283e66c5a2be32e5f464936285f"),
    (1024, "2fd54e9d09b3f2a70dd501f0848f83aa878c8705c56c78a7b2c2528f2226d4b9"),
    (2048, "c077a0c5dc89dda232b33d04c0c589308a1003ff54a95f475162726e789657f6"),
    (2049, "61ab148d8480ce3b1377f24728f228c85b9c0f6a4852a42c650c56144cbf8508"),
    (4096, "1d39d2028882a9884ef459cf6a2aeba998864f87d428f58a0b1c065a84ab739f"),
    (65536, "abff855a6becbbe087571d198d5e115a0b363e1e8d4da8f9cd5fad8799d6473e"),
  ]
  for c in cases {
    let (n, expected_hex) = c
    let view = data[:n]
    let slice = view.to_owned()
    let got256 = @ihash.hash256(slice)
    assert_eq(@crypto.hex_encode(got256), expected_hex)
    let got128 = @ihash.hash128(slice)
    assert_eq(got128, got256[:16].to_owned())
    let got64 = @ihash.hash64(slice)
    assert_eq(got64, @ihash.hash64(view))
    assert_eq(@ihash.hash256(view), got256)
    assert_eq(@ihash.hash64_fixedarray(fixed, 0, n), got64)
    let out_f = FixedArray::make(32, b'\x00')
    @ihash.hash256_fixedarray(fixed, 0, n, out_f)
    assert_eq(Bytes::from_array(out_f), got256)
    let lo64 = got256[0].to_uint64() |
      (got256[1].to_uint64() << 8) |
      (got256[2].to_uint64() << 16) |
      (got256[3].to_uint64() << 24) |
      (got256[4].to_uint64() << 32) |
      (got256[5].to_uint64() << 40) |
      (got256[6].to_uint64() << 48) |
      (got256[7].to_uint64() << 56)
    assert_eq(got64, lo64)
    assert_eq(@ihash.hash32(slice), (lo64 & 0xFFFF_FFFFUL).to_uint())
  }
}

///|
test "seeded hash256/64/32 match Rust ihash golden vectors" {
  let data = Bytes::makei(4200, i => ((i * 73 + 19) & 255).to_byte())
  let fixed = FixedArray::makei(4200, i => ((i * 73 + 19) & 255).to_byte())
  let seed = 0x1234_5678_9ABC_DEF0UL
  let cases : Array[(Int32, String)] = [
    (0, "533f1446331962556872f8c47b4d2994f1d5bc375c0ef9214d74fcbc11948b65"),
    (1, "d22006d29afa6e8789088887d3736bf22a27f5e794481f67b706be1a2517e171"),
    (16, "14c5dcac541afac82048658356d455263f41f3b9c4690976c3de7ccce409b175"),
    (17, "276d800e7b9b6a5c3d03f32630b80e02295ab4070450ce13fe03e903fe597fb8"),
    (32, "957e14e474803e62bc4c1eeda563ccc0c8e144a13d20d2655d493458b8229d55"),
    (33, "51e6a48c01035d9a8d2c03b51740356ef2aaf8a22c15a6d5e8b5cc4b8195fc6c"),
    (64, "7bc1bea9146af676eee1171d1348cfd0ca917d92a079074f32818b60ec419ef2"),
    (65, "36d7c7c71a88590b934e20bed8c507d6ac799ba9420546089b9ca488c8b0a636"),
    (128, "4c53737e6ab0138dbd75b84cf49d1a8370caaa2970a4b43324e7aabfa38264f8"),
    (129, "9d5b91a8326d63673d8af64bf02f06eb11b328d44606faf8ac7442fae5211373"),
    (256, "1b44531fc24643a0e1d6592698b53260ca2a4f2df2192b3441a8d9ac7b0c034f"),
    (512, "f40bcbacd1d2793e18f6b39051afc078f658f1e5211bee13f7501439bddfc6ce"),
    (513, "8fa5bfeda863457f5583a665fddd5c001d48879cef91ed314a5aa863d3f01caf"),
    (1024, "837e4acd03a22257b8503fbad49195ce69ffabaae4582c107d6b28fefbd00aee"),
    (2048, "b428e328adac454beec069a0792f65daa4c991ac492534652bef727bc6468ce6"),
    (2049, "2ef40cab6135b813886ed80d887ded106d3ce0eb644fae297216be0a6eb23c4b"),
    (4096, "1a2c4a51bf1a867effa3e244a7d068e0bfb192255fac4320a37cd206e3923244"),
  ]
  for c in cases {
    let (n, expected_hex) = c
    let slice = data[:n].to_owned()
    let got256 = @ihash.hash256(slice, seed~)
    assert_eq(@crypto.hex_encode(got256), expected_hex)
    assert_eq(
      @ihash.hash64_fixedarray(fixed, 0, n, seed~),
      @ihash.hash64(slice, seed~),
    )
    assert_eq(@ihash.hash128(slice, seed~), got256[:16].to_owned())
    assert_eq(
      @ihash.hash32(slice, seed~),
      (@ihash.hash64(slice, seed~) & 0xFFFF_FFFFUL).to_uint(),
    )
  }
}

///|
test "Hasher matches Rust streaming state" {
  let data = Bytes::makei(4000, i => ((i * 73 + 19) & 255).to_byte())
  let h = @ihash.Hasher(seed=0x5555_AAAAUL)
  for step in [0, 1, 7, 16, 65, 300, 1500, 3000] {
    h.update(data[:step])
    h.write_uint64(step.to_uint64())
    h.write_uint128(step.to_uint64() * 997UL, 0UL)
  }
  assert_eq(h.finalize(), 0x6297_2d85_ed84_d74aUL)
  let (lo, hi) = h.finalize_uint128()
  assert_eq(lo, 0x6297_2d85_ed84_d74aUL)
  assert_eq(hi, 0x49b7_9e3e_25d0_96d0UL)
  h.reset()
  assert_eq(h.finalize(), @ihash.Hasher(seed=0x5555_AAAAUL).finalize())
  let h_small = @ihash.Hasher(seed=1UL)
  h_small.write_byte(b'\x42')
  h_small.write_uint16(1234U.to_uint16())
  h_small.write_uint32(0xDEAD_BEEFU)
  h_small.update(b"hello")
  assert_true(h_small.finalize() != 0UL)
  h_small.reset()
  h_small.write_byte(b'\x42')
  h_small.write_uint16(1234U.to_uint16())
  h_small.write_uint32(0xDEAD_BEEFU)
  h_small.update(b"hello")
  let h_fresh = @ihash.Hasher(seed=1UL)
  h_fresh.write_byte(b'\x42')
  h_fresh.write_uint16(1234U.to_uint16())
  h_fresh.write_uint32(0xDEAD_BEEFU)
  h_fresh.update(b"hello")
  assert_eq(h_small.finalize(), h_fresh.finalize())
}

///|
test "Stream keystream, seek, xor_in_place, and fork match Rust golden vectors" {
  let expected300 = "58175660e8777f847366cd10c8bcd7441489d54a57cb8ed28c5a1517edaf97c0394db84c7a740a4cab6e8d7e3e58975397bc99f60c2da04f20b555aa1a97a51c4bfff81c8c3973d8234817eca4f3c005bdbc4e5e4de8963ceb15148b89d5bb182123ac2a83118c1b092c19f44b900ede9810f0b2c630d67aac31864b1ede55e434dde14d1bac5ebf08eeae4c292859307276f5381a853dd9e9c6117ff942fec3b25d239628bb2e457671b9376114b2e373c9b3f7c6a79b11b464e6b8a1d497c4993d40720940d63bf2287acefe8131445eb452f4cbe5867f2f680d31dc091ee8b593cf63b70c11ce7dde3268177f07948aeebe92f39bdab25c3a7c12a38c6c495f0efb0c4925d8829a9c3b66963c42da163f499b51edca8c5350b835305b3bfb4bbf7d52eea76ee7ebea72b2"
  let st = @ihash.Stream(b"test-seed-key")
  assert_eq(st.root(), @ihash.hash256(b"test-seed-key"))
  let out = FixedArray::make(300, b'\x00')
  st.fill(out)
  assert_eq(@crypto.hex_encode(Bytes::from_array(out)), expected300)
  assert_eq(st.position(), 300UL)

  st.seek(40UL)
  let out2 = FixedArray::make(48, b'\x00')
  st.fill(out2)
  assert_eq(
    Bytes::from_array(out2),
    try! @crypto.hex_decode(expected300)[40:88].to_owned(),
  )

  st.seek(0UL)
  let xbuf = FixedArray::make(300, b'\x00')
  xbuf.unsafe_blit(0, out, 0, 300)
  st.xor_in_place(xbuf)
  for b in xbuf {
    assert_eq(b, b'\x00')
  }

  let st_seed = @ihash.Stream(b"test-seed-key", seed=0x1234_5678UL)
  let out_seed = FixedArray::make(80, b'\x00')
  st_seed.fill(out_seed)
  assert_eq(
    @crypto.hex_encode(Bytes::from_array(out_seed)),
    "82f5205927e47c4dbbb5c61e3c57eb82013b351d6a89645edc140c739249c4ab9ca135bc1fb06fc6ff8ca57d10fa9df6d6624c64ff0c9a720f7707c8dfa9415d8fa51326e396cacf3e9cd436223fef3c",
  )

  let st_a = @ihash.Stream::from_root(st.root()).fork(b"child-a")
  let st_b = @ihash.Stream::from_root(st.root()).fork(b"child-b")
  assert_true(st_a.next_uint64() != st_b.next_uint64())
}

///|
test "Stream::fill_uint64 matches Stream::fill across aligned, unaligned, and odd counts" {
  let seeks : Array[UInt64] = [0UL, 1UL, 8UL, 24UL, 32UL, 40UL, 1024UL]
  let counts : Array[Int32] = [1, 4, 15, 127, 128]
  for pos in seeks {
    for count in counts {
      let s_bytes = @ihash.Stream(b"fill-u64-parity", seed=0x9E37UL)
      let s_u64 = @ihash.Stream(b"fill-u64-parity", seed=0x9E37UL)
      s_bytes.seek(pos)
      s_u64.seek(pos)
      let byte_ref = FixedArray::make(count * 8, b'\x00')
      s_bytes.fill(byte_ref)
      let words = FixedArray::make(count, 0UL)
      s_u64.fill_uint64(words)
      assert_eq(s_u64.position(), s_bytes.position())
      for i = 0; i < count; i = i + 1 {
        let off = i * 8
        let expected = byte_ref[off].to_uint64() |
          (byte_ref[off + 1].to_uint64() << 8) |
          (byte_ref[off + 2].to_uint64() << 16) |
          (byte_ref[off + 3].to_uint64() << 24) |
          (byte_ref[off + 4].to_uint64() << 32) |
          (byte_ref[off + 5].to_uint64() << 40) |
          (byte_ref[off + 6].to_uint64() << 48) |
          (byte_ref[off + 7].to_uint64() << 56)
        assert_eq(words[i], expected)
      }
    }
  }
}

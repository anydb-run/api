///|
/// Fixed 16-byte CAPTCHA seed matching Rust `[u8; 16]` / JS `arr(u8, 16)` in `icode`.
#derive(Eq, Debug)
pub struct Seed16 {
  bytes : Bytes
}

///|
/// Construct a 16-byte `Seed16` wrapper around `bytes` (aborts if length != 16; use `Seed16::try_new` for untrusted input).
pub fn Seed16::Seed16(bytes : Bytes) -> Seed16 {
  if bytes.length() != 16 {
    abort("Seed16 must be 16 bytes")
  }
  { bytes, }
}

///|
/// Validate `bytes` as a 16-byte `Seed16`.
pub fn Seed16::try_new(bytes : Bytes) -> Seed16? {
  if bytes.length() == 16 {
    Some({ bytes, })
  } else {
    None
  }
}

///|
priv struct Seed16Enc {
  col : @icode.ByteEnc
}

///|
pub impl @icode.Encode for Seed16 with fn icode_enc() {
  let e : Seed16Enc = { col: @icode.ByteEnc::new(), }
  @icode.AnyEnc::new(
    reserve=n => e.col.reserve(n * 16),
    encode=v => {
      if v.bytes.length() != 16 {
        abort("Seed16 must be 16 bytes")
      }
      for i in 0..<16 {
        e.col.encode(v.bytes[i])
      }
    },
    collect=o => e.col.collect(o),
  )
}

///|
priv struct Seed16Dec {
  col : @icode.ByteDec
}

///|
pub impl @icode.Decode for Seed16 with fn icode_dec() {
  let d : Seed16Dec = { col: @icode.ByteDec::new(), }
  @icode.AnyDec::new(
    populate=(inp, n) => d.col.populate(inp, n * 16),
    validate=() => d.col.validate(),
    decode=() => {
      let arr = FixedArray::make(16, b'\x00')
      for i in 0..<16 {
        arr[i] = d.col.decode()
      }
      { bytes: arr.unsafe_reinterpret_as_bytes(), }
    },
  )
}

///|
/// Wire representation of `captcha_verify::Kind(u8)`.
#icode._
#derive(Eq, Debug)
pub(all) struct WireKind {
  code : Byte
}

///|
/// Wire representation of `captcha_verify::Round`.
#icode._
#derive(Eq, Debug)
pub(all) struct WireRound {
  kind : WireKind
  tip_li : Array[String]
  webp : Bytes
}

///|
/// Wire representation of `captcha_verify::Challenge`, compatible with WebC `Captcha.hix`.
#icode._
#derive(Eq, Debug)
pub(all) struct WireChallenge {
  seed : Seed16
  width : UInt16
  height : UInt16
  round_li : Array[WireRound]
}

///|
/// Wire representation of client click answer `tuple([arr(u8, 16), vec(tuple([u16, u16]))])`.
#derive(Eq, Debug)
pub(all) struct ClickAnswer {
  seed : Bytes
  clicks : Array[(UInt16, UInt16)]
}

///|
priv struct ClickAnswerDec {
  seed_dec : @icode.AnyDec[Seed16]
  clicks_dec : @icode.ArrayDec[(UInt16, UInt16)]
}

///|
pub impl @icode.Decode for ClickAnswer with fn icode_dec() {
  let d : ClickAnswerDec = {
    seed_dec: @icode.Decode::icode_dec(),
    clicks_dec: @icode.ArrayDec::new(@icode.Decode::icode_dec()),
  }
  @icode.AnyDec::new(
    populate=(inp, n) => {
      d.seed_dec.populate(inp, n)
      d.clicks_dec.populate(inp, n)
    },
    validate=() => {
      d.seed_dec.validate()
      d.clicks_dec.validate()
    },
    decode=() => {
      let s = d.seed_dec.decode()
      let clicks = d.clicks_dec.decode()
      { seed: s.bytes, clicks, }
    },
  )
}

///|
priv struct ClickAnswerEnc {
  seed_enc : @icode.AnyEnc[Seed16]
  clicks_enc : @icode.ArrayEnc[(UInt16, UInt16)]
}

///|
pub impl @icode.Encode for ClickAnswer with fn icode_enc() {
  let e : ClickAnswerEnc = {
    seed_enc: @icode.Encode::icode_enc(),
    clicks_enc: @icode.ArrayEnc::new(@icode.Encode::icode_enc()),
  }
  @icode.AnyEnc::new(
    reserve=n => {
      e.seed_enc.reserve(n)
      e.clicks_enc.reserve(n)
    },
    encode=v => {
      e.seed_enc.encode({ bytes: v.seed, })
      e.clicks_enc.encode(v.clicks)
    },
    collect=o => {
      e.seed_enc.collect(o)
      e.clicks_enc.collect(o)
    },
  )
}

///|
/// Encode a `@cap_core.Challenge` into the `icode` binary payload expected by `Captcha.hix`.
pub fn encode_challenge(ch : @cap_core.Challenge) -> Bytes {
  let round_li : Array[WireRound] = Array(capacity=ch.rounds.length())
  for r in ch.rounds {
    let code = match r.kind {
      Icon => b'\x01'
    }
    round_li.push({ kind: { code, }, tip_li: r.tips, webp: r.webp, })
  }
  let wire : WireChallenge = {
    seed: { bytes: ch.seed, },
    width: ch.width.reinterpret_as_uint().to_uint16(),
    height: ch.height.reinterpret_as_uint().to_uint16(),
    round_li,
  }
  @icode.encode(wire)
}

///|
/// Maximum serialized byte limit for decoded `ClickAnswer` payloads.
pub const MAX_CLICK_ANSWER_BYTES : Int32 = 256

///|
/// Decode a raw `ExtraKind::CaptchaAnswer` payload into `(seed, clicks)`.
pub fn decode_click_answer(
  raw : Bytes,
) -> (Bytes, Array[@cap_core.Click]) raise @icode.IcodeError {
  if raw.length() > MAX_CLICK_ANSWER_BYTES {
    raise Len
  }
  let ans : ClickAnswer = @icode.decode_with_limit(raw, MAX_CLICK_ANSWER_BYTES)
  let clicks : Array[@cap_core.Click] = Array(capacity=ans.clicks.length())
  for pt in ans.clicks {
    clicks.push({ x: pt.0.to_int(), y: pt.1.to_int(), })
  }
  (ans.seed, clicks)
}

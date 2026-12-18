///|
/// Default route path handled on `POST` for CAPTCHA challenge generation.
pub const DEFAULT_CAPTCHA_PATH : String = "/captcha"

///|
/// Marker value extracted by RPC endpoints that require click CAPTCHA verification.
#derive(Eq, Debug)
pub struct Captcha {
  priv dummy : Unit
}

///|
/// Construct a `Captcha` marker value.
pub fn Captcha::Captcha() -> Captcha {
  { dummy: (), }
}

///|
priv struct CaptchaBackend {
  create_raw : async () -> Bytes raise @core.StatusError
  verify_raw : async (Bytes) -> Bool raise @core.StatusError
}

///|
priv struct CaptchaKeys {
  attr_key : @base.AttrKey[CaptchaBackend]
  ext_key : @core.ExtKey[Captcha]
}

///|
let captcha_keys : CaptchaKeys = { attr_key: AttrKey(), ext_key: ExtKey(), }

///|
/// Router middleware mounting `POST /captcha` and powering `extract_captcha`.
pub struct CaptchaLayer {
  priv backend : CaptchaBackend
  priv path : String
}

///|
fn decode_click_opt(raw : Bytes) -> (Bytes, Array[@cap_core.Click])? {
  Some(decode_click_answer(raw)) catch {
    _ => None
  }
}

///|
fn make_captcha_backend(
  create_ch : async () -> @cap_core.Challenge raise @cap_core.CaptchaError,
  verify_clicks : async (Bytes, Array[@cap_core.Click]) -> Unit raise @cap_core.CaptchaError,
) -> CaptchaBackend {
  {
    create_raw: () => {
      let ch = create_ch() catch {
        _ => raise @core.StatusError::from_state(Internal)
      }
      encode_challenge(ch)
    },
    verify_raw: raw => {
      let (seed, clicks) = match decode_click_opt(raw) {
        Some(v) => v
        None => return false
      }
      verify_clicks(seed, clicks) catch {
        StoreError(_) => raise @core.StatusError::from_state(Internal)
        _ => return false
      }
      true
    },
  }
}

///|
async fn send_captcha_http(sink : &@srv.RespSink, payload : Bytes) -> Unit {
  let h = @base.Headers()
  h.set("Cache-Control", "no-store")
  @srv.send_bytes(
    sink,
    @base.STATUS_OK,
    "application/octet-stream",
    payload,
    headers=h,
  ) catch {
    _ => ()
  }
}

///|
/// Create a `CaptchaLayer` backed by `cap` on the default `DEFAULT_CAPTCHA_PATH` (`"/captcha"`).
pub fn[S : @cap_core.Store] CaptchaLayer::CaptchaLayer(
  cap : @cap_core.Captcha[S],
  path~ : String = DEFAULT_CAPTCHA_PATH,
) -> CaptchaLayer {
  let backend = make_captcha_backend(
    () => cap.create_with_seed(@crypto.random_bytes(@cap_core.SEED_LEN)),
    (seed, clicks) => cap.verify(seed, clicks),
  )
  { backend, path, }
}

///|
pub impl @srv.Layer for CaptchaLayer with fn wrap(self, next) {
  @srv.FnService((req, sink) => {
    if req.meth is Post && req.path == self.path {
      let payload = (self.backend.create_raw)() catch {
        _ => {
          @srv.send_empty(sink, @base.STATUS_INTERNAL_ERROR) catch {
            _ => ()
          }
          return
        }
      }
      send_captcha_http(sink, payload)
      return
    }
    req.attrs.set(captcha_keys.attr_key, self.backend)
    next.handle(req, sink)
  })
}

///|
pub extend CaptchaLayer with @srv.Layer::{wrap}

///|
/// Verify the batch's `CaptchaAnswer` extension (cached per batch).
/// When missing or invalid, generates a fresh challenge and raises `StatusError(Captcha, challenge_bytes)`.
pub async fn extract_captcha(
  ctx : @core.Ctx,
) -> Captcha raise @core.StatusError {
  ctx.extract_val()
}

///|
pub impl @core.Extract for Captcha with fn ext_key() {
  captcha_keys.ext_key
}

///|
pub impl @core.Extract for Captcha with fn from_ctx(ctx) {
  let backend = match ctx.attrs().get(captcha_keys.attr_key) {
    Some(b) => b
    None => raise @core.StatusError::from_state(Internal)
  }
  if ctx.captcha_answer() is Some(ans) {
    if (backend.verify_raw)(ans) {
      return Captcha()
    }
  }
  let ch_bytes = (backend.create_raw)()
  raise Status(Captcha, ch_bytes)
}

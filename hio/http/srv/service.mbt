///|
/// Asynchronous HTTP request handler service.
pub(open) trait Service {
  async fn handle(Self, Request, &RespSink) -> Unit
}

///|
/// Adapter wrapping an async closure as a `Service`.
pub struct FnService {
  priv f : async (Request, &RespSink) -> Unit
}

///|
/// Construct a `FnService` from an async handler function.
pub fn FnService::FnService(
  f : async (Request, &RespSink) -> Unit,
) -> FnService {
  { f, }
}

///|
pub impl Service for FnService with fn handle(self, req, sink) {
  (self.f)(req, sink)
}

///|
pub extend FnService with Service::{handle}

///|
/// Middleware layer wrapping an inner `Service`.
pub(open) trait Layer {
  fn wrap(Self, &Service) -> &Service
}

///|
/// Adapter wrapping a closure `(&Service) -> &Service` as a `Layer`.
pub struct FnLayer {
  priv f : (&Service) -> &Service
}

///|
/// Construct a `FnLayer` from a wrapping closure.
pub fn FnLayer::FnLayer(f : (&Service) -> &Service) -> FnLayer {
  { f, }
}

///|
pub impl Layer for FnLayer with fn wrap(self, next) {
  (self.f)(next)
}

///|
pub extend FnLayer with Layer::{wrap}

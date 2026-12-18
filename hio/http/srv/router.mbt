///|
priv struct RouteEntry {
  meth : @base.Method
  path : String
  svc : &Service
}

///|
priv struct PrefixEntry {
  prefix : String
  svc : &Service
}

///|
priv struct CompiledRoutes {
  exact_map : Map[String, Array[(@base.Method, &Service)]]
  prefixes : Array[PrefixEntry]
}

///|
/// Composable HTTP router supporting exact method+path routes, prefix mounts,
/// sub-router merging, fallback handlers, and outer-to-inner `Layer` middleware.
pub struct Router {
  priv routes : Array[RouteEntry]
  priv prefixes : Array[PrefixEntry]
  priv children : Array[Router]
  priv layers : Array[&Layer]
  priv mut fallback_svc : &Service?
  priv mut compiled : &Service?
  priv mut compiled_routes : CompiledRoutes?
}

///|
/// Create an empty `Router`.
pub fn Router::Router() -> Router {
  {
    routes: [],
    prefixes: [],
    children: [],
    layers: [],
    fallback_svc: None,
    compiled: None,
    compiled_routes: None,
  }
}

///|
fn Router::invalidate(self : Router) -> Unit {
  self.compiled = None
  self.compiled_routes = None
}

///|
/// Register a `Service` for an exact HTTP method and path.
pub fn Router::route(
  self : Router,
  meth : @base.Method,
  path : String,
  svc : &Service,
) -> Router {
  self.invalidate()
  self.routes.push({ meth, path, svc, })
  self
}

///|
/// Register a `GET` handler closure for `path`.
pub fn Router::get(
  self : Router,
  path : String,
  f : async (Request, &RespSink) -> Unit,
) -> Router {
  self.route(Get, path, FnService(f))
}

///|
/// Register a `POST` handler closure for `path`.
pub fn Router::post(
  self : Router,
  path : String,
  f : async (Request, &RespSink) -> Unit,
) -> Router {
  self.route(Post, path, FnService(f))
}

///|
/// Register a `PUT` handler closure for `path`.
pub fn Router::put(
  self : Router,
  path : String,
  f : async (Request, &RespSink) -> Unit,
) -> Router {
  self.route(Put, path, FnService(f))
}

///|
/// Register a `DELETE` handler closure for `path`.
pub fn Router::delete(
  self : Router,
  path : String,
  f : async (Request, &RespSink) -> Unit,
) -> Router {
  self.route(Delete, path, FnService(f))
}

///|
/// Register an `OPTIONS` handler closure for `path`.
pub fn Router::options(
  self : Router,
  path : String,
  f : async (Request, &RespSink) -> Unit,
) -> Router {
  self.route(Options, path, FnService(f))
}

///|
/// Mount a `Service` for all requests whose path starts with `path_prefix`.
pub fn Router::prefix(
  self : Router,
  path_prefix : String,
  svc : &Service,
) -> Router {
  self.invalidate()
  self.prefixes.push({ prefix: path_prefix, svc, })
  self
}

///|
/// Set a fallback `Service` invoked when no exact or prefix route matches.
pub fn Router::fallback(self : Router, svc : &Service) -> Router {
  self.invalidate()
  self.fallback_svc = Some(svc)
  self
}

///|
/// Merge a child `Router`, preserving the child's own middleware layers.
pub fn Router::merge(self : Router, other : Router) -> Router {
  self.invalidate()
  self.children.push(other)
  self
}

///|
/// Wrap all routes on this `Router` with `layer` (later calls wrap outermost).
pub fn Router::layer(self : Router, layer : &Layer) -> Router {
  self.invalidate()
  self.layers.push(layer)
  self
}

///|
fn wrap_with_layers(svc : &Service, layers : Array[&Layer]) -> &Service {
  let mut cur = svc
  for layer in layers {
    cur = layer.wrap(cur)
  }
  cur
}

///|
fn add_compiled_route(
  map : Map[String, Array[(@base.Method, &Service)]],
  path : String,
  meth : @base.Method,
  svc : &Service,
) -> Unit {
  match map.get(path) {
    Some(list) => list.push((meth, svc))
    None => map[path] = [(meth, svc)]
  }
}

///|
fn Router::flatten_subtree(
  self : Router,
  apply_own_layers : Bool,
  exact_map : Map[String, Array[(@base.Method, &Service)]],
  prefixes : Array[PrefixEntry],
) -> Unit {
  if apply_own_layers && !self.layers.is_empty() {
    let sub_exact : Map[String, Array[(@base.Method, &Service)]] = Map(
      [],
      capacity=self.routes.length(),
    )
    let sub_prefixes : Array[PrefixEntry] = []
    self.flatten_subtree(false, sub_exact, sub_prefixes)
    for path, list in sub_exact {
      for pair in list {
        add_compiled_route(
          exact_map,
          path,
          pair.0,
          wrap_with_layers(pair.1, self.layers),
        )
      }
    }
    for p in sub_prefixes {
      prefixes.push({
        prefix: p.prefix,
        svc: wrap_with_layers(p.svc, self.layers),
      })
    }
    return
  }
  for entry in self.routes {
    add_compiled_route(exact_map, entry.path, entry.meth, entry.svc)
  }
  for child in self.children {
    child.flatten_subtree(true, exact_map, prefixes)
  }
  for p in self.prefixes {
    prefixes.push(p)
  }
}

///|
fn Router::ensure_compiled_routes(self : Router) -> CompiledRoutes {
  match self.compiled_routes {
    Some(cr) => cr
    None => {
      let exact_map : Map[String, Array[(@base.Method, &Service)]] = Map(
        [],
        capacity=self.routes.length(),
      )
      let prefixes : Array[PrefixEntry] = []
      self.flatten_subtree(false, exact_map, prefixes)
      let cr : CompiledRoutes = { exact_map, prefixes, }
      self.compiled_routes = Some(cr)
      cr
    }
  }
}

///|
async fn Router::dispatch_core(
  self : Router,
  req : Request,
  sink : &RespSink,
) -> Unit {
  let cr = self.ensure_compiled_routes()
  if cr.exact_map.get(req.path) is Some(list) {
    for pair in list {
      if pair.0 == req.meth {
        pair.1.handle(req, sink)
        return
      }
    }
    let allowed : Array[@base.Method] = Array(capacity=list.length())
    for pair in list {
      if !allowed.contains(pair.0) {
        allowed.push(pair.0)
      }
    }
    let allow_str = allowed.map(m => m.to_string()).join(", ")
    let h = @base.Headers()
    h.set("Allow", allow_str)
    send_empty(sink, @base.STATUS_METHOD_NOT_ALLOWED, headers=h) catch {
      _ => ()
    }
    return
  }
  for p in cr.prefixes {
    if req.path.has_prefix(p.prefix) {
      p.svc.handle(req, sink)
      return
    }
  }
  match self.fallback_svc {
    Some(fb) => fb.handle(req, sink)
    None => send_empty(sink, @base.STATUS_NOT_FOUND) catch { _ => () }
  }
}

///|
fn Router::pipeline(self : Router) -> &Service {
  match self.compiled {
    Some(svc) => svc
    None => {
      let _ = self.ensure_compiled_routes()
      let core : &Service = FnService((req, sink) => {
        self.dispatch_core(req, sink)
      })
      let wrapped = wrap_with_layers(core, self.layers)
      self.compiled = Some(wrapped)
      wrapped
    }
  }
}

///|
pub impl Service for Router with fn handle(self, req, sink) {
  self.pipeline().handle(req, sink)
}

///|
pub extend Router with Service::{handle}

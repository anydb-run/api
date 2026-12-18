using Workerd = import "/workerd/workerd.capnp";

const config :Workerd.Config = (
  services = [
    ( name = "internet",
      network = (
        allow = ["public", "private", "local"],
      )
    ),
    ( name = "app",
      worker = (
        modules = [
          (name = "index.js", esModule = embed "index.js"),
          (name = "socket_bridge.js", esModule = embed "../../worker/socket_bridge.js"),
          (name = "bridge.js", esModule = embed "../../worker/bridge.js"),
          (name = "bytes.js", esModule = embed "../../worker/bytes.js"),
          (name = "e2e.wasm", wasm = embed "e2e.wasm")
        ],
        bindings = [
        ],
        compatibilityDate = "2026-12-01",
        compatibilityFlags = ["wasm_esm_integration_builtins"],
      )
    ),
  ],
  sockets = [
    ( name = "http",
      address = "127.0.0.1:18787",
      http = (),
      service = "app",
    ),
  ],
);

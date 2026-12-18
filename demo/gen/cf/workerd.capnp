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
          __MODULES__
        ],
        bindings = [
        ],
        compatibilityDate = "__COMPAT_DATE__",
        compatibilityFlags = __COMPAT_FLAGS__,
      )
    ),
  ],
  sockets = [
    ( name = "http",
      address = "__ADDR__",
      http = (),
      service = "app",
    ),
  ],
);

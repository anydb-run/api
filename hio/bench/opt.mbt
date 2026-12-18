///|
/// CLI option types and parser for `hio/bench`.

///|
#derive(Eq, Debug)
pub(all) enum PinSpec {
  PinAuto
  PinNone
  PinCpu(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum BackendPref {
  Auto
  Uring
  Epoll
}

///|
pub(all) struct BenchOpt {
  list : Bool
  json : Bool
  filter : String
  workers : Int32
  pin_cpu : PinSpec
  backend : BackendPref
  iters : Int32
  warmup : Int32
  sec : Double
  help : Bool
}

///|
pub fn BenchOpt::default() -> BenchOpt {
  {
    list: false,
    json: false,
    filter: "",
    workers: 1,
    pin_cpu: PinAuto,
    backend: Auto,
    iters: 0,
    warmup: 2,
    sec: 0.05,
    help: false,
  }
}

///|
pub suberror OptError {
  InvalidFlag(String)
}

///|
pub fn OptError::message(self : OptError) -> String {
  match self {
    InvalidFlag(msg) => msg
  }
}

///|
pub fn parse_pin_spec(val : String) -> PinSpec raise OptError {
  match val {
    "auto" => PinAuto
    "none" | "off" | "false" => PinNone
    _ => {
      let id = @string.parse_int(val) catch {
        _ => raise InvalidFlag("invalid --pin-cpu value: \{val}")
      }
      if id < 0 {
        raise InvalidFlag("--pin-cpu id must be >= 0, got \{val}")
      }
      PinCpu(id)
    }
  }
}

///|
pub fn parse_backend_pref(val : String) -> BackendPref raise OptError {
  match val {
    "auto" => Auto
    "uring" | "io_uring" => Uring
    "epoll" => Epoll
    _ => raise InvalidFlag("invalid --backend value: \{val}")
  }
}

///|
pub fn parse_args(args : ArrayView[String]) -> BenchOpt raise OptError {
  let mut list = false
  let mut json = false
  let mut filter = ""
  let mut workers = 1
  let mut pin_cpu = PinAuto
  let mut backend = Auto
  let mut iters = 0
  let mut warmup = 2
  let mut sec = 0.05
  let mut help = false
  let mut i = 0
  while i < args.length() {
    let arg = args[i]
    match arg {
      "--list" => list = true
      "--json" => json = true
      "--help" | "-h" => help = true
      "--filter" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--filter requires a pattern")
        }
        filter = args[i]
      }
      "--workers" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--workers requires an integer")
        }
        let w = @string.parse_int(args[i]) catch {
          _ => raise InvalidFlag("invalid --workers value: \{args[i]}")
        }
        if w < 1 || w > 64 {
          raise InvalidFlag("--workers must be in 1..64, got \{w}")
        }
        workers = w
      }
      "--pin-cpu" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--pin-cpu requires <id|auto|none>")
        }
        pin_cpu = parse_pin_spec(args[i])
      }
      "--backend" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--backend requires <auto|uring|epoll>")
        }
        backend = parse_backend_pref(args[i])
      }
      "--iters" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--iters requires a positive integer")
        }
        let n = @string.parse_int(args[i]) catch {
          _ => raise InvalidFlag("invalid --iters value: \{args[i]}")
        }
        if n <= 0 {
          raise InvalidFlag("--iters must be > 0, got \{n}")
        }
        iters = n
      }
      "--warmup" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--warmup requires a non-negative integer")
        }
        let n = @string.parse_int(args[i]) catch {
          _ => raise InvalidFlag("invalid --warmup value: \{args[i]}")
        }
        if n < 0 {
          raise InvalidFlag("--warmup must be >= 0, got \{n}")
        }
        warmup = n
      }
      "--sec" => {
        i += 1
        if i >= args.length() {
          raise InvalidFlag("--sec requires a float in 0.001..1.0")
        }
        let s = @string.parse_double(args[i]) catch {
          _ => raise InvalidFlag("invalid --sec value: \{args[i]}")
        }
        if s < 0.001 || s > 1.0 {
          raise InvalidFlag("--sec must be in 0.001..1.0, got \{s}")
        }
        sec = s
      }
      _ => raise InvalidFlag("unknown benchmark flag: \{arg}")
    }
    i += 1
  }
  { list, json, filter, workers, pin_cpu, backend, iters, warmup, sec, help, }
}

///|
pub fn opt_matches(opt : BenchOpt, id : String) -> Bool {
  opt.filter == "" || id.contains(opt.filter)
}

///|
pub fn pin_spec_str(spec : PinSpec) -> String {
  match spec {
    PinAuto => "auto"
    PinNone => "none"
    PinCpu(id) => "cpu:\{id}"
  }
}

///|
pub fn backend_pref_str(pref : BackendPref) -> String {
  match pref {
    Auto => "auto"
    Uring => "uring"
    Epoll => "epoll"
  }
}

///|
pub fn usage_text() -> String {
  "Usage: hio_bench [options]\n" +
  "  --list                     List all benchmark scenarios\n" +
  "  --json                     Emit machine-readable JSON report on stdout\n" +
  "  --filter <pattern>         Run only scenarios containing <pattern>\n" +
  "  --workers <n>              Server worker process count (default: 1)\n" +
  "  --pin-cpu <id|auto|none>   CPU pinning policy (default: auto)\n" +
  "  --backend <auto|uring|epoll> Linux reactor preference (default: auto)\n" +
  "  --iters <n>                Fixed iteration count per sample (0 = auto-calibrate)\n" +
  "  --warmup <n>               Warmup batch count (default: 2)\n" +
  "  --sec <seconds>            Calibration window per sample in 0.001..1.0 (default: 0.05)\n" +
  "  --help                     Show this help message"
}

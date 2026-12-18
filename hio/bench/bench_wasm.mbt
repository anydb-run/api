///|
/// `wasm-gc` benchmark runner (pure `hio/exec`, `hio/simd`, `hio/http/h1`, `hio/http/srv`, `hio/http/mw`).
/// Zero OS or TLS dependencies.

///|
pub fn run_wasm_suite(opt : BenchOpt) -> BenchReport {
  let drv = @mock.MockDriver::new(desc={
    os_name: "wasm-gc",
    arch: "wasm32",
    reactor: WasmCallback,
    version: "1.0",
  })
  defer drv.close()
  @simd.set_forced_fallback(false)
  let hw_simd = simd_level_str(@simd.active_level())
  let rows : Array[BenchRow] = []

  @exec.run_with_driver(drv as &@trait.IoDriver, () => {
    run_exec_and_http_scenarios(opt, "wasm", hw_simd, "none", rows)
  }) catch {
    _ => ()
  }
  run_timer_wheel_scenario(opt, hw_simd, "none", rows)
  run_simd_scenarios(opt, "wasm", "none", rows)

  for
    id in [
      "net/tcp_loopback_echo", "http/tcp_loopback_server", "tls/loopback_stream/ktls",
      "tls/loopback_stream/sw_tls",
    ] {
    if opt_matches(opt, id) {
      rows.push(
        BenchRow::skipped_row(
          id, id, "wasm", "wasm", hw_simd, "n/a", "none", 1, "native-only scenario",
        ),
      )
    }
  }

  let meta : BenchMeta = {
    os: "wasm-gc",
    arch: "wasm32",
    cpu_count: 1,
    backend: "wasm",
    simd_level: hw_simd,
    ktls_probe: false,
    workers: 1,
    pin_cpu: "none",
  }
  { meta, rows, }
}

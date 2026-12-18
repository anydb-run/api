///|
/// `wasm-gc` entrypoint for `hio/bench`.

///|
fn main {
  let opt : BenchOpt = { ..BenchOpt::default(), sec: 0.01, warmup: 1, }
  let report = run_wasm_suite(opt)
  println(report.to_json().stringify())
}

///|
/// Native CLI entrypoint for `hio/bench`.

///|
fn main {
  if maybe_run_windows_worker() {
    return
  }
  let all_args = @env.args()
  let cli_args : ArrayView[String] = if all_args.length() > 1 {
    all_args[1:]
  } else {
    all_args[0:0]
  }
  let opt = parse_args(cli_args) catch {
    err => {
      eprintln_str("hio/bench error: \{err.message()}")
      eprintln_str(usage_text())
      @env.exit(2)
    }
  }
  if opt.help {
    println(usage_text())
    return
  }
  if opt.list {
    for id in all_scenario_ids() {
      if opt_matches(opt, id) {
        println(id)
      }
    }
    return
  }
  let report = run_native_suite(opt)
  if opt.json {
    println(report.to_json().stringify())
  } else {
    println(format_summary_table(report))
  }
}

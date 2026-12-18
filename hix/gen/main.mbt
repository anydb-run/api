///|
async fn ensure_parent_dir(file_path : String) -> Unit {
  match file_path.rev_find("/") {
    Some(idx) => {
      let dir = file_path[:idx].to_owned()
      if !dir.is_empty() && !@fs.exists(dir) {
        @fs.mkdir(dir, permission=0o755, recursive=true)
      }
    }
    None => ()
  }
}

///|
async fn write_if_changed(path : String, content : String) -> Unit {
  ensure_parent_dir(path)
  if @fs.exists(path) {
    let prev = @fs.read_text(path) catch { _ => "" }
    if prev == content {
      return
    }
  }
  @fs.write_text(path, content)
  println("generated " + path)
}

///|
async fn prune_dir_except(
  dir : String,
  keep : Map[String, Bool],
  exts : Array[String],
) -> Unit {
  if !@fs.exists(dir) {
    return
  }
  let entries = @fs.readdir(dir, sort=true)
  for entry in entries {
    if entry.has_prefix(".") {
      continue
    }
    let full = @model.join_path(dir, entry)
    let kind = @fs.kind(full, follow_symlink=false) catch { _ => continue }
    match kind {
      Directory => {
        if entry == "hix" {
          continue
        }
        prune_dir_except(full, keep, exts)
        let rem = @fs.readdir(full, sort=true) catch { _ => [] }
        if rem.is_empty() {
          @fs.remove(full) catch {
            _ => ()
          }
        }
      }
      Regular =>
        if exts.iter().any(ext => entry.has_suffix(ext)) && !keep.contains(full) {
          @fs.remove(full)
          println("removed " + full)
        }
      _ => ()
    }
  }
}

///|
priv struct CliOpts {
  mut app_dir : String
  mut mod_dir : String
  mut gen_dir : String
  mut mw_dir : String
  mut hix_js_dir : String
  mut pkg_prefix : String
  mut app_rel : String
}

///|
fn infer_app_rel(pkg_prefix : String) -> String {
  if pkg_prefix == "anydb/api" {
    "."
  } else if pkg_prefix.has_prefix("anydb/api/") {
    pkg_prefix[10:].to_owned()
  } else {
    "."
  }
}

///|
fn parse_cli(args : Array[String]) -> CliOpts raise @model.HixGenError {
  let opts : CliOpts = {
    app_dir: ".",
    mod_dir: "",
    gen_dir: "",
    mw_dir: "",
    hix_js_dir: "hix/wire",
    pkg_prefix: "",
    app_rel: "",
  }
  let mut i = 1
  while i < args.length() {
    let arg = args[i]
    if arg == "--" {
      i += 1
      continue
    }
    if arg == "-h" || arg == "--help" {
      println(
        "Usage: hix-gen --pkg-prefix <mod/path> [--app <dir>] [--mod <dir>] [--gen <dir>] [--mw <dir>] [--hix-js <dir>] [--app-rel <rel>]",
      )
      return opts
    }
    if arg == "--app" ||
      arg == "--mod" ||
      arg == "--gen" ||
      arg == "--mw" ||
      arg == "--hix-js" ||
      arg == "--pkg-prefix" ||
      arg == "--app-rel" {
      if i + 1 >= args.length() {
        raise @model.InvalidCli("missing value after `\{arg}`")
      }
      let val = args[i + 1]
      match arg {
        "--app" => opts.app_dir = val
        "--mod" => opts.mod_dir = val
        "--gen" => opts.gen_dir = val
        "--mw" => opts.mw_dir = val
        "--hix-js" => opts.hix_js_dir = val
        "--pkg-prefix" => opts.pkg_prefix = val
        "--app-rel" => opts.app_rel = val
        _ => ()
      }
      i += 2
      continue
    }
    raise @model.InvalidCli("unknown argument `\{arg}`")
  }
  if opts.pkg_prefix.is_empty() {
    raise @model.InvalidCli("--pkg-prefix is required (e.g. anydb/api/demo)")
  }
  if opts.mod_dir.is_empty() {
    opts.mod_dir = @model.join_path(opts.app_dir, "mod")
  }
  if opts.gen_dir.is_empty() {
    opts.gen_dir = @model.join_path(opts.app_dir, "gen")
  }
  if opts.mw_dir.is_empty() {
    opts.mw_dir = @model.join_path(opts.app_dir, "mw")
  }
  if opts.app_rel.is_empty() {
    opts.app_rel = infer_app_rel(opts.pkg_prefix)
  }
  opts
}

///|
async fn main {
  let args = @env.args()
  for a in args {
    if a == "-h" || a == "--help" {
      let _ = parse_cli(args)
      return
    }
  }
  let opts = parse_cli(args)
  let mod_pkg_prefix = @model.join_path(opts.pkg_prefix, "mod")
  let raw_mods = @scan.scan_mod_dir(opts.mod_dir, mod_pkg_prefix)
  let plan = @schema.build_plan(raw_mods)
  let api_out = @emit_mbt.emit_api(plan)
  let js_out = @emit_js.emit_js_files(plan)
  let site_out = @emit_site.emit_site(plan, opts.pkg_prefix, opts.app_rel)

  // 1. Write gen/api/ and prune stale generated files
  let api_dir = @model.join_path(opts.gen_dir, "api")
  let keep_api : Map[String, Bool] = Map([])
  let api_pkg_path = @model.join_path(api_dir, "moon.pkg")
  let handler_path = @model.join_path(api_dir, "handler.mbt")
  keep_api[api_pkg_path] = true
  keep_api[handler_path] = true
  write_if_changed(api_pkg_path, api_out.moon_pkg)
  write_if_changed(handler_path, api_out.handler_mbt)
  for mf in api_out.mod_files {
    let (slug, mbt_src, icode_opt) = mf
    let mbt_path = @model.join_path(api_dir, slug + ".mbt")
    keep_api[mbt_path] = true
    write_if_changed(mbt_path, mbt_src)
    if icode_opt is Some(icode_src) {
      let icode_path = @model.join_path(api_dir, slug + ".icode.mbt")
      keep_api[icode_path] = true
      write_if_changed(icode_path, icode_src)
    }
  }
  prune_dir_except(api_dir, keep_api, [".mbt"])

  // 2. Write gen/native/ and gen/cf/
  let native_dir = @model.join_path(opts.gen_dir, "native")
  for pair in site_out.native_files {
    write_if_changed(@model.join_path(native_dir, pair.0), pair.1)
  }
  let cf_dir = @model.join_path(opts.gen_dir, "cf")
  for pair in site_out.cf_files {
    write_if_changed(@model.join_path(cf_dir, pair.0), pair.1)
  }

  // 3. Write gen/js/ (runtime hix/_.js + _.d.ts + per-module files)
  let js_dir = @model.join_path(opts.gen_dir, "js")
  let hix_js_src = @fs.read_text(@model.join_path(opts.hix_js_dir, "_.js"))
  let hix_dts_src = @fs.read_text(@model.join_path(opts.hix_js_dir, "_.d.ts"))
  let hix_out_dir = @model.join_path(js_dir, "hix")
  write_if_changed(@model.join_path(hix_out_dir, "_.js"), hix_js_src)
  write_if_changed(@model.join_path(hix_out_dir, "_.d.ts"), hix_dts_src)
  let keep_js : Map[String, Bool] = Map([])
  for pair in js_out {
    let out_path = @model.join_path(js_dir, pair.0)
    keep_js[out_path] = true
    write_if_changed(out_path, pair.1)
  }
  prune_dir_except(js_dir, keep_js, [".js", ".d.ts"])

  // 4. Write default mw/ ONLY if mw.mbt does not exist yet
  let mw_mbt_path = @model.join_path(opts.mw_dir, "mw.mbt")
  if !@fs.exists(mw_mbt_path) {
    for pair in site_out.default_mw_files {
      let target = @model.join_path(opts.mw_dir, pair.0)
      if !@fs.exists(target) {
        write_if_changed(target, pair.1)
      }
    }
  }
}

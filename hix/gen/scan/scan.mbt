///|
fn is_skip_dir(name : String) -> Bool {
  name.has_prefix(".") ||
  name == "i18n" ||
  name == "_build" ||
  name == "node_modules" ||
  name == "target"
}

///|
fn is_api_mbt_file(name : String) -> Bool {
  name.has_suffix(".mbt") &&
  !name.has_suffix(".icode.mbt") &&
  !name.has_suffix("_test.mbt") &&
  !name.has_suffix("_wbtest.mbt")
}

///|
fn last_pkg_segment(path : String) -> String {
  match path.rev_find("/") {
    Some(idx) => path[idx + 1:].to_owned()
    None => path
  }
}

///|
fn strip_line_comment(line : String) -> String {
  let mut in_str = false
  let mut escaped = false
  for i in 0..<line.length() {
    let ch = line.unsafe_get(i)
    if in_str {
      if escaped {
        escaped = false
      } else if ch == '\\' {
        escaped = true
      } else if ch == '"' {
        in_str = false
      }
    } else if ch == '"' {
      in_str = true
    } else if ch == '/' &&
      i + 1 < line.length() &&
      line.unsafe_get(i + 1) == '/' {
      return line[:i].to_owned()
    }
  }
  line
}

///|
/// Parse `import { ... }` entries from a `moon.pkg` manifest into `alias -> full_pkg_path`.
pub fn parse_pkg_imports(pkg_text : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  let mut in_normal_import = false
  let mut in_ignored_import = false
  for raw_line in pkg_text.split("\n") {
    let line = strip_line_comment(raw_line.to_owned()).trim().to_owned()
    if line.is_empty() {
      continue
    }
    if !in_normal_import && !in_ignored_import {
      if line.has_prefix("import") {
        let rest = line[6:].trim().to_owned()
        if rest.has_prefix("\"") {
          if rest.contains("{") && !rest.contains("}") {
            in_ignored_import = true
          }
          continue
        }
        if rest.has_prefix("{") {
          in_normal_import = true
          let after = rest[1:].trim().to_owned()
          if after.contains("}") {
            in_normal_import = false
          }
          continue
        }
      }
      continue
    }
    if in_ignored_import {
      if line.contains("}") {
        in_ignored_import = false
      }
      continue
    }
    if line.contains("}") {
      in_normal_import = false
    }
    guard line.find("\"") is Some(q0) else { continue }
    let after_q0 = line[q0 + 1:].to_owned()
    guard after_q0.find("\"") is Some(q1) else { continue }
    let pkg_path = after_q0[:q1].to_owned()
    let tail = after_q0[q1 + 1:].trim().to_owned()
    let mut pkg_alias = last_pkg_segment(pkg_path)
    if tail.has_prefix("@") {
      let sb = StringBuilder()
      for ch in tail[1:] {
        if (ch >= 'a' && ch <= 'z') ||
          (ch >= 'A' && ch <= 'Z') ||
          (ch >= '0' && ch <= '9') ||
          ch == '_' {
          sb.write_char(ch)
        } else {
          break
        }
      }
      let parsed = sb.to_string()
      if !parsed.is_empty() {
        pkg_alias = parsed
      }
    }
    out[pkg_alias] = pkg_path
  }
  out
}

///|
async fn walk_mod_dir(
  dir : String,
  rel_path : String,
  mod_pkg_prefix : String,
  out : Array[@model.RawModSpec],
) -> Unit {
  let entries = @fs.readdir(dir, sort=true)
  let mbt_files : Array[String] = []
  let mut has_moon_pkg = false
  let subdirs : Array[String] = []
  for entry in entries {
    if is_skip_dir(entry) {
      continue
    }
    let full = @model.join_path(dir, entry)
    let kind = @fs.kind(full, follow_symlink=false) catch { _ => continue }
    match kind {
      Directory => subdirs.push(entry)
      Regular =>
        if entry == "moon.pkg" {
          has_moon_pkg = true
        } else if is_api_mbt_file(entry) {
          mbt_files.push(entry)
        }
      _ => ()
    }
  }
  if has_moon_pkg && !mbt_files.is_empty() && !rel_path.is_empty() {
    let pkg_text = @fs.read_text(@model.join_path(dir, "moon.pkg"))
    let imports = parse_pkg_imports(pkg_text)
    let files : Array[@model.RawFileSpec] = []
    for fname in mbt_files {
      let fpath = @model.join_path(dir, fname)
      files.push({ path: fpath, source: @fs.read_text(fpath), })
    }
    let slug = @model.slug_from_rel_path(rel_path)
    let pkg_path = @model.join_path(mod_pkg_prefix, rel_path)
    out.push({
      rel_path,
      slug,
      pkg_path,
      pkg_alias: "@mod_" + slug,
      imports,
      files,
    })
  }
  for sub in subdirs {
    let child_dir = @model.join_path(dir, sub)
    let child_rel = @model.join_path(rel_path, sub)
    walk_mod_dir(child_dir, child_rel, mod_pkg_prefix, out)
  }
}

///|
/// Recursively scan `<mod_dir>` for MoonBit packages (`moon.pkg` + `.mbt` sources).
pub async fn scan_mod_dir(
  mod_dir : String,
  mod_pkg_prefix : String,
) -> Array[@model.RawModSpec] {
  let out : Array[@model.RawModSpec] = []
  if !@fs.exists(mod_dir) {
    return out
  }
  walk_mod_dir(mod_dir, "", mod_pkg_prefix, out)
  out.sort_by((a, b) => a.rel_path.compare(b.rel_path))
  out
}

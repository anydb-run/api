///|
/// SQL transaction-control guard across multi-statement strings,
/// skipping whitespace, `--` line comments, nested `/* ... */` block comments,
/// single/double-quoted literals, and `$tag$...$tag$` dollar-quoted blocks.

///|
fn is_ws(cu : Int32) -> Bool {
  cu == 0x20 ||
  cu == 0x09 ||
  cu == 0x0A ||
  cu == 0x0B ||
  cu == 0x0C ||
  cu == 0x0D
}

///|
fn is_ident_char(cu : Int32) -> Bool {
  (cu >= 0x61 && cu <= 0x7A) ||
  (cu >= 0x41 && cu <= 0x5A) ||
  (cu >= 0x30 && cu <= 0x39) ||
  cu == 0x5F
}

///|
fn to_lower_cu(cu : Int32) -> Char {
  if cu >= 0x41 && cu <= 0x5A {
    (cu + 32).unsafe_to_char()
  } else {
    cu.unsafe_to_char()
  }
}

///|
fn skip_block_comment(sql : String, start : Int32, n : Int32) -> Int32 {
  let mut depth = 1
  let mut pos = start + 2
  while depth > 0 && pos < n {
    let cu = sql.unsafe_get(pos).to_int()
    if pos + 1 < n && cu == 0x2F && sql.unsafe_get(pos + 1).to_int() == 0x2A {
      depth += 1
      pos += 2
    } else if pos + 1 < n &&
      cu == 0x2A &&
      sql.unsafe_get(pos + 1).to_int() == 0x2F {
      depth -= 1
      pos += 2
    } else {
      pos += 1
    }
  }
  pos
}

///|
fn skip_line_comment(sql : String, start : Int32, n : Int32) -> Int32 {
  let mut pos = start + 2
  while pos < n {
    let cu = sql.unsafe_get(pos).to_int()
    if cu == 0x0A || cu == 0x0D {
      break
    }
    pos += 1
  }
  pos
}

///|
fn skip_sql_trivia(
  sql : String,
  start : Int32,
  n : Int32,
  skip_semi~ : Bool,
) -> Int32 {
  let mut pos = start
  while pos < n {
    let cu = sql.unsafe_get(pos).to_int()
    if is_ws(cu) || (skip_semi && cu == 0x3B) {
      pos += 1
    } else if pos + 1 < n &&
      cu == 0x2D &&
      sql.unsafe_get(pos + 1).to_int() == 0x2D {
      pos = skip_line_comment(sql, pos, n)
    } else if pos + 1 < n &&
      cu == 0x2F &&
      sql.unsafe_get(pos + 1).to_int() == 0x2A {
      pos = skip_block_comment(sql, pos, n)
    } else {
      break
    }
  }
  pos
}

///|
fn skip_quoted(
  sql : String,
  start : Int32,
  n : Int32,
  quote : Int32,
  escape_backslash~ : Bool = false,
) -> Int32 {
  let mut pos = start + 1
  while pos < n {
    let cu = sql.unsafe_get(pos).to_int()
    if escape_backslash && cu == 0x5C {
      pos = if pos + 2 <= n { pos + 2 } else { n }
    } else if cu == quote {
      if pos + 1 < n && sql.unsafe_get(pos + 1).to_int() == quote {
        pos += 2
      } else {
        return pos + 1
      }
    } else {
      pos += 1
    }
  }
  pos
}

///|
fn dollar_tag_end(sql : String, start : Int32, n : Int32) -> Int32? {
  let mut pos = start + 1
  if pos < n {
    let first = sql.unsafe_get(pos).to_int()
    if first == 0x24 {
      return Some(pos + 1)
    }
    if !((first >= 0x61 && first <= 0x7A) ||
      (first >= 0x41 && first <= 0x5A) ||
      first == 0x5F) {
      return None
    }
    pos += 1
    while pos < n {
      let cu = sql.unsafe_get(pos).to_int()
      if cu == 0x24 {
        return Some(pos + 1)
      }
      if !is_ident_char(cu) {
        return None
      }
      pos += 1
    }
  }
  None
}

///|
fn match_slice_eq(sql : String, a : Int32, b : Int32, len : Int32) -> Bool {
  for i in 0..<len {
    if sql.unsafe_get(a + i) != sql.unsafe_get(b + i) {
      return false
    }
  }
  true
}

///|
fn skip_dollar_quoted(sql : String, start : Int32, n : Int32) -> Int32? {
  guard dollar_tag_end(sql, start, n) is Some(tag_end) else { return None }
  let tag_len = tag_end - start
  let mut pos = tag_end
  while pos + tag_len <= n {
    if sql.unsafe_get(pos).to_int() == 0x24 &&
      match_slice_eq(sql, start, pos, tag_len) {
      return Some(pos + tag_len)
    }
    pos += 1
  }
  Some(n)
}

///|
fn scan_word_end(sql : String, start : Int32, n : Int32) -> Int32 {
  let mut pos = start
  while pos < n {
    let cu = sql.unsafe_get(pos).to_int()
    if is_ident_char(cu) || cu == 0x24 {
      pos += 1
    } else {
      break
    }
  }
  pos
}

///|
fn word_eq_lower(
  sql : String,
  start : Int32,
  end : Int32,
  lower_kw : String,
) -> Bool {
  let len = end - start
  if len != lower_kw.length() {
    return false
  }
  for i in 0..<len {
    if to_lower_cu(sql.unsafe_get(start + i).to_int()) !=
      lower_kw.unsafe_get(i).to_int().unsafe_to_char() {
      return false
    }
  }
  true
}

///|
fn starts_with_esc_string(sql : String, pos : Int32, n : Int32) -> Bool {
  pos + 1 < n &&
  (sql.unsafe_get(pos).to_int() == 0x45 || sql.unsafe_get(pos).to_int() == 0x65) &&
  sql.unsafe_get(pos + 1).to_int() == 0x27
}

///|
fn check_stmt_tx_control(
  sql : String,
  start : Int32,
  n : Int32,
) -> (Bool, Int32) {
  let e1 = scan_word_end(sql, start, n)
  if word_eq_lower(sql, start, e1, "begin") ||
    word_eq_lower(sql, start, e1, "start") ||
    word_eq_lower(sql, start, e1, "commit") ||
    word_eq_lower(sql, start, e1, "end") ||
    word_eq_lower(sql, start, e1, "abort") {
    return (true, e1)
  }
  if word_eq_lower(sql, start, e1, "prepare") {
    let p2 = skip_sql_trivia(sql, e1, n, skip_semi=false)
    if starts_with_esc_string(sql, p2, n) {
      return (false, p2)
    }
    let e2 = scan_word_end(sql, p2, n)
    return (word_eq_lower(sql, p2, e2, "transaction"), e2)
  }
  if word_eq_lower(sql, start, e1, "rollback") {
    let p2 = skip_sql_trivia(sql, e1, n, skip_semi=false)
    let e2 = scan_word_end(sql, p2, n)
    if word_eq_lower(sql, p2, e2, "to") {
      return (false, e2)
    }
    if word_eq_lower(sql, p2, e2, "work") ||
      word_eq_lower(sql, p2, e2, "transaction") {
      let p4 = skip_sql_trivia(sql, e2, n, skip_semi=false)
      let e3 = scan_word_end(sql, p4, n)
      return (!word_eq_lower(sql, p4, e3, "to"), e3)
    }
    return (true, e1)
  }
  (false, e1)
}

///|
/// When the word at `start..end` is `BEGIN` followed by `ATOMIC`, return the
/// position after `ATOMIC` (start of a SQL-standard function body).
fn begin_atomic_end(
  sql : String,
  start : Int32,
  end : Int32,
  n : Int32,
) -> Int32? {
  if !word_eq_lower(sql, start, end, "begin") {
    return None
  }
  let p2 = skip_sql_trivia(sql, end, n, skip_semi=false)
  let e2 = scan_word_end(sql, p2, n)
  if word_eq_lower(sql, p2, e2, "atomic") {
    Some(e2)
  } else {
    None
  }
}

///|
/// Return `true` when any statement inside `sql` is a transaction control statement
/// (`BEGIN`, `START`, `COMMIT`, `END`, `ROLLBACK` excluding `ROLLBACK TO [SAVEPOINT]`,
/// `ABORT`, or `PREPARE TRANSACTION`). Statements inside a SQL-standard
/// `BEGIN ATOMIC ... END` function body are not transaction control.
pub fn is_tx_control_sql(sql : String) -> Bool {
  let n = sql.length()
  let mut pos = 0
  let mut at_stmt_start = true
  let mut atomic_depth = 0
  while pos < n {
    if at_stmt_start {
      pos = skip_sql_trivia(sql, pos, n, skip_semi=true)
      if pos >= n {
        break
      }
      at_stmt_start = false
      let cu = sql.unsafe_get(pos).to_int()
      if starts_with_esc_string(sql, pos, n) {
        pos = skip_quoted(sql, pos + 1, n, 0x27, escape_backslash=true)
      } else if is_ident_char(cu) {
        if atomic_depth > 0 {
          let e1 = scan_word_end(sql, pos, n)
          if word_eq_lower(sql, pos, e1, "end") {
            atomic_depth -= 1
          } else if begin_atomic_end(sql, pos, e1, n) is Some(next_pos) {
            atomic_depth += 1
            at_stmt_start = true
            pos = next_pos
            continue
          }
          pos = e1
        } else {
          let (is_ctrl, next_pos) = check_stmt_tx_control(sql, pos, n)
          if is_ctrl {
            return true
          }
          pos = next_pos
        }
      }
      continue
    }
    let cu = sql.unsafe_get(pos).to_int()
    if cu == 0x3B {
      at_stmt_start = true
      pos += 1
    } else if starts_with_esc_string(sql, pos, n) {
      pos = skip_quoted(sql, pos + 1, n, 0x27, escape_backslash=true)
    } else if is_ident_char(cu) {
      let e1 = scan_word_end(sql, pos, n)
      match begin_atomic_end(sql, pos, e1, n) {
        Some(next_pos) => {
          atomic_depth += 1
          // The body's first statement (or the closing `END`) starts here.
          at_stmt_start = true
          pos = next_pos
        }
        None => pos = e1
      }
    } else if cu == 0x27 || cu == 0x22 {
      pos = skip_quoted(sql, pos, n, cu)
    } else if cu == 0x24 {
      match skip_dollar_quoted(sql, pos, n) {
        Some(next_pos) => pos = next_pos
        None => pos += 1
      }
    } else if pos + 1 < n &&
      cu == 0x2D &&
      sql.unsafe_get(pos + 1).to_int() == 0x2D {
      pos = skip_line_comment(sql, pos, n)
    } else if pos + 1 < n &&
      cu == 0x2F &&
      sql.unsafe_get(pos + 1).to_int() == 0x2A {
      pos = skip_block_comment(sql, pos, n)
    } else {
      pos += 1
    }
  }
  false
}

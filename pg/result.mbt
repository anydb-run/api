///|
/// Asynchronous `LISTEN`/`NOTIFY` notification received from PostgreSQL.
#derive(Eq, Debug)
pub struct Notification {
  pid : Int32
  channel : String
  payload : String
}

///|
fn build_col_index(columns : Array[@pg_proto.Column]) -> Map[String, Int32]? {
  if columns.length() <= 8 {
    return None
  }
  let map : Map[String, Int32] = Map([], capacity=columns.length())
  for i, col in columns {
    if !map.contains(col.name) {
      map[col.name] = i
    }
  }
  Some(map)
}

///|
/// Single result row returned by a PostgreSQL query.
#derive(Eq, Debug)
pub struct Row {
  columns : Array[@pg_proto.Column]
  values : Array[@pg_proto.Value]
  priv col_index : Map[String, Int32]?
}

///|
/// Return the number of columns in the row.
pub fn Row::length(self : Row) -> Int32 {
  self.values.length()
}

///|
/// Return `true` if the row has zero columns.
pub fn Row::is_empty(self : Row) -> Bool {
  self.values.is_empty()
}

///|
/// Return the column value at `index` (panics if out of bounds).
#alias("_[_]")
pub fn Row::at(self : Row, index : Int32) -> @pg_proto.Value {
  self.values[index]
}

///|
/// Return the column value at `index`, or `None` if out of bounds.
pub fn Row::get(self : Row, index : Int32) -> @pg_proto.Value? {
  if index >= 0 && index < self.values.length() {
    Some(self.values[index])
  } else {
    None
  }
}

///|
/// Return the zero-based index of the first column named `name`, if present.
pub fn Row::column_index(self : Row, name : String) -> Int32? {
  if self.col_index is Some(map) {
    return map.get(name)
  }
  for i, col in self.columns {
    if col.name == name {
      return Some(i)
    }
  }
  None
}

///|
/// Return the value of the column named `name`, or `None` if not found.
pub fn Row::get_by_name(self : Row, name : String) -> @pg_proto.Value? {
  match self.column_index(name) {
    Some(i) if i < self.values.length() => Some(self.values[i])
    _ => None
  }
}

///|
/// Decode the column at `index` into type `T` using `FromSql`.
pub fn[T : @pg_proto.FromSql] Row::decode(
  self : Row,
  index : Int32,
) -> T raise PgError {
  if index < 0 || index >= self.values.length() {
    raise Decode("column index \{index} out of bounds")
  }
  T::from_value(self.values[index]) catch {
    DecodeError(msg) => raise Decode(msg)
  }
}

///|
/// Decode the column named `name` into type `T` using `FromSql`.
pub fn[T : @pg_proto.FromSql] Row::decode_by_name(
  self : Row,
  name : String,
) -> T raise PgError {
  match self.column_index(name) {
    Some(idx) => self.decode(idx)
    None => raise Decode("column '\{name}' not found")
  }
}

///|
/// Result set returned by a PostgreSQL query execution.
#derive(Eq, Debug)
pub struct QueryResult {
  columns : Array[@pg_proto.Column]
  rows : Array[Row]
  command_tag : String
  affected_rows : Int64
}

///|
/// Return the number of rows in the result.
pub fn QueryResult::length(self : QueryResult) -> Int32 {
  self.rows.length()
}

///|
/// Return `true` if the result contains zero rows.
pub fn QueryResult::is_empty(self : QueryResult) -> Bool {
  self.rows.is_empty()
}

///|
/// Return the row at `index` (panics if out of bounds).
#alias("_[_]")
pub fn QueryResult::at(self : QueryResult, index : Int32) -> Row {
  self.rows[index]
}

///|
/// Return the row at `index`, or `None` if out of bounds.
pub fn QueryResult::get(self : QueryResult, index : Int32) -> Row? {
  if index >= 0 && index < self.rows.length() {
    Some(self.rows[index])
  } else {
    None
  }
}

///|
/// Return the column names in result-set order.
pub fn QueryResult::column_names(self : QueryResult) -> Array[String] {
  self.columns.map(col => col.name)
}

///|
/// Return the first row of the result, or `None` if empty.
pub fn QueryResult::first(self : QueryResult) -> Row? {
  if self.rows.is_empty() {
    None
  } else {
    Some(self.rows[0])
  }
}

///|
/// Decode the first column of the first row as `T`, or `None` if empty.
pub fn[T : @pg_proto.FromSql] QueryResult::scalar(
  self : QueryResult,
) -> T? raise PgError {
  match self.first() {
    Some(row) if row.length() > 0 => Some(row.decode(0))
    _ => None
  }
}

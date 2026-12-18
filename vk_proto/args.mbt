///|
/// Command argument builders for Valkey.

///|
/// Build arguments for a RESP3 `HELLO 3` handshake with optional `AUTH` and `SETNAME`.
pub fn hello_args(
  username~ : String? = None,
  password~ : String? = None,
  client_name~ : String? = None,
) -> Array[Arg] {
  let args : Array[Arg] = [Text("HELLO"), Text("3")]
  match (username, password) {
    (Some(user), Some(pass)) => {
      args.push(Text("AUTH"))
      args.push(Text(user))
      args.push(Text(pass))
    }
    (None, Some(pass)) => {
      args.push(Text("AUTH"))
      args.push(Text("default"))
      args.push(Text(pass))
    }
    _ => ()
  }
  if client_name is Some(name) {
    args.push(Text("SETNAME"))
    args.push(Text(name))
  }
  args
}

///|
/// Build arguments for an `AUTH` command with an optional ACL username.
pub fn auth_args(username~ : String? = None, password~ : String) -> Array[Arg] {
  match username {
    Some(user) => [Text("AUTH"), Text(user), Text(password)]
    None => [Text("AUTH"), Text(password)]
  }
}

///|
/// Build arguments for a `SELECT` database command.
pub fn select_args(database : Int32) -> Array[Arg] {
  [Text("SELECT"), Int(database.to_int64())]
}

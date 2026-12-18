///|
pub impl Default for Address with fn default() -> Address {
  { x0: b'\x00', x1: b'\x00', x2: b'\x00', x3: b'\x00', }
}

///|
pub impl @protobuf.Sized for Address with fn size_of(self) -> UInt32 {
  let mut size = 0U
  if self.x0 != b'\x00' {
    size += @protobuf.size_of_field(1U, @protobuf.size_of(self.x0.to_uint()))
  }
  if self.x1 != b'\x00' {
    size += @protobuf.size_of_field(2U, @protobuf.size_of(self.x1.to_uint()))
  }
  if self.x2 != b'\x00' {
    size += @protobuf.size_of_field(3U, @protobuf.size_of(self.x2.to_uint()))
  }
  if self.x3 != b'\x00' {
    size += @protobuf.size_of_field(4U, @protobuf.size_of(self.x3.to_uint()))
  }
  size
}

///|
pub impl @protobuf.Write for Address with fn write(
  self : Address,
  writer : &@protobuf.Writer,
) -> Unit raise {
  if self.x0 != b'\x00' {
    writer |> @protobuf.write_varint(8UL)
    writer |> @protobuf.write_uint32(self.x0.to_uint())
  }
  if self.x1 != b'\x00' {
    writer |> @protobuf.write_varint(16UL)
    writer |> @protobuf.write_uint32(self.x1.to_uint())
  }
  if self.x2 != b'\x00' {
    writer |> @protobuf.write_varint(24UL)
    writer |> @protobuf.write_uint32(self.x2.to_uint())
  }
  if self.x3 != b'\x00' {
    writer |> @protobuf.write_varint(32UL)
    writer |> @protobuf.write_uint32(self.x3.to_uint())
  }
}

///|
pub impl @protobuf.Read for Address with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Address raise {
  let mut x0 = b'\x00'
  let mut x1 = b'\x00'
  let mut x2 = b'\x00'
  let mut x3 = b'\x00'
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => x0 = (reader |> @protobuf.read_uint32()).to_byte()
      (2U, _) => x1 = (reader |> @protobuf.read_uint32()).to_byte()
      (3U, _) => x2 = (reader |> @protobuf.read_uint32()).to_byte()
      (4U, _) => x3 = (reader |> @protobuf.read_uint32()).to_byte()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { x0, x1, x2, x3, }
}

///|
pub impl Default for Log with fn default() -> Log {
  {
    address: Default::default(),
    identity: "",
    userid: "",
    date: "",
    request: "",
    code: (0 : UInt16),
    size: 0UL,
  }
}

///|
pub impl @protobuf.Sized for Log with fn size_of(self) -> UInt32 {
  let mut size = @protobuf.size_of_length_delimited_field(
    1U,
    @protobuf.size_of(self.address),
  )
  if self.identity != "" {
    size += @protobuf.size_of_length_delimited_field(
      2U,
      @protobuf.size_of(self.identity),
    )
  }
  if self.userid != "" {
    size += @protobuf.size_of_length_delimited_field(
      3U,
      @protobuf.size_of(self.userid),
    )
  }
  if self.date != "" {
    size += @protobuf.size_of_length_delimited_field(
      4U,
      @protobuf.size_of(self.date),
    )
  }
  if self.request != "" {
    size += @protobuf.size_of_length_delimited_field(
      5U,
      @protobuf.size_of(self.request),
    )
  }
  if self.code != (0 : UInt16) {
    size += @protobuf.size_of_field(6U, @protobuf.size_of(self.code.to_uint()))
  }
  if self.size != 0UL {
    size += @protobuf.size_of_field(7U, @protobuf.size_of(self.size))
  }
  size
}

///|
pub impl @protobuf.Write for Log with fn write(
  self : Log,
  writer : &@protobuf.Writer,
) -> Unit raise {
  writer |> @protobuf.write_varint(10UL)
  writer |> @protobuf.write_message(self.address)
  if self.identity != "" {
    writer |> @protobuf.write_varint(18UL)
    writer |> @protobuf.write_string(self.identity)
  }
  if self.userid != "" {
    writer |> @protobuf.write_varint(26UL)
    writer |> @protobuf.write_string(self.userid)
  }
  if self.date != "" {
    writer |> @protobuf.write_varint(34UL)
    writer |> @protobuf.write_string(self.date)
  }
  if self.request != "" {
    writer |> @protobuf.write_varint(42UL)
    writer |> @protobuf.write_string(self.request)
  }
  if self.code != (0 : UInt16) {
    writer |> @protobuf.write_varint(48UL)
    writer |> @protobuf.write_uint32(self.code.to_uint())
  }
  if self.size != 0UL {
    writer |> @protobuf.write_varint(56UL)
    writer |> @protobuf.write_uint64(self.size)
  }
}

///|
pub impl @protobuf.Read for Log with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Log raise {
  let mut address = Default::default()
  let mut identity = ""
  let mut userid = ""
  let mut date = ""
  let mut request = ""
  let mut code : UInt16 = (0 : UInt16)
  let mut size = 0UL
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => address = reader |> @protobuf.read_message()
      (2U, _) => identity = reader |> @protobuf.read_string()
      (3U, _) => userid = reader |> @protobuf.read_string()
      (4U, _) => date = reader |> @protobuf.read_string()
      (5U, _) => request = reader |> @protobuf.read_string()
      (6U, _) => code = (reader |> @protobuf.read_uint32()).to_uint16()
      (7U, _) => size = reader |> @protobuf.read_uint64()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { address, identity, userid, date, request, code, size, }
}

///|
pub impl Default for Logs with fn default() -> Logs {
  { logs: [], }
}

///|
pub impl @protobuf.Sized for Logs with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for item in self.logs {
    size += @protobuf.size_of_length_delimited_field(
      1U,
      @protobuf.size_of(item),
    )
  }
  size
}

///|
pub impl @protobuf.Write for Logs with fn write(
  self : Logs,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for item in self.logs {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_message(item)
  }
}

///|
pub impl @protobuf.Read for Logs with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Logs raise {
  let logs : Array[Log] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => logs.push(reader |> @protobuf.read_message())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { logs, }
}

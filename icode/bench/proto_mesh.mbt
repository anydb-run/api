///|
pub impl Default for Vector3 with fn default() -> Vector3 {
  let z = Float::from_int(0)
  { x: z, y: z, z, }
}

///|
pub impl @protobuf.Sized for Vector3 with fn size_of(self) -> UInt32 {
  let z = Float::from_int(0)
  let mut size = 0U
  if self.x != z {
    size += 5U
  }
  if self.y != z {
    size += 5U
  }
  if self.z != z {
    size += 5U
  }
  size
}

///|
pub impl @protobuf.Write for Vector3 with fn write(
  self : Vector3,
  writer : &@protobuf.Writer,
) -> Unit raise {
  let z = Float::from_int(0)
  if self.x != z {
    writer |> @protobuf.write_varint(13UL)
    writer |> @protobuf.write_float(self.x)
  }
  if self.y != z {
    writer |> @protobuf.write_varint(21UL)
    writer |> @protobuf.write_float(self.y)
  }
  if self.z != z {
    writer |> @protobuf.write_varint(29UL)
    writer |> @protobuf.write_float(self.z)
  }
}

///|
pub impl @protobuf.Read for Vector3 with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Vector3 raise {
  let z = Float::from_int(0)
  let mut x = z
  let mut y = z
  let mut zv = z
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => x = reader |> @protobuf.read_float()
      (2U, _) => y = reader |> @protobuf.read_float()
      (3U, _) => zv = reader |> @protobuf.read_float()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { x, y, z: zv, }
}

///|
pub impl Default for Triangle with fn default() -> Triangle {
  let d = Default::default()
  { v0: d, v1: d, v2: d, normal: d, }
}

///|
pub impl @protobuf.Sized for Triangle with fn size_of(self) -> UInt32 {
  let mut size = 0U
  size += @protobuf.size_of_length_delimited_field(
    1U,
    @protobuf.size_of(self.v0),
  )
  size += @protobuf.size_of_length_delimited_field(
    2U,
    @protobuf.size_of(self.v1),
  )
  size += @protobuf.size_of_length_delimited_field(
    3U,
    @protobuf.size_of(self.v2),
  )
  size += @protobuf.size_of_length_delimited_field(
    4U,
    @protobuf.size_of(self.normal),
  )
  size
}

///|
pub impl @protobuf.Write for Triangle with fn write(
  self : Triangle,
  writer : &@protobuf.Writer,
) -> Unit raise {
  writer |> @protobuf.write_varint(10UL)
  writer |> @protobuf.write_message(self.v0)
  writer |> @protobuf.write_varint(18UL)
  writer |> @protobuf.write_message(self.v1)
  writer |> @protobuf.write_varint(26UL)
  writer |> @protobuf.write_message(self.v2)
  writer |> @protobuf.write_varint(34UL)
  writer |> @protobuf.write_message(self.normal)
}

///|
pub impl @protobuf.Read for Triangle with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Triangle raise {
  let mut v0 = Default::default()
  let mut v1 = Default::default()
  let mut v2 = Default::default()
  let mut normal = Default::default()
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => v0 = reader |> @protobuf.read_message()
      (2U, _) => v1 = reader |> @protobuf.read_message()
      (3U, _) => v2 = reader |> @protobuf.read_message()
      (4U, _) => normal = reader |> @protobuf.read_message()
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { v0, v1, v2, normal, }
}

///|
pub impl Default for Mesh with fn default() -> Mesh {
  { triangles: [], }
}

///|
pub impl @protobuf.Sized for Mesh with fn size_of(self) -> UInt32 {
  let mut size = 0U
  for item in self.triangles {
    size += @protobuf.size_of_length_delimited_field(
      1U,
      @protobuf.size_of(item),
    )
  }
  size
}

///|
pub impl @protobuf.Write for Mesh with fn write(
  self : Mesh,
  writer : &@protobuf.Writer,
) -> Unit raise {
  for item in self.triangles {
    writer |> @protobuf.write_varint(10UL)
    writer |> @protobuf.write_message(item)
  }
}

///|
pub impl @protobuf.Read for Mesh with fn read_with_limit(
  reader : @protobuf.LimitedReader[&@protobuf.Reader],
) -> Mesh raise {
  let triangles : Array[Triangle] = []
  while (reader |> @protobuf.read_next_message_field()) is Some((fno, wire)) {
    match (fno, wire) {
      (1U, _) => triangles.push(reader |> @protobuf.read_message())
      _ => reader |> @protobuf.skip_message_field_by_number(fno, wire)
    }
  }
  { triangles, }
}

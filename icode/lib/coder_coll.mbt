///|
/// Columnar `Array[T]` encoder.
pub struct ArrayEnc[T] {
  priv len_enc : LenEnc
  priv el : AnyEnc[T]
}

///|
/// Creates an `ArrayEnc[T]`.
pub fn[T] ArrayEnc::new(el : AnyEnc[T]) -> ArrayEnc[T] {
  { len_enc: LenEnc::new(), el, }
}

///|
/// Reserves length slots for `n` arrays.
#inline
pub fn[T] ArrayEnc::reserve(self : ArrayEnc[T], n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `Array[T]`.
#inline
pub fn[T] ArrayEnc::encode(self : ArrayEnc[T], v : Array[T]) -> Unit {
  let n = v.length()
  self.len_enc.push(n)
  if n != 0 {
    self.el.reserve(n)
    for item in v {
      self.el.encode(item)
    }
  }
}

///|
/// Flushes length and element columns into `out`.
pub fn[T] ArrayEnc::collect(self : ArrayEnc[T], out : Out) -> Unit {
  self.len_enc.collect(out)
  self.el.collect(out)
}

///|
/// Columnar `Array[T]` decoder.
pub struct ArrayDec[T] {
  priv len_dec : LenDec
  priv el : AnyDec[T]
}

///|
/// Creates an `ArrayDec[T]`.
pub fn[T] ArrayDec::new(el : AnyDec[T]) -> ArrayDec[T] {
  { len_dec: LenDec::new(), el, }
}

///|
/// Populates `n` arrays from `inp`.
pub fn[T] ArrayDec::populate(
  self : ArrayDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.len_dec.populate(inp, n)
  self.el.populate(inp, self.len_dec.sum())
}

///|
/// Validates decoded array elements.
pub fn[T] ArrayDec::validate(self : ArrayDec[T]) -> Unit raise IcodeError {
  self.el.validate()
}

///|
/// Decodes the next `Array[T]`.
#inline
pub fn[T] ArrayDec::decode(self : ArrayDec[T]) -> Array[T] {
  let n = self.len_dec.next()
  let out = Array(capacity=n)
  for _ in 0..<n {
    out.push(self.el.decode())
  }
  out
}

///|
pub impl[T : Encode] Encode for Array[T] with fn icode_enc() {
  let e = ArrayEnc::new(T::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode] Decode for Array[T] with fn icode_dec() {
  let d = ArrayDec::new(T::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `FixedArray[T]` encoder.
pub struct FixedArrayEnc[T] {
  priv len_enc : LenEnc
  priv el : AnyEnc[T]
}

///|
/// Creates a `FixedArrayEnc[T]`.
pub fn[T] FixedArrayEnc::new(el : AnyEnc[T]) -> FixedArrayEnc[T] {
  { len_enc: LenEnc::new(), el, }
}

///|
/// Reserves length slots for `n` fixed arrays.
#inline
pub fn[T] FixedArrayEnc::reserve(self : FixedArrayEnc[T], n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `FixedArray[T]`.
#inline
pub fn[T] FixedArrayEnc::encode(
  self : FixedArrayEnc[T],
  v : FixedArray[T],
) -> Unit {
  let n = v.length()
  self.len_enc.push(n)
  if n != 0 {
    self.el.reserve(n)
    for item in v {
      self.el.encode(item)
    }
  }
}

///|
/// Flushes length and element columns into `out`.
pub fn[T] FixedArrayEnc::collect(self : FixedArrayEnc[T], out : Out) -> Unit {
  self.len_enc.collect(out)
  self.el.collect(out)
}

///|
/// Columnar `FixedArray[T]` decoder.
pub struct FixedArrayDec[T] {
  priv len_dec : LenDec
  priv el : AnyDec[T]
}

///|
/// Creates a `FixedArrayDec[T]`.
pub fn[T] FixedArrayDec::new(el : AnyDec[T]) -> FixedArrayDec[T] {
  { len_dec: LenDec::new(), el, }
}

///|
/// Populates `n` fixed arrays from `inp`.
pub fn[T] FixedArrayDec::populate(
  self : FixedArrayDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.len_dec.populate(inp, n)
  self.el.populate(inp, self.len_dec.sum())
}

///|
/// Validates decoded fixed-array elements.
pub fn[T] FixedArrayDec::validate(
  self : FixedArrayDec[T],
) -> Unit raise IcodeError {
  self.el.validate()
}

///|
/// Decodes the next `FixedArray[T]`.
#inline
pub fn[T] FixedArrayDec::decode(self : FixedArrayDec[T]) -> FixedArray[T] {
  let n = self.len_dec.next()
  FixedArray::makei(n, _ => self.el.decode())
}

///|
pub impl[T : Encode] Encode for FixedArray[T] with fn icode_enc() {
  let e = FixedArrayEnc::new(T::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode] Decode for FixedArray[T] with fn icode_dec() {
  let d = FixedArrayDec::new(T::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Option[T]` encoder.
pub struct OptEnc[T] {
  priv tag : BoolEnc
  priv some : AnyEnc[T]
}

///|
/// Creates an `OptEnc[T]`.
pub fn[T] OptEnc::new(some : AnyEnc[T]) -> OptEnc[T] {
  { tag: BoolEnc::new(), some, }
}

///|
/// Reserves presence tag slots for `n` optional values.
#inline
pub fn[T] OptEnc::reserve(self : OptEnc[T], n : Int32) -> Unit {
  self.tag.reserve(n)
}

///|
/// Encodes a single `T?`.
#inline
pub fn[T] OptEnc::encode(self : OptEnc[T], v : T?) -> Unit {
  match v {
    Some(x) => {
      self.tag.encode(true)
      self.some.reserve(1)
      self.some.encode(x)
    }
    None => self.tag.encode(false)
  }
}

///|
/// Flushes presence tags and `Some` payloads into `out`.
pub fn[T] OptEnc::collect(self : OptEnc[T], out : Out) -> Unit {
  self.tag.collect(out)
  self.some.collect(out)
}

///|
/// Columnar `Option[T]` decoder.
pub struct OptDec[T] {
  priv tag : BoolDec
  priv some : AnyDec[T]
}

///|
/// Creates an `OptDec[T]`.
pub fn[T] OptDec::new(some : AnyDec[T]) -> OptDec[T] {
  { tag: BoolDec::new(), some, }
}

///|
/// Populates `n` optional values from `inp`.
pub fn[T] OptDec::populate(
  self : OptDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  let true_n = self.tag.populate_count(inp, n)
  self.some.populate(inp, true_n)
}

///|
/// Validates decoded `Some` payloads.
pub fn[T] OptDec::validate(self : OptDec[T]) -> Unit raise IcodeError {
  self.some.validate()
}

///|
/// Decodes the next `T?`.
#inline
pub fn[T] OptDec::decode(self : OptDec[T]) -> T? {
  if self.tag.decode() {
    Some(self.some.decode())
  } else {
    None
  }
}

///|
pub impl[T : Encode] Encode for T? with fn icode_enc() {
  let e = OptEnc::new(T::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode] Decode for T? with fn icode_dec() {
  let d = OptDec::new(T::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Result[T, E]` encoder.
pub struct ResultEnc[T, E] {
  priv tag : BoolEnc
  priv ok : AnyEnc[T]
  priv err : AnyEnc[E]
}

///|
/// Creates a `ResultEnc[T, E]`.
pub fn[T, E] ResultEnc::new(ok : AnyEnc[T], err : AnyEnc[E]) -> ResultEnc[T, E] {
  { tag: BoolEnc::new(), ok, err, }
}

///|
/// Reserves tag slots for `n` results.
#inline
pub fn[T, E] ResultEnc::reserve(self : ResultEnc[T, E], n : Int32) -> Unit {
  self.tag.reserve(n)
}

///|
/// Encodes a single `Result[T, E]`.
#inline
pub fn[T, E] ResultEnc::encode(
  self : ResultEnc[T, E],
  v : Result[T, E],
) -> Unit {
  match v {
    Ok(a) => {
      self.tag.encode(true)
      self.ok.reserve(1)
      self.ok.encode(a)
    }
    Err(b) => {
      self.tag.encode(false)
      self.err.reserve(1)
      self.err.encode(b)
    }
  }
}

///|
/// Flushes tags, `Ok`, and `Err` columns into `out`.
pub fn[T, E] ResultEnc::collect(self : ResultEnc[T, E], out : Out) -> Unit {
  self.tag.collect(out)
  self.ok.collect(out)
  self.err.collect(out)
}

///|
/// Columnar `Result[T, E]` decoder.
pub struct ResultDec[T, E] {
  priv tag : BoolDec
  priv ok : AnyDec[T]
  priv err : AnyDec[E]
}

///|
/// Creates a `ResultDec[T, E]`.
pub fn[T, E] ResultDec::new(ok : AnyDec[T], err : AnyDec[E]) -> ResultDec[T, E] {
  { tag: BoolDec::new(), ok, err, }
}

///|
/// Populates `n` `Result[T, E]` values from `inp`.
pub fn[T, E] ResultDec::populate(
  self : ResultDec[T, E],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  let ok_n = self.tag.populate_count(inp, n)
  self.ok.populate(inp, ok_n)
  self.err.populate(inp, n - ok_n)
}

///|
/// Validates decoded `Ok` and `Err` payloads.
pub fn[T, E] ResultDec::validate(
  self : ResultDec[T, E],
) -> Unit raise IcodeError {
  self.ok.validate()
  self.err.validate()
}

///|
/// Decodes the next `Result[T, E]`.
#inline
pub fn[T, E] ResultDec::decode(self : ResultDec[T, E]) -> Result[T, E] {
  if self.tag.decode() {
    Ok(self.ok.decode())
  } else {
    Err(self.err.decode())
  }
}

///|
pub impl[T : Encode, E : Encode] Encode for Result[T, E] with fn icode_enc() {
  let e = ResultEnc::new(T::icode_enc(), E::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode, E : Decode] Decode for Result[T, E] with fn icode_dec() {
  let d = ResultDec::new(T::icode_dec(), E::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `Map[K, V]` encoder.
pub struct MapEnc[K, V] {
  priv len_enc : LenEnc
  priv k : AnyEnc[K]
  priv v : AnyEnc[V]
}

///|
/// Creates a `MapEnc[K, V]`.
pub fn[K, V] MapEnc::new(k : AnyEnc[K], v : AnyEnc[V]) -> MapEnc[K, V] {
  { len_enc: LenEnc::new(), k, v, }
}

///|
/// Reserves length slots for `n` maps.
pub fn[K, V] MapEnc::reserve(self : MapEnc[K, V], n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `Map[K, V]`.
pub fn[K, V] MapEnc::encode(self : MapEnc[K, V], m : Map[K, V]) -> Unit {
  let n = m.length()
  self.len_enc.push(n)
  if n != 0 {
    self.k.reserve(n)
    self.v.reserve(n)
    m.each((key, val) => {
      self.k.encode(key)
      self.v.encode(val)
    })
  }
}

///|
/// Flushes length, key, and value columns into `out`.
pub fn[K, V] MapEnc::collect(self : MapEnc[K, V], out : Out) -> Unit {
  self.len_enc.collect(out)
  self.k.collect(out)
  self.v.collect(out)
}

///|
/// Columnar `Map[K, V]` decoder with duplicate-key rejection.
pub struct MapDec[K, V] {
  priv len_dec : LenDec
  priv k : AnyDec[K]
  priv v : AnyDec[V]
  priv mut duplicate : Bool
}

///|
/// Creates a `MapDec[K, V]`.
pub fn[K, V] MapDec::new(k : AnyDec[K], v : AnyDec[V]) -> MapDec[K, V] {
  { len_dec: LenDec::new(), k, v, duplicate: false, }
}

///|
/// Populates `n` maps from `inp`.
pub fn[K, V] MapDec::populate(
  self : MapDec[K, V],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.duplicate = false
  self.len_dec.populate(inp, n)
  let total = self.len_dec.sum()
  self.k.populate(inp, total)
  self.v.populate(inp, total)
}

///|
/// Rejects duplicate keys and validates decoded keys/values.
pub fn[K, V] MapDec::validate(self : MapDec[K, V]) -> Unit raise IcodeError {
  if self.duplicate {
    raise DuplicateKey
  }
  self.k.validate()
  self.v.validate()
}

///|
/// Decodes the next `Map[K, V]`.
pub fn[K : Hash + Eq, V] MapDec::decode(self : MapDec[K, V]) -> Map[K, V] {
  let n = self.len_dec.next()
  let out = Map([], capacity=n)
  for _ in 0..<n {
    let key = self.k.decode()
    let val = self.v.decode()
    if out.contains(key) {
      self.duplicate = true
    }
    out.set(key, val)
  }
  out
}

///|
pub impl[K : Encode, V : Encode] Encode for Map[K, V] with fn icode_enc() {
  let e = MapEnc::new(K::icode_enc(), V::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[K : Decode + Hash + Eq, V : Decode] Decode for Map[K, V] with fn icode_dec() {
  let d = MapDec::new(Decode::icode_dec(), Decode::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `@sorted_map.SortedMap[K, V]` encoder.
pub struct SortedMapEnc[K, V] {
  priv len_enc : LenEnc
  priv k : AnyEnc[K]
  priv v : AnyEnc[V]
}

///|
/// Creates a `SortedMapEnc[K, V]`.
pub fn[K, V] SortedMapEnc::new(
  k : AnyEnc[K],
  v : AnyEnc[V],
) -> SortedMapEnc[K, V] {
  { len_enc: LenEnc::new(), k, v, }
}

///|
/// Reserves length slots for `n` sorted maps.
pub fn[K, V] SortedMapEnc::reserve(
  self : SortedMapEnc[K, V],
  n : Int32,
) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `SortedMap[K, V]`.
pub fn[K, V] SortedMapEnc::encode(
  self : SortedMapEnc[K, V],
  m : @sorted_map.SortedMap[K, V],
) -> Unit {
  let n = m.length()
  self.len_enc.push(n)
  if n != 0 {
    self.k.reserve(n)
    self.v.reserve(n)
    m.each((key, val) => {
      self.k.encode(key)
      self.v.encode(val)
    })
  }
}

///|
/// Flushes length, key, and value columns into `out`.
pub fn[K, V] SortedMapEnc::collect(
  self : SortedMapEnc[K, V],
  out : Out,
) -> Unit {
  self.len_enc.collect(out)
  self.k.collect(out)
  self.v.collect(out)
}

///|
/// Columnar `@sorted_map.SortedMap[K, V]` decoder with duplicate-key rejection.
pub struct SortedMapDec[K, V] {
  priv len_dec : LenDec
  priv k : AnyDec[K]
  priv v : AnyDec[V]
  priv mut duplicate : Bool
}

///|
/// Creates a `SortedMapDec[K, V]`.
pub fn[K, V] SortedMapDec::new(
  k : AnyDec[K],
  v : AnyDec[V],
) -> SortedMapDec[K, V] {
  { len_dec: LenDec::new(), k, v, duplicate: false, }
}

///|
/// Populates `n` sorted maps from `inp`.
pub fn[K, V] SortedMapDec::populate(
  self : SortedMapDec[K, V],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.duplicate = false
  self.len_dec.populate(inp, n)
  let total = self.len_dec.sum()
  self.k.populate(inp, total)
  self.v.populate(inp, total)
}

///|
/// Rejects duplicate keys and validates decoded keys/values.
pub fn[K, V] SortedMapDec::validate(
  self : SortedMapDec[K, V],
) -> Unit raise IcodeError {
  if self.duplicate {
    raise DuplicateKey
  }
  self.k.validate()
  self.v.validate()
}

///|
/// Decodes the next `SortedMap[K, V]`.
pub fn[K : Compare, V] SortedMapDec::decode(
  self : SortedMapDec[K, V],
) -> @sorted_map.SortedMap[K, V] {
  let n = self.len_dec.next()
  let out = @sorted_map.SortedMap([])
  for _ in 0..<n {
    let key = self.k.decode()
    let val = self.v.decode()
    if out.contains(key) {
      self.duplicate = true
    }
    out.set(key, val)
  }
  out
}

///|
pub impl[K : Encode, V : Encode] Encode for @sorted_map.SortedMap[K, V] with fn icode_enc() {
  let e = SortedMapEnc::new(Encode::icode_enc(), Encode::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[K : Decode + Compare, V : Decode] Decode for @sorted_map.SortedMap[
  K,
  V,
] with fn icode_dec() {
  let d = SortedMapDec::new(Decode::icode_dec(), Decode::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `@set.Set[T]` encoder.
pub struct SetEnc[T] {
  priv len_enc : LenEnc
  priv el : AnyEnc[T]
}

///|
/// Creates a `SetEnc[T]`.
pub fn[T] SetEnc::new(el : AnyEnc[T]) -> SetEnc[T] {
  { len_enc: LenEnc::new(), el, }
}

///|
/// Reserves length slots for `n` sets.
pub fn[T] SetEnc::reserve(self : SetEnc[T], n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `Set[T]`.
pub fn[T] SetEnc::encode(self : SetEnc[T], s : @set.Set[T]) -> Unit {
  let n = s.length()
  self.len_enc.push(n)
  if n != 0 {
    self.el.reserve(n)
    s.each(item => self.el.encode(item))
  }
}

///|
/// Flushes length and element columns into `out`.
pub fn[T] SetEnc::collect(self : SetEnc[T], out : Out) -> Unit {
  self.len_enc.collect(out)
  self.el.collect(out)
}

///|
/// Columnar `@set.Set[T]` decoder with duplicate-element rejection.
pub struct SetDec[T] {
  priv len_dec : LenDec
  priv el : AnyDec[T]
  priv mut duplicate : Bool
}

///|
/// Creates a `SetDec[T]`.
pub fn[T] SetDec::new(el : AnyDec[T]) -> SetDec[T] {
  { len_dec: LenDec::new(), el, duplicate: false, }
}

///|
/// Populates `n` sets from `inp`.
pub fn[T] SetDec::populate(
  self : SetDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.duplicate = false
  self.len_dec.populate(inp, n)
  self.el.populate(inp, self.len_dec.sum())
}

///|
/// Rejects duplicate elements and validates decoded items.
pub fn[T] SetDec::validate(self : SetDec[T]) -> Unit raise IcodeError {
  if self.duplicate {
    raise DuplicateKey
  }
  self.el.validate()
}

///|
/// Decodes the next `@set.Set[T]`.
pub fn[T : Hash + Eq] SetDec::decode(self : SetDec[T]) -> @set.Set[T] {
  let n = self.len_dec.next()
  let out = @set.Set([])
  for _ in 0..<n {
    let item = self.el.decode()
    if out.contains(item) {
      self.duplicate = true
    }
    out.insert(item)
  }
  out
}

///|
pub impl[T : Encode] Encode for @set.Set[T] with fn icode_enc() {
  let e = SetEnc::new(Encode::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode + Hash + Eq] Decode for @set.Set[T] with fn icode_dec() {
  let d = SetDec::new(Decode::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
/// Columnar `@sorted_set.SortedSet[T]` encoder.
pub struct SortedSetEnc[T] {
  priv len_enc : LenEnc
  priv el : AnyEnc[T]
}

///|
/// Creates a `SortedSetEnc[T]`.
pub fn[T] SortedSetEnc::new(el : AnyEnc[T]) -> SortedSetEnc[T] {
  { len_enc: LenEnc::new(), el, }
}

///|
/// Reserves length slots for `n` sorted sets.
pub fn[T] SortedSetEnc::reserve(self : SortedSetEnc[T], n : Int32) -> Unit {
  self.len_enc.reserve(n)
}

///|
/// Encodes a single `SortedSet[T]`.
pub fn[T] SortedSetEnc::encode(
  self : SortedSetEnc[T],
  s : @sorted_set.SortedSet[T],
) -> Unit {
  let n = s.length()
  self.len_enc.push(n)
  if n != 0 {
    self.el.reserve(n)
    s.each(item => self.el.encode(item))
  }
}

///|
/// Flushes length and element columns into `out`.
pub fn[T] SortedSetEnc::collect(self : SortedSetEnc[T], out : Out) -> Unit {
  self.len_enc.collect(out)
  self.el.collect(out)
}

///|
/// Columnar `@sorted_set.SortedSet[T]` decoder with duplicate-element rejection.
pub struct SortedSetDec[T] {
  priv len_dec : LenDec
  priv el : AnyDec[T]
  priv mut duplicate : Bool
}

///|
/// Creates a `SortedSetDec[T]`.
pub fn[T] SortedSetDec::new(el : AnyDec[T]) -> SortedSetDec[T] {
  { len_dec: LenDec::new(), el, duplicate: false, }
}

///|
/// Populates `n` sorted sets from `inp`.
pub fn[T] SortedSetDec::populate(
  self : SortedSetDec[T],
  inp : In,
  n : Int32,
) -> Unit raise IcodeError {
  self.duplicate = false
  self.len_dec.populate(inp, n)
  self.el.populate(inp, self.len_dec.sum())
}

///|
/// Rejects duplicate elements and validates decoded items.
pub fn[T] SortedSetDec::validate(
  self : SortedSetDec[T],
) -> Unit raise IcodeError {
  if self.duplicate {
    raise DuplicateKey
  }
  self.el.validate()
}

///|
/// Decodes the next `SortedSet[T]`.
pub fn[T : Compare] SortedSetDec::decode(
  self : SortedSetDec[T],
) -> @sorted_set.SortedSet[T] {
  let n = self.len_dec.next()
  let out = @sorted_set.SortedSet([])
  for _ in 0..<n {
    let item = self.el.decode()
    if out.contains(item) {
      self.duplicate = true
    }
    out.insert(item)
  }
  out
}

///|
pub impl[T : Encode] Encode for @sorted_set.SortedSet[T] with fn icode_enc() {
  let e = SortedSetEnc::new(Encode::icode_enc())
  AnyEnc::new(reserve=n => e.reserve(n), encode=v => e.encode(v), collect=o => {
    e.collect(o)
  })
}

///|
pub impl[T : Decode + Compare] Decode for @sorted_set.SortedSet[T] with fn icode_dec() {
  let d = SortedSetDec::new(Decode::icode_dec())
  AnyDec::new(
    populate=(inp, n) => d.populate(inp, n),
    validate=() => d.validate(),
    decode=() => d.decode(),
  )
}

///|
pub impl[A : Encode, B : Encode] Encode for (A, B) with fn icode_enc() {
  let ea = A::icode_enc()
  let eb = B::icode_enc()
  AnyEnc::new(
    reserve=n => {
      ea.reserve(n)
      eb.reserve(n)
    },
    encode=v => {
      ea.encode(v.0)
      eb.encode(v.1)
    },
    collect=o => {
      ea.collect(o)
      eb.collect(o)
    },
  )
}

///|
pub impl[A : Decode, B : Decode] Decode for (A, B) with fn icode_dec() {
  let da = A::icode_dec()
  let db = B::icode_dec()
  AnyDec::new(
    populate=(inp, n) => {
      da.populate(inp, n)
      db.populate(inp, n)
    },
    validate=() => {
      da.validate()
      db.validate()
    },
    decode=() => (da.decode(), db.decode()),
  )
}

///|
pub impl[A : Encode, B : Encode, C : Encode] Encode for (A, B, C) with fn icode_enc() {
  let ea = A::icode_enc()
  let eb = B::icode_enc()
  let ec = C::icode_enc()
  AnyEnc::new(
    reserve=n => {
      ea.reserve(n)
      eb.reserve(n)
      ec.reserve(n)
    },
    encode=v => {
      ea.encode(v.0)
      eb.encode(v.1)
      ec.encode(v.2)
    },
    collect=o => {
      ea.collect(o)
      eb.collect(o)
      ec.collect(o)
    },
  )
}

///|
pub impl[A : Decode, B : Decode, C : Decode] Decode for (A, B, C) with fn icode_dec() {
  let da = A::icode_dec()
  let db = B::icode_dec()
  let dc = C::icode_dec()
  AnyDec::new(
    populate=(inp, n) => {
      da.populate(inp, n)
      db.populate(inp, n)
      dc.populate(inp, n)
    },
    validate=() => {
      da.validate()
      db.validate()
      dc.validate()
    },
    decode=() => (da.decode(), db.decode(), dc.decode()),
  )
}

///|
pub impl[A : Encode, B : Encode, C : Encode, D : Encode] Encode for (A, B, C, D) with fn icode_enc() {
  let ea = A::icode_enc()
  let eb = B::icode_enc()
  let ec = C::icode_enc()
  let ed = D::icode_enc()
  AnyEnc::new(
    reserve=n => {
      ea.reserve(n)
      eb.reserve(n)
      ec.reserve(n)
      ed.reserve(n)
    },
    encode=v => {
      ea.encode(v.0)
      eb.encode(v.1)
      ec.encode(v.2)
      ed.encode(v.3)
    },
    collect=o => {
      ea.collect(o)
      eb.collect(o)
      ec.collect(o)
      ed.collect(o)
    },
  )
}

///|
pub impl[A : Decode, B : Decode, C : Decode, D : Decode] Decode for (A, B, C, D) with fn icode_dec() {
  let da = A::icode_dec()
  let db = B::icode_dec()
  let dc = C::icode_dec()
  let dd = D::icode_dec()
  AnyDec::new(
    populate=(inp, n) => {
      da.populate(inp, n)
      db.populate(inp, n)
      dc.populate(inp, n)
      dd.populate(inp, n)
    },
    validate=() => {
      da.validate()
      db.validate()
      dc.validate()
      dd.validate()
    },
    decode=() => (da.decode(), db.decode(), dc.decode(), dd.decode()),
  )
}

///|
pub impl[A : Encode, B : Encode, C : Encode, D : Encode, E : Encode] Encode for (
  A,
  B,
  C,
  D,
  E,
) with fn icode_enc() {
  let ea = A::icode_enc()
  let eb = B::icode_enc()
  let ec = C::icode_enc()
  let ed = D::icode_enc()
  let ee = E::icode_enc()
  AnyEnc::new(
    reserve=n => {
      ea.reserve(n)
      eb.reserve(n)
      ec.reserve(n)
      ed.reserve(n)
      ee.reserve(n)
    },
    encode=v => {
      ea.encode(v.0)
      eb.encode(v.1)
      ec.encode(v.2)
      ed.encode(v.3)
      ee.encode(v.4)
    },
    collect=o => {
      ea.collect(o)
      eb.collect(o)
      ec.collect(o)
      ed.collect(o)
      ee.collect(o)
    },
  )
}

///|
pub impl[A : Decode, B : Decode, C : Decode, D : Decode, E : Decode] Decode for (
  A,
  B,
  C,
  D,
  E,
) with fn icode_dec() {
  let da = A::icode_dec()
  let db = B::icode_dec()
  let dc = C::icode_dec()
  let dd = D::icode_dec()
  let de = E::icode_dec()
  AnyDec::new(
    populate=(inp, n) => {
      da.populate(inp, n)
      db.populate(inp, n)
      dc.populate(inp, n)
      dd.populate(inp, n)
      de.populate(inp, n)
    },
    validate=() => {
      da.validate()
      db.validate()
      dc.validate()
      dd.validate()
      de.validate()
    },
    decode=() => {
      (da.decode(), db.decode(), dc.decode(), dd.decode(), de.decode())
    },
  )
}

///|
pub impl[A : Encode, B : Encode, C : Encode, D : Encode, E : Encode, F : Encode] Encode for (
  A,
  B,
  C,
  D,
  E,
  F,
) with fn icode_enc() {
  let ea = A::icode_enc()
  let eb = B::icode_enc()
  let ec = C::icode_enc()
  let ed = D::icode_enc()
  let ee = E::icode_enc()
  let ef = F::icode_enc()
  AnyEnc::new(
    reserve=n => {
      ea.reserve(n)
      eb.reserve(n)
      ec.reserve(n)
      ed.reserve(n)
      ee.reserve(n)
      ef.reserve(n)
    },
    encode=v => {
      ea.encode(v.0)
      eb.encode(v.1)
      ec.encode(v.2)
      ed.encode(v.3)
      ee.encode(v.4)
      ef.encode(v.5)
    },
    collect=o => {
      ea.collect(o)
      eb.collect(o)
      ec.collect(o)
      ed.collect(o)
      ee.collect(o)
      ef.collect(o)
    },
  )
}

///|
pub impl[A : Decode, B : Decode, C : Decode, D : Decode, E : Decode, F : Decode] Decode for (
  A,
  B,
  C,
  D,
  E,
  F,
) with fn icode_dec() {
  let da = A::icode_dec()
  let db = B::icode_dec()
  let dc = C::icode_dec()
  let dd = D::icode_dec()
  let de = E::icode_dec()
  let df = F::icode_dec()
  AnyDec::new(
    populate=(inp, n) => {
      da.populate(inp, n)
      db.populate(inp, n)
      dc.populate(inp, n)
      dd.populate(inp, n)
      de.populate(inp, n)
      df.populate(inp, n)
    },
    validate=() => {
      da.validate()
      db.validate()
      dc.validate()
      dd.validate()
      de.validate()
      df.validate()
    },
    decode=() => {
      (
        da.decode(),
        db.decode(),
        dc.decode(),
        dd.decode(),
        de.decode(),
        df.decode(),
      )
    },
  )
}

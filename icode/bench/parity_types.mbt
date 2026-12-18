///|
#icode._
#derive(Eq, Debug)
pub struct UnitS {}

///|
#icode._
#derive(Eq, Debug)
pub struct PairT(Int32, String)

///|
#icode._
#derive(Eq, Debug)
pub struct InnerR {
  x : Int32
  y : Int32
}

///|
#icode._
#derive(Eq, Debug)
pub struct OuterR {
  inner : InnerR
  flag : Bool
  items : Array[Int32]
}

///|
#icode._
#derive(Eq, Debug)
pub enum Color {
  Red
  Green
  Blue
}

///|
#icode._
#derive(Eq, Debug)
pub enum SingleE {
  Only(Int32)
}

///|
#icode._
#derive(Eq, Debug)
pub enum Shape {
  Dot
  Circle(r~ : Double)
  Rect(Int32, Int32)
}

///|
#icode._
#derive(Eq, Debug)
pub struct EvoV1 {
  a : Int32
  b : String
}

///|
#icode._
#icode.default
#derive(Eq, Debug)
pub struct EvoV2 {
  a : Int32
  b : String
  extra : Array[Int32]
}

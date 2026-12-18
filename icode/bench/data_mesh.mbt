///|
#icode._
#derive(Eq, Debug)
pub struct Vector3 {
  x : Float
  y : Float
  z : Float
}

///|
fn Vector3::generate(rng : Pcg32) -> Vector3 {
  { x: rng.gen_f32(), y: rng.gen_f32(), z: rng.gen_f32(), }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Triangle {
  v0 : Vector3
  v1 : Vector3
  v2 : Vector3
  normal : Vector3
}

///|
fn Triangle::generate(rng : Pcg32) -> Triangle {
  {
    v0: Vector3::generate(rng),
    v1: Vector3::generate(rng),
    v2: Vector3::generate(rng),
    normal: Vector3::generate(rng),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Mesh {
  triangles : Array[Triangle]
}

///|
pub fn gen_mesh(n : Int32) -> Mesh {
  let rng = pi_rng()
  { triangles: Array::makei(n, _ => Triangle::generate(rng)), }
}

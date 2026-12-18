///|
#icode._
#derive(Eq, Debug)
pub struct Address {
  x0 : Byte
  x1 : Byte
  x2 : Byte
  x3 : Byte
}

///|
fn Address::generate(rng : Pcg32) -> Address {
  { x0: rng.gen_u8(), x1: rng.gen_u8(), x2: rng.gen_u8(), x3: rng.gen_u8(), }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Log {
  address : Address
  identity : String
  userid : String
  date : String
  request : String
  code : UInt16
  size : UInt64
}

///|
fn Log::generate(rng : Pcg32) -> Log {
  let userids : Array[String] = [
    "-", "alice", "bob", "carmen", "david", "eric", "frank", "george", "harry",
  ]
  let months : Array[String] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
    "Dec",
  ]
  let timezones : Array[String] = [
    "-1200", "-1100", "-1000", "-0900", "-0800", "-0700", "-0600", "-0500", "-0400",
    "-0300", "-0200", "-0100", "+0000", "+0100", "+0200", "+0300", "+0400", "+0500",
    "+0600", "+0700", "+0800", "+0900", "+1000", "+1100", "+1200",
  ]
  let d_day = rng.gen_range_int(1, 29)
  let d_mon = months[rng.gen_range_int(0, 12)]
  let d_yr = rng.gen_range_int(1970, 2022)
  let d_hr = rng.gen_range_int(0, 24)
  let d_min = rng.gen_range_int(0, 60)
  let d_sec = rng.gen_range_int(0, 60)
  let d_tz = timezones[rng.gen_range_int(0, 25)]
  let date = "\{d_day}/\{d_mon}/\{d_yr}:\{d_hr}:\{d_min}:\{d_sec} \{d_tz}"
  let codes : Array[Int32] = [
    100, 101, 102, 103, 200, 201, 202, 203, 204, 205, 206, 207, 208, 226, 300, 301,
    302, 303, 304, 305, 306, 307, 308, 400, 401, 402, 403, 404, 405, 406, 407, 408,
    409, 410, 411, 412, 413, 414, 415, 416, 417, 418, 421, 422, 423, 424, 425, 426,
    428, 429, 431, 451, 500, 501, 502, 503, 504, 505, 506, 507, 508, 510, 511,
  ]
  let methods : Array[String] = ["GET", "POST", "PUT", "UPDATE", "DELETE"]
  let routes : Array[String] = [
    "/favicon.ico", "/css/index.css", "/css/font-awsome.min.css", "/img/logo-full.svg",
    "/img/splash.jpg", "/api/login", "/api/logout",
  ]
  let protos : Array[String] = ["HTTP/1.0", "HTTP/1.1", "HTTP/2", "HTTP/3"]
  let req_m = methods[rng.gen_range_int(0, 5)]
  let req_r = routes[rng.gen_range_int(0, 7)]
  let req_p = protos[rng.gen_range_int(0, 4)]
  let request = "\{req_m} \{req_r} \{req_p}"
  {
    address: Address::generate(rng),
    identity: "-",
    userid: userids[rng.gen_range_int(0, userids.length())],
    date,
    request,
    code: codes[rng.gen_range_int(0, codes.length())].to_uint16(),
    size: rng.gen_range_u64(0UL, 100_000_000UL),
  }
}

///|
#icode._
#derive(Eq, Debug)
pub struct Logs {
  logs : Array[Log]
}

///|
pub fn gen_logs(n : Int32) -> Logs {
  let rng = pi_rng()
  { logs: Array::makei(n, _ => Log::generate(rng)), }
}

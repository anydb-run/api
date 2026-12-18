///|
/// macOS monotonic and wall-clock time source (`CLOCK_UPTIME_RAW` / `mach_timebase_info`).
pub struct MacClock {
  priv _unused : Int32
}

///|
pub fn MacClock::new() -> MacClock {
  { _unused: 0, }
}

///|
pub impl @trait.Clock for MacClock with fn mono_now_ns(_self) {
  @time.mono_ns()
}

///|
pub impl @trait.Clock for MacClock with fn wall_now_ms(_self) {
  @time.coarse_wall_ms()
}

///|
pub extend MacClock with @trait.Clock::{mono_now_ns, wall_now_ms}

///|
/// macOS hardware topology probed from `sysctlbyname("hw.perflevel*")`.
pub struct MacTopology {
  priv cpus : Array[@trait.CpuInfo]
}

///|
pub fn MacTopology::probe() -> MacTopology {
  let count = ffi_probe_topo_count()
  if count <= 0 {
    return { cpus: [{ id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, }], }
  }
  let ids = FixedArray::make(count, 0)
  let kinds = FixedArray::make(count, 0)
  let numas = FixedArray::make(count, 0)
  let smts = FixedArray::make(count, 0)
  let n = ffi_probe_topo_fill(ids, kinds, numas, smts, count)
  let cpus : Array[@trait.CpuInfo] = []
  for i in 0..<n {
    let kind : @trait.CoreKind = if kinds[i] == 1 { Eff } else { Perf }
    cpus.push({ id: ids[i], kind, numa: NumaId(numas[i]), smt_group: smts[i], })
  }
  if cpus.is_empty() {
    cpus.push({ id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, })
  }
  { cpus, }
}

///|
pub impl @trait.Topology for MacTopology with fn allowed_cpus(self) {
  self.cpus[:]
}

///|
pub impl @trait.Topology for MacTopology with fn pin_current(_self, cpu) {
  let kind : Int32 = if cpu.kind is Eff { 1 } else { 0 }
  ffi_pin_current(cpu.id, kind) != 0
}

///|
pub impl @trait.Topology for MacTopology with fn pin_verify(_self, cpu_id) {
  ffi_pin_verify(cpu_id) != 0
}

///|
pub extend MacTopology with @trait.Topology::{
  allowed_cpus,
  pin_current,
  pin_verify,
}

///|
pub fn cpu_count() -> Int32 {
  let n = ffi_cpu_count()
  if n < 1 {
    1
  } else {
    n
  }
}

///|
pub fn pin_current_cpu(cpu_id : Int32) -> Bool {
  if cpu_id < 0 {
    return false
  }
  ffi_pin_current(cpu_id, 0) != 0
}

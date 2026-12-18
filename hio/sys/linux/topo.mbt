///|
/// Linux monotonic and wall-clock time source backed by `clock_gettime`.
pub struct LinuxClock {
  priv _unused : Int32
}

///|
pub fn LinuxClock::new() -> LinuxClock {
  { _unused: 0, }
}

///|
pub impl @trait.Clock for LinuxClock with fn mono_now_ns(_self) {
  @time.mono_ns()
}

///|
pub impl @trait.Clock for LinuxClock with fn wall_now_ms(_self) {
  @time.coarse_wall_ms()
}

///|
pub extend LinuxClock with @trait.Clock::{mono_now_ns, wall_now_ms}

///|
/// Linux hardware topology probed from `sched_getaffinity` and `/sys/devices/system/cpu`.
pub struct LinuxTopology {
  priv cpus : Array[@trait.CpuInfo]
}

///|
pub fn LinuxTopology::probe() -> LinuxTopology {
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
pub impl @trait.Topology for LinuxTopology with fn allowed_cpus(self) {
  self.cpus[:]
}

///|
pub impl @trait.Topology for LinuxTopology with fn pin_current(_self, cpu) {
  ffi_pin_current(cpu.id, cpu.numa.0) != 0
}

///|
pub impl @trait.Topology for LinuxTopology with fn pin_verify(_self, cpu_id) {
  ffi_pin_verify(cpu_id) != 0
}

///|
pub extend LinuxTopology with @trait.Topology::{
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

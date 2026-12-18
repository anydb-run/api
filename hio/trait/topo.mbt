///|
/// Logical CPU identifier reported by the OS.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct CoreId(Int32)

///|
/// NUMA node identifier reported by the OS.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct NumaId(Int32)

///|
/// Micro-architecture class of a physical core.
#derive(Eq, Hash, Debug)
pub(all) enum CoreKind {
  Perf
  Eff
}

///|
/// Logical CPU metadata within the machine topology.
#derive(Eq, Hash, Debug)
pub(all) struct CpuInfo {
  id : Int32
  kind : CoreKind
  numa : NumaId
  smt_group : Int32
}

///|
/// Worker CPU placement strategy.
#derive(Eq, Debug)
pub(all) enum Placement {
  PerfCoreFirst
  Auto
  PinList(Array[Int32])
}

///|
pub impl Default for Placement with fn default() -> Placement {
  PerfCoreFirst
}

///|
/// Hardware topology discovery and CPU pinning trait.
pub(open) trait Topology {
  fn allowed_cpus(Self) -> ArrayView[CpuInfo]
  fn select_cores(Self, Int32, Placement) -> Array[CpuInfo] = _
  fn pin_current(Self, CpuInfo) -> Bool
  fn pin_verify(Self, Int32) -> Bool
}

///|
fn pin_list_select(
  allowed : ArrayView[CpuInfo],
  ids : Array[Int32],
  cnt : Int32,
) -> Array[CpuInfo] {
  let out : Array[CpuInfo] = []
  for id in ids {
    if out.length() >= cnt {
      break
    }
    let mut dup = false
    for picked in out {
      if picked.id == id {
        dup = true
        break
      }
    }
    if dup {
      continue
    }
    for cpu in allowed {
      if cpu.id == id {
        out.push(cpu)
        break
      }
    }
  }
  out
}

///|
fn sorted_candidates(allowed : ArrayView[CpuInfo]) -> Array[CpuInfo] {
  let cands : Array[CpuInfo] = Array::from_iter(allowed.iter())
  cands.sort_by((a, b) => {
    let numa_cmp = a.numa.0.compare(b.numa.0)
    if numa_cmp != 0 {
      return numa_cmp
    }
    let smt_cmp = a.smt_group.compare(b.smt_group)
    if smt_cmp != 0 {
      return smt_cmp
    }
    a.id.compare(b.id)
  })
  cands
}

///|
fn push_stage(
  cands : Array[CpuInfo],
  wanted_kind : CoreKind?,
  primary_only : Bool,
  cnt : Int32,
  out : Array[CpuInfo],
) -> Unit {
  let mut has_prev = false
  let mut prev_numa = NumaId(0)
  let mut prev_smt = 0
  for cpu in cands {
    if out.length() >= cnt {
      return
    }
    let is_primary = !has_prev ||
      prev_numa != cpu.numa ||
      prev_smt != cpu.smt_group
    has_prev = true
    prev_numa = cpu.numa
    prev_smt = cpu.smt_group
    let kind_ok = match wanted_kind {
      None => true
      Some(k) => cpu.kind == k
    }
    if is_primary == primary_only && kind_ok {
      out.push(cpu)
    }
  }
}

///|
impl Topology with fn select_cores(self : Self, cnt : Int32, place : Placement) -> Array[
  CpuInfo,
] {
  let allowed = self.allowed_cpus()
  if cnt <= 0 || allowed.is_empty() {
    return []
  }
  match place {
    PinList(ids) => pin_list_select(allowed, ids, cnt)
    PerfCoreFirst => {
      let cands = sorted_candidates(allowed)
      let out : Array[CpuInfo] = []
      push_stage(cands, Some(Perf), true, cnt, out)
      push_stage(cands, Some(Eff), true, cnt, out)
      push_stage(cands, Some(Perf), false, cnt, out)
      push_stage(cands, Some(Eff), false, cnt, out)
      out
    }
    Auto => {
      let cands = sorted_candidates(allowed)
      let out : Array[CpuInfo] = []
      push_stage(cands, None, true, cnt, out)
      push_stage(cands, None, false, cnt, out)
      out
    }
  }
}

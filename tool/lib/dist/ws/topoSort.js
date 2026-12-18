const topoSort = (pkg_li) => {
  const pkg_map = new Map(),
    adj_map = new Map(),
    indegree_map = new Map()

  for (const pkg of pkg_li) {
    pkg_map.set(pkg.name, pkg)
    adj_map.set(pkg.name, new Set())
    indegree_map.set(pkg.name, 0)
  }

  for (const pkg of pkg_li) {
    for (const { name: dep_name } of pkg.dep_li) {
      if (!pkg_map.has(dep_name) || dep_name === pkg.name) continue
      const rev_set = adj_map.get(dep_name)
      if (!rev_set.has(pkg.name)) {
        rev_set.add(pkg.name)
        indegree_map.set(pkg.name, indegree_map.get(pkg.name) + 1)
      }
    }
  }

  const ready_li = [...indegree_map.entries()]
      .filter(([, deg]) => deg === 0)
      .map(([name]) => name)
      .sort(),
    order_li = []

  while (ready_li.length > 0) {
    const cur_name = ready_li.shift()
    order_li.push(pkg_map.get(cur_name))
    for (const dependent of adj_map.get(cur_name)) {
      const next_deg = indegree_map.get(dependent) - 1
      indegree_map.set(dependent, next_deg)
      if (next_deg === 0) {
        ready_li.push(dependent)
        ready_li.sort()
      }
    }
  }

  if (order_li.length !== pkg_li.length) {
    const visited = new Set(),
      stack_li = [],
      stack_set = new Set(),
      cycleFind = (name) => {
        if (stack_set.has(name)) {
          return stack_li
            .slice(stack_li.indexOf(name))
            .concat(name)
            .join(' -> ')
        }
        if (visited.has(name)) return null
        visited.add(name)
        stack_set.add(name)
        stack_li.push(name)
        for (const { name: dep_name } of pkg_map.get(name)?.dep_li ?? []) {
          if (pkg_map.has(dep_name)) {
            const cyc = cycleFind(dep_name)
            if (cyc) return cyc
          }
        }
        stack_li.pop()
        stack_set.delete(name)
        return null
      }

    for (const pkg of pkg_li) {
      if (indegree_map.get(pkg.name) > 0) {
        const cyc = cycleFind(pkg.name)
        if (cyc) return [[], cyc]
      }
    }
    return [[], '(unknown cycle)']
  }

  return [order_li, null]
}

export default topoSort

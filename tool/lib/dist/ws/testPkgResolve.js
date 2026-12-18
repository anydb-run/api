const testPkgResolve = (plan_li, to_publish_li) => {
  const plan_map = new Map(plan_li.map((pkg) => [pkg.name, pkg])),
    test_set = new Set(to_publish_li.map((pkg) => pkg.name)),
    queue_li = [...test_set]

  while (queue_li.length > 0) {
    for (const { name: dep_name } of plan_map.get(queue_li.shift())?.dep_li ??
      []) {
      if (!plan_map.has(dep_name) || test_set.has(dep_name)) continue
      test_set.add(dep_name)
      queue_li.push(dep_name)
    }
  }

  for (const pkg of plan_li) {
    if (pkg.dep_li.some(({ name }) => test_set.has(name))) {
      test_set.add(pkg.name)
    }
  }

  return plan_li.filter((pkg) => test_set.has(pkg.name))
}

export default testPkgResolve

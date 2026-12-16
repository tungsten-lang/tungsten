# Learn a small integer inequality from an ordered ternary decision
# diagram of forbidden mode choices. The proposal is subsequently checked
# by the ordinary budget implication in project_verify.w.
#
# For each terminal find the highest scoring path (negate costs for
# minimum). At a skipped level every mode is available. Subtract the
# unrestricted maximum at each level so skipped levels cost zero.
-> wassat_project_extreme(nodes, order, count, root, weights, signs, score, edge, chosen) (i64[] i32[] i64 i64 i64[] i64 i64[] i8[] i64[]) i64
  score[0] = signs == 1 ? 0 : -1000000000
  score[1] = signs == 1 ? -1000000000 : 0
  total = 0 ## i64
  i = 0 ## i64
  while i < chosen.size
    best = 0 ## i64
    k = 1 ## i64
    while k < 3
      best = k if signs * weights[3*i+k] > signs * weights[3*i+best]
      k += 1
    chosen[i] = best
    total += signs * weights[3*i+best]
    i += 1
  while count > 0
    count -= 1
    v = order[count] ## i64
    i = nodes[4*v]
    best = -2000000000 ## i64
    k = 0 ## i64
    while k < 3
      cand = signs * weights[3*i+k] + score[nodes[4*v+1+k]] ## i64
      if cand > best
        edge[v] = k
        best = cand
      k += 1
    score[v] = best - signs * weights[3*i+chosen[i]]
  v = root ## i64
  while v >= 2
    chosen[nodes[4*v]] = edge[v]
    v = nodes[4*v+1+edge[v]]
  signs * (total + score[root])

# Perceptron separation. If the most expensive allowed vector costs as
# much as the cheapest forbidden one, move the two vectors apart. A miss,
# timeout or non-threshold function gives no bound.
-> wassat_project_budget_fit(nodes, root, jobs, work, axis) (i64[] i64 i64[] i64[] i64) bool
  return false if root < 2
  n = work[0] ## i64
  used = work[19] ## i64
  edge = i8[used]
  order = i32[used]
  score = i64[used]
  weights = i64[3*n]
  good = i64[n]; bad = i64[n]
  edge[root] = 1
  count = 0 ## i64
  v = root ## i64
  while v >= 2
    if edge[v] != 0
      order[count] = v
      count += 1
      k = 1 ## i64
      while k <= 3
        edge[nodes[4*v+k]] = 1
        k += 1
    v -= 1
  step = 0 ## i64
  while step < 4096
    return false if clock_ms() >= work[10]
    hi = wassat_project_extreme(nodes, order, count, root, weights, 1, score, edge, good) ## i64
    lo = wassat_project_extreme(nodes, order, count, root, weights, -1, score, edge, bad) ## i64
    if hi < lo
      # Exactly one mode is chosen per job, so its minimum can be
      # subtracted from all three charges and from the capacity.
      i = 0 ## i64
      while i < n
        low = weights[3*i] ## i64
        low = weights[3*i+1] if weights[3*i+1] < low
        low = weights[3*i+2] if weights[3*i+2] < low
        hi -= low
        k = 0 ## i64
        while k < 3
          value = weights[3*i+k] - low ## i64
          return false if value > 1024
          jobs[24*i+12+axis+5*k] = value
          k += 1
        i += 1
      return false if hi < 0 || hi > 1024
      work[4+axis] = hi
      return true
    i = 0 ## i64
    while i < n
      weights[3*i+good[i]] -= 1
      weights[3*i+bad[i]] += 1
      i += 1
    step += 1
  false

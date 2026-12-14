# Cube and conquer for dense exclusions with a much smaller family of
# positive rows. Propagate the input units, probe both polarities in the
# residual CNF, then use short positive clauses to cover the search space.
# A case is a conjunction of chosen literals (a cube). Cases can overlap.
# Only the fast portfolio can use a refutation by cases.
use resolution_cover
use solver
use preprocess

# Compact a CNF under entailed units. Map only surviving variables and
# keep the inverse operation for extending a model back to the input.
-> wassat_row_copy(lits, offs, lens, nc, values, index, data, pos, width, deadline) (i64[] i64[] i64[] i64 i8[] i64[] i64[] i64[] i64[] i64) i64
  size = 0
  m = 0
  c = 0
  while c < nc
    return 0 if (c & 8191) == 0 && clock_ms() >= deadline
    p = offs[c]
    return 0 if lens[c] < 1 || p < 0 || p > lits.size - lens[c]
    end_at = p + lens[c]
    begin_at = size
    sat = false
    while p < end_at
      l = lits[p]
      v = l > 0 ? l : -l
      if values[v] == 0
        return 0 if size >= data.size - 1
        data[size] = l
        size += 1
      elsif (values[v] > 0) == (l > 0)
        sat = true
        break
      p += 1
    if sat
      size = begin_at
    else
      return 0 if begin_at == size || m >= width.size - 1
      pos[m] = begin_at
      width[m] = size - begin_at
      m += 1
      while begin_at < size
        l = data[begin_at]
        index[l > 0 ? l : -l] = 1
        begin_at += 1
    c += 1
  pos[m] = size
  m

# Negative binary exclusions subsume many larger negative clauses.
-> wassat_row_subsume(data, pos, width, m, stride, pairs) (i64[] i64[] i64[] i64 i64 i8[]) i64
  c = 0
  while c < m
    p = pos[c]
    if width[c] == 2 && data[p] < 0 && data[p+1] < 0
      a = -data[p]
      b = -data[p+1]
      pairs[a * stride + b] = 1
      pairs[b * stride + a] = 1
    c += 1
  used = 0
  kept = 0
  c = 0
  while c < m
    start = pos[c]
    n = width[c]
    skip = false
    if n > 2 && n <= 16
      j = start
      while j < start+n && !skip
        if data[j] < 0
          k = start
          while k < j
            if data[k] < 0 && pairs[-data[j] * stride - data[k]] == 1
              skip = true
              break
            k += 1
        j += 1
    if !skip
      pos[kept] = used
      width[kept] = n
      kept += 1
      j = 0
      while j < n
        data[used] = data[start+j]
        used += 1
        j += 1
    c += 1
  pos[kept] = used
  kept

-> wassat_row_reduce(f, values, deadline)
  index = i64[values.size]
  data = i64[f["flat_nlits"].min(2000000) + 1]
  pos = i64[f["flat_ncl"].min(400000) + 1]
  width = i64[pos.size]
  m = wassat_row_copy(f["flat_lits"], f["flat_offs"], f["flat_lens"], f["flat_ncl"], values, index, data, pos, width, deadline)
  return nil if m == 0
  nv = 0
  v = 1
  while v < values.size
    if index[v] != 0
      nv += 1
      index[v] = nv
    v += 1
  return nil if nv == 0 || nv > 4096
  p = 0
  while p < pos[m]
    l = data[p]
    data[p] = l > 0 ? index[l] : -index[-l]
    p += 1
  m = wassat_row_subsume(data, pos, width, m, nv+1, i8[(nv+1)*(nv+1)])
  { "nvars": nv, "flat_lits": data, "flat_offs": pos, "flat_lens": width,
    "flat_ncl": m, "flat_nlits": pos[m], "clauses": [], "boxed": false,
    "row_index": index, "row_values": values }

-> wassat_row_kernel(formula, deadline)
  n = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if n < 1 || n > 100000 || nc < 1 || nc > 4000000 || formula["flat_lits_bits"] == 32
  return nil if formula["flat_lens"].size < nc || formula["flat_offs"].size < nc
  root = i8[n+1]
  work = i64[20]
  status = wassat_cover_propagate(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], nc,
    root, 64, i32[nc], work, i64[2], deadline)
  return nil if status != 0 || work[8] != 0
  reduced = wassat_row_reduce(formula, root, deadline)
  return nil if reduced == nil || clock_ms() >= deadline
  nv = reduced["nvars"]
  solver = Wassat.from_flat(nv, wassat_raw_artifact(reduced, nv), 0)
  solver.disable_substitution
  solver.prepare_inprocessing
  values = i8[nv+1]
  last = 0
  round = 0
  while round < 8
    return nil if clock_ms() >= deadline
    solver.probe_round(2000000)
    return nil if solver.propagation_snapshot([], values, i64[4]) != 1
    fixed = 0
    v = 1
    while v <= nv
      fixed += 1 if values[v] != 0
      v += 1
    break if fixed == last
    last = fixed
    round += 1
  small = wassat_row_reduce(reduced, values, deadline)
  return nil if small == nil || clock_ms() >= deadline
  small["parent"] = { "nvars": nv, "row_index": reduced["row_index"], "row_values": root }
  small

-> wassat_row_extend(f, model)
  values = f["row_values"] ## i8[]
  index = f["row_index"] ## i64[]
  sign = i8[f["nvars"]+1]
  model.each -> (x)
    sign[x.abs] = x > 0 ? 1 : -1
  out = i64[values.size-1]
  v = 1
  while v < values.size
    a = index[v] == 0 ? values[v] : sign[index[v]]
    out[v-1] = a > 0 ? v : -v
    v += 1
  out

# Gather the short positive clauses in one compact array.
-> wassat_row_domains(lits, offs, lens, nc, rows) (i64[] i64[] i64[] i64 i64[]) i64
  c = 0
  used = 0
  while c < nc
    n = lens[c]
    if n >= 2 && n <= 12 && lits[offs[c]] > 0
      return 0 if used + n + 1 > rows.size
      j = 0
      while j < n
        v = lits[offs[c]+j]
        break if v <= 0
        rows[used+j+1] = v
        j += 1
      if j == n
        rows[used] = n
        used += n + 1
    c += 1
  used

# Score an open row by the cost of its children. A trial literal that
# propagates many other assignments tends to leave a smaller subproblem.
-> wassat_row_pick(shell, rows, end_at, path, values, weights, deadline)
  q = i64[4]
  status = shell.propagation_snapshot(path, values, q)
  return -1 if status == -1
  return 0 if status != 1
  base = q[1]
  i = 0
  while i < weights.size
    weights[i] = 0
    i += 1
  best = 0
  score = 0
  p = 0
  while p < end_at
    return 0 if clock_ms() >= deadline
    n = rows[p]
    p += 1
    j = 0
    while j < n && values[rows[p+j]] <= 0
      j += 1
    if j == n
      cost = 0
      j = 0
      while j < n
        v = rows[p+j]
        if values[v] == 0
          # Propagation counts guide the split only. Even a failed trial
          # gets its own child, checked again under the complete prefix.
          if weights[v] == 0
            before = q[1]
            path.push(v)
            status = shell.propagation_snapshot(path, nil, q)
            path.pop
            return 0 if status == 0
            gain = (q[1] - before - base).max(0) + 25
            weights[v] = status == -1 ? 1 : 1 + 100000000 / (gain * gain)
          cost += weights[v]
          break if best > 0 && cost >= score
        j += 1
      if cost > 0 && (best == 0 || cost < score)
        best = p
        score = cost
    p += n
  best

# A positive clause must be hit. Every model extending the current path
# therefore occurs under at least one unfixed literal of the chosen row.
# Already true rows cannot split it. A propagation conflict closes a node.
-> wassat_row_divide(shell, rows, end_at, path, values, weights, cubes, depth, work, deadline)
  return false if clock_ms() >= deadline
  work[1] += 1
  return false if work[1] > 4096
  if path.size == depth
    return false if (work[0]+1)*depth > cubes.size
    i = 0
    while i < depth
      cubes[work[0]*depth+i] = path[i]
      i += 1
    work[0] += 1
    return true
  pick = wassat_row_pick(shell, rows, end_at, path, values, weights, deadline)
  return true if pick < 0
  return false if pick == 0
  children = []
  j = 0
  while j < rows[pick-1]
    v = rows[pick+j]
    children.push(v) if values[v] == 0
    j += 1
  return false if children.size == 0
  i = 0
  while i < children.size
    path.push(children[i])
    return false unless wassat_row_divide(shell, rows, end_at, path, values, weights, cubes, depth, work, deadline)
    path.pop
    i += 1
  true

# Each worker retains learned clauses across queries. Only a completed
# UNSAT result counts towards covering the list. A timeout, a stopped
# worker or a missing result cannot establish a refutation.
-> wassat_row_worker(solver, cubes, depth, count, tickets, out, base, deadline)
  while clock_ms() < deadline && ccall("__w_arr_load_acq", tickets, 1) == 0
    i = ccall("__w_arr_fetch_add", tickets, 0, 1)
    break if i >= count
    path = []
    j = 0
    while j < depth
      path.push(cubes[i*depth+j])
      j += 1
    loop
      before = out[base+2]
      result = solver.solve_assuming_budget(path, 8192)
      out[base+2] = result["conflicts"]
      out[base+3] = result["decisions"]
      out[base+4] = result["props"]
      if result["status"] == -1
        out[base+1] += 1
        break
      if result["status"] == 1
        result["model"].each -> (x)
          out[base+4+x.abs] = x
        out[base] = 1
        z = ccall("__w_arr_store_rel", tickets, 1, 1)
        return 0
      return 0 if out[base+2] == before || clock_ms() >= deadline || ccall("__w_arr_load_acq", tickets, 1) != 0
  0

# work: cubes, nodes, refuted cubes, conflicts, decisions, propagations,
# residual variables and clauses, workers and setup time.
-> wassat_row_split(formula, deadline, work, workers, depth = 6)
  miss = { "status": 0 }
  start = clock_ms()
  return miss if deadline <= start || workers < 1 || workers > 8 || depth < 1 || depth > 8
  return miss if work.size < 10
  i = 0
  while i < 10
    work[i] = 0
    i += 1
  small = wassat_row_kernel(formula, deadline)
  return miss if small == nil
  nv = small["nvars"]
  work[6] = nv
  work[7] = small["flat_ncl"]
  rows = i64[65536]
  n = wassat_row_domains(small["flat_lits"], small["flat_offs"], small["flat_lens"], small["flat_ncl"], rows)
  return miss if n == 0
  art = wassat_raw_artifact(small, nv)
  shell = Wassat.from_flat(nv, art, 0)
  cubes = i64[depth*4096]
  return miss unless wassat_row_divide(shell, rows, n, [], i8[nv+1], i64[nv+1], cubes, depth, work, deadline)
  return miss if clock_ms() >= deadline || work[0] == 0
  workers = 1 if wassat_sequential?
  workers = workers.min(work[0])
  work[8] = workers
  stride = nv + 5
  tickets = i64[2]
  out = i64[workers*stride]
  handles = []
  work[9] = clock_ms()-start
  w = 0
  while w < workers
    base = w * stride
    solver = Wassat.from_flat_kissat(nv, art)
    solver.disable_walk
    if workers == 1
      wassat_row_worker(solver, cubes, depth, work[0], tickets, out, base, deadline)
    else
      handles.push(Thread.new -> wassat_row_worker(solver, cubes, depth, work[0], tickets, out, base, deadline))
    w += 1
  handles.each -> (h)
    z = h.join
  w = 0
  winner = -1
  while w < workers
    base = w*stride
    work[2] += out[base+1]
    work[3] += out[base+2]
    work[4] += out[base+3]
    work[5] += out[base+4]
    winner = base if out[base] == 1
    w += 1
  if winner >= 0
    short = i64[nv]
    i = 0
    while i < nv
      short[i] = out[winner+5+i]
      i += 1
    lifted = wassat_row_extend(small, short)
    model = wassat_row_extend(small["parent"], lifted)
    return miss unless wassat_model_satisfies?(formula, model)
    return { "status": 1, "model": model }
  return { "status": -1 } if work[2] == work[0] && clock_ms() < deadline
  miss

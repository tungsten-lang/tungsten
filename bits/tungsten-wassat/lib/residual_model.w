# Extend a partial SAT proposal by propagating units, solving only the
# unresolved clauses with bounded CDCL and replaying the original CNF.
# A timeout or contradiction discards this proposal only.
use solver

-> wassat_residual_reduce(lits, offs, lens, short_lits, starts, nc, values, pending, deadline) (i64[] i64[] i64[] i32[] i32[] i64 i8[] i32[] i64) i64
  compact = starts.size > 0
  pass = 0 ## i64
  start = 0 ## i64
  count = nc ## i64
  while pass < 1024
    kept = 0 ## i64
    changed = false
    rev = (pass & 1) != 0 && pass > 0
    step = 0 ## i64
    while step < count
      return -1 if (step & 65535) == 0 && clock_ms() >= deadline
      at = rev ? (start + count - 1 - step) : (start + step) ## i64
      ci = pass == 0 ? at : pending[at] ## i64
      off = compact ? starts[ci] : offs[ci] ## i64
      last = compact ? starts[ci+1] : off+lens[ci] ## i64
      unit = 0 ## i64
      open_count = 0 ## i64
      while off < last
        lit = compact ? short_lits[off] : lits[off] ## i64
        value = lit < 0 ? -values[-lit] : values[lit] ## i64
        if value == 1
          open_count = -1
          break
        if value == 0
          unit = lit
          open_count += 1
        off += 1
      return -1 if open_count == 0
      if open_count == 1
        if unit > 0
          values[unit] = 1
        else
          values[-unit] = -1
        changed = true
      elsif open_count > 1
        if rev
          pending[start + count - 1 - kept] = ci
        else
          pending[kept] = ci
        kept += 1
      step += 1
    if rev
      start = start + count - kept
    else
      start = 0
    count = kept
    unless changed
      if start > 0
        i = 0 ## i64
        while i < count
          pending[i] = pending[start + i]
          i += 1
      return count
    pass += 1
  -1

-> wassat_residual_model(formula, values, deadline, max_clauses = 32768)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  pending = i32[nc]
  compact = formula["flat_lits_bits"] == 32
  if compact
    count = wassat_residual_reduce(i64[0],i64[0],i64[0],lits,offs,nc,values,pending,deadline)
  else
    count = wassat_residual_reduce(lits,offs,lens,i32[0],i32[0],nc,values,pending,deadline)
  return nil if count < 0 || count > max_clauses
  if count > 0
    names = i32[nv+1]
    ids = [0]
    clauses = []
    i = 0
    while i < count
      ci = pending[i]
      j = offs[ci]
      last = compact ? offs[ci+1] : j+lens[ci]
      row = []
      while j < last
        x = lits[j]
        v = x < 0 ? -x : x
        if values[v] == 0
          if names[v] == 0
            names[v] = ids.size
            ids.push(v)
          row.push(x < 0 ? -names[v] : names[v])
        j += 1
      clauses.push(row)
      i += 1
    solver = Wassat.new(ids.size-1,clauses,0,0)
    solver.disable_walk
    result = solver.solve_assuming_budget([],1000)
    return nil unless result["status"] == 1
    residual = result["model"]
    i = 0
    while i < residual.size
      x = residual[i]
      values[ids[x < 0 ? -x : x]] = x > 0 ? 1 : -1
      i += 1
  model = i64[nv]
  i = 1
  while i <= nv
    model[i-1] = values[i] == 1 ? i : -i
    i += 1
  return nil unless wassat_model_satisfies?(formula,model)
  model

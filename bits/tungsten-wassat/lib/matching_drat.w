# Resolve the forced literals in order. Under these RUP units, the
# original clauses propagate the residual rows and all pairwise
# exclusions, including those reached through auxiliary variables.
# Summing the exact-one rows modulo two then cancels every edge.
use matching_parity
use residue_drat
use matching_balance
use hall_drat

# An imbalanced bipartite component need not have odd size. Each
# edge belongs to one vertex on each side. Padding missing edges
# with the false literal gives an ordinary rectangular Hall proof.
-> wassat_balance_drat(formula, writer, deadline)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if nv > 4096 || nc > 50000
  lits = formula["flat_lits"]; offs = formula["flat_offs"]; lens = formula["flat_lens"]
  m = i64[9]; trace = i32[2*nv]
  return false unless wassat_matching_balance_trace(lits,offs,lens,nv,nc,m,i64[1],deadline,trace) == -1
  n = m[4].min(m[5])
  return false if n < 1 || n > 256
  column = i32[nv+1]; rows = []; i = 0; count = 0
  while i < m[4]+m[5]
    ci = trace[i].abs-1
    if trace[i] < 0
      j = 0; count += 1
      while j < lens[ci]
        column[lits[offs[ci]+j]] = count
        j += 1
    elsif rows.size <= n
      rows.push(ci)
    i += 1
  one = nv+1; matrix = []
  rows.each -> (ci)
    row = []; j = 0
    while j < n
      row.push(0-one); j += 1
    j = 0
    while j < lens[ci]
      x = lits[offs[ci]+j]; k = column[x]-1
      return false if k < 0 || row[k] != -one
      row[k] = x; j += 1
    matrix.push(row)
  writer.clause(one)
  WassatHallDRAT.new(writer,one,one,deadline).prove(matrix)

-> wassat_matching_drat(formula, writer, deadline, min_width = 5)
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  return false if nv < 1 || nv > 200000 || nc < 1 || nc > 1000000 || min_width < 2
  lits = formula["flat_lits"]; offs = formula["flat_offs"]; lens = formula["flat_lens"]
  values = i8[nv+1]; trace = i32[nv+nc]; m = i64[17]
  result = wassat_matching_parity_trace(lits, offs, lens, nv, nc, min_width, m, i64[4], deadline, values, trace)
  return wassat_balance_drat(formula,writer,deadline) if result != -1 || m[7] < 3
  i = 0
  while i < m[2]
    writer.clause(trace[i])
    i += 1
  equations = []; i = 0
  while i < m[7]
    return false if clock_ms() >= deadline
    ci = trace[nv+i]; j = 0; xs = []
    while j < lens[ci]
      lit = lits[offs[ci]+j]
      xs.push(lit) if values[lit.abs] == 0
      j += 1
    equations.push([xs,1])
    i += 1
  WassatResidueDRAT.new(formula,writer,deadline).sum(equations,2,true)

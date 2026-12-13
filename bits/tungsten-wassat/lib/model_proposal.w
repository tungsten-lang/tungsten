# Component discovery and checked completion for SAT-only proposals.
use resolution_cover

-> wassat_proposal_root(parent, x) (i64[] i64) i64
  while parent[x] != x
    parent[x] = parent[parent[x]]
    x = parent[x]
  x

# Extend a SAT proposal on the 64-bit clause layout. The binary solver
# checks every clause after assigning residual and unused variables.
# An inconsistent proposal says nothing about the original formula.
-> wassat_proposal_complete(formula, values, deadline, passes = 64)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  m = i64[20]
  stop = i64[2]
  size = 2*nv+2
  index = i32[nc > size ? nc : size]
  return nil if wassat_cover_propagate(lits,offs,lens,nc,values,passes,index,m,stop,deadline) != 0
  return nil if wassat_cover_binary_model(lits,offs,lens,nv,nc,values,index,m,stop,deadline) != 1
  model = i64[nv]
  v = 1
  while v <= nv
    model[v-1] = values[v] == 1 ? v : -v
    v += 1
  model

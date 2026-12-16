# Verify incidence counters for a regular graph and map the recovered
# edge variables to the order used by the complete-clique checker.
use ramsey_lex

-> wassat_regular_binary(lits,offs,lens,ci,a,b) (i64[] i64[] i64[] i64 i64 i64) bool
  return false if lens[ci] != 2
  x = lits[offs[ci]] ## i64
  y = lits[offs[ci]+1] ## i64
  (x == a && y == b) || (x == b && y == a)

-> wassat_regular_triple(lits,offs,lens,ci,a,b,c) (i64[] i64[] i64[] i64 i64 i64 i64) bool
  return false if lens[ci] != 3 || a == b || b == c || a == c
  mask = 0 ## i64
  j = offs[ci] ## i64
  while j < offs[ci]+3
    x = lits[j] ## i64
    mask |= 1 if x == a
    mask |= 2 if x == b
    mask |= 4 if x == c
    j += 1
  mask == 7

# Extract the input or output of a binary implication.
-> wassat_regular_wire(lits,offs,lens,ci,input) (i64[] i64[] i64[] i64 bool) i64
  return 0 if lens[ci] != 2
  x = lits[offs[ci]] ## i64
  y = lits[offs[ci]+1] ## i64
  return 0 if (x < 0) == (y < 0)
  return x < 0 ? -x : -y if input
  x > 0 ? x : y

# The first prefix is one Boolean and d false thresholds. For each
# further input x, threshold j becomes prev[j] OR (x AND prev[j-1]).
# The last input must be the opposite of the prefix's d-th threshold,
# with thresholds d-1 and d+1 forced true and false respectively.
-> wassat_regular_degree(lits,offs,lens,ci,d,u,edge) (i64[] i64[] i64[] i64 i64 i64 i32[]) bool
  width = d+1 ## i64
  prev = i64[width]; cur = i64[width]
  t = 0 ## i64
  while t < 2*d
    input = ci+(t == 0 ? 0 : 1) ## i64
    x = wassat_regular_wire(lits,offs,lens,input,true) ## i64
    return false if x == 0
    v = t < u ? t : t+1 ## i64
    # Reverse both vertex indices to convert column order to row order.
    a = v < u ? v : u ## i64
    b = v < u ? u : v ## i64
    number = d*(2*d+1)-b*(b-1)/2-a ## i64
    return false if edge[x] != 0 && edge[x] != number
    edge[x] = number
    if t == 0
      prev[0] = wassat_regular_wire(lits,offs,lens,ci,false)
      return false unless wassat_regular_binary(lits,offs,lens,ci+1,-prev[0],x)
      j = 1 ## i64
      while j < width
        unit = ci+2*j+1 ## i64
        return false if lens[unit] != 1 || lits[offs[unit]] >= 0
        prev[j] = -lits[offs[unit]]
        j += 1
      ci += 2*width
    elsif t == 2*d-1
      # The extra partial counter outputs at the end are unnecessary.
      ci += 3+4*(d-2)
      return false unless wassat_regular_binary(lits,offs,lens,ci,x,prev[d-1])
      return false unless lens[ci+1] == 1 && lits[offs[ci+1]] == prev[d-2]
      return false unless lens[ci+2] == 1 && lits[offs[ci+2]] == -prev[d]
      return wassat_regular_binary(lits,offs,lens,ci+3,-x,-prev[d-1])
    else
      cur[0] = wassat_regular_wire(lits,offs,lens,ci,false)
      return false if cur[0] == 0
      return false unless wassat_regular_binary(lits,offs,lens,ci,-prev[0],cur[0])
      return false unless wassat_regular_binary(lits,offs,lens,ci+1,-x,cur[0])
      return false unless wassat_regular_triple(lits,offs,lens,ci+2,-cur[0],x,prev[0])
      ci += 3
      j = 1
      while j < width
        y = wassat_regular_wire(lits,offs,lens,ci,false) ## i64
        return false if y == 0
        return false unless wassat_regular_binary(lits,offs,lens,ci,-prev[j],y)
        return false unless wassat_regular_triple(lits,offs,lens,ci+1,-x,-prev[j-1],y)
        return false unless wassat_regular_triple(lits,offs,lens,ci+2,-y,x,prev[j])
        return false unless wassat_regular_binary(lits,offs,lens,ci+3,-y,prev[j-1])
        cur[j] = y
        j += 1
        ci += 4
      j = 0
      while j < width
        prev[j] = cur[j]
        j += 1
    t += 1
  false

-> wassat_regular_decode(lits,offs,lens,nv,nc,d,work) (i64[] i64[] i64[] i64 i64 i64 i64[]) bool
  wassat_regular_decode_edges(lits,offs,lens,nv,nc,d,work,i64[0])

-> wassat_regular_decode_edges(lits,offs,lens,nv,nc,d,work,inverse) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[]) bool
  return false if d < 2 || d > 15 || nv > 100000 || nc > 400000
  n = 2*d+1 ## i64
  stride = 2*(d+1)+(2*d-2)*(3+4*d)+3+4*(d-2)+4 ## i64
  prefix = nc-n*stride ## i64
  if prefix < 2 || (lens[0] != 6 && lens[0] != 10) || lens[nc-1] != 2
    return false
  edge = i32[nv+1]
  i = 0 ## i64
  while i < n
    return false unless wassat_regular_degree(lits,offs,lens,prefix+i*stride,d,i,edge)
    work[5] += 1
    i += 1
  # A physical input cannot name two edges. Conversely each edge must
  # have one wire shared by its endpoints.
  seen = i8[n*d+1]
  i = 1
  while i <= nv
    if edge[i] != 0
      return false if seen[edge[i]] != 0
      seen[edge[i]] = 1
      inverse[n*d+1-edge[i]] = i if inverse.size > n*d
    i += 1
  # The clique clauses precede optional symmetry predicates. Only
  # discard the latter after checking complete coverage of both signs.
  ci = 0 ## i64
  while ci < prefix && (lens[ci] == 6 || lens[ci] == 10)
    ci += 1
  return false if ci == 0
  flat = i64[10*ci]; starts = i64[ci]
  i = 0
  while i < ci
    starts[i] = 10*i
    j = 0 ## i64
    while j < lens[i]
      lit = lits[offs[i]+j] ## i64
      id = edge[lit.abs] ## i64
      return false if id == 0 || ((lit < 0) != (lens[i] == 6))
      flat[10*i+j] = lit < 0 ? -id : id
      j += 1
    i += 1
  check = i64[16]
  wassat_ramsey_lex_check(flat,starts,lens,n*d,ci,n,check,work[0]) == 1 && check[5] == 2

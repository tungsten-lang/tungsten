# Split a circuit assertion into a cover of smaller satisfiability
# queries. Every case must be refuted. A cutoff, an unrecognized gate
# or a satisfiable relaxation always sends the input back to CDCL.
use ordered_gates
use bounded_query
use projection

# Collect leaves of a conjunction. A negative edge ends the descent.
# Expanding a shared graph as a tree is deliberately bounded.
-> wassat_case_leaves(root, gate, stack, leaves) (i64 i32[] i32[] i32[]) i64
  stack[0] = root
  live = 1 ## i64
  size = 0 ## i64
  while live > 0
    live -= 1
    x = stack[live] ## i64
    if x > 0 && gate[3*x] != 0 && gate[3*x+2] == 0
      return -1 if live+2 > stack.size
      stack[live] = gate[3*x]
      stack[live+1] = gate[3*x+1]
      live += 2
    else
      return -1 if size >= leaves.size
      leaves[size] = x
      size += 1
  size

# If b must hold, each negative leaf -w of b requires at least one
# false factor in w. Prefer the widest such disjunction that fits.
-> wassat_case_split(b, gate, cases) (i64 i32[] i32[]) i64
  stack = i32[4096]
  leaves = i32[4096]
  trial = i32[cases.size]
  n = wassat_case_leaves(b,gate,stack,leaves) ## i64
  best = 0 ## i64
  i = 0 ## i64
  while i < n
    t = leaves[i] ## i64
    i += 1
    next if t >= 0
    k = wassat_case_leaves(-t,gate,stack,trial) ## i64
    next if k <= best
    best = k
    j = 0 ## i64
    while j < k
      cases[j] = -trial[j]
      j += 1
  best

# Signed representatives decrease in absolute value. The literal 1
# represents truth, so identifying two opposite edges proves a conflict.
-> wassat_case_find(parent, x) (i32[] i64) i64
  v = x < 0 ? -x : x ## i64
  root = parent[v] ## i64
  return x if root == v
  while parent[root.abs] != root.abs
    root = root > 0 ? parent[root] : -parent[-root]
  parent[v] = root
  x > 0 ? root : -root

# state[0..1] count joins and flag a conflict. The optional trace
# stores the selector, next record offset and current gate in 2..4,
# then four words per join (left, right, selector, gate). A parallel
# parent array starts at 5*parent.size, beyond the last record.
-> wassat_case_join(parent, x, y, state) (i32[] i64 i64 i64[]) i64
  a = wassat_case_find(parent,x) ## i64
  b = wassat_case_find(parent,y) ## i64
  return 0 if a == b || state[1] != 0
  # In proof mode retain the uncompressed forest after the trace.
  # A gate can depend on any earlier substitution of its four wires.
  if state.size > 2 && state[4] != 0
    p = state[3] ## i64
    state[p] = a; state[p+1] = b; state[p+2] = state[2]; state[p+3] = state[4]
    state[3] = p+4
    if a != -b
      if a.abs > b.abs
        state[5*parent.size+a.abs] = b.abs
      else
        state[5*parent.size+b.abs] = a.abs
  if a == -b
    state[1] = 1
  else
    if a.abs > b.abs
      parent[a.abs] = a > 0 ? b : -b
    else
      parent[b.abs] = b > 0 ? a : -a
    state[0] += 1
  0

# Propagate through v = a & b in both directions. Arguments have
# already been reduced to representatives by the caller.
-> wassat_case_and(parent, v, a, b, state) (i32[] i64 i64 i64 i64[]) i64
  if a == -1 || b == -1 || a == -b
    return wassat_case_join(parent,v,-1,state)
  if a == b || b == 1
    return wassat_case_join(parent,v,a,state)
  if a == 1
    return wassat_case_join(parent,v,b,state)
  if v == 1
    wassat_case_join(parent,a,1,state)
    wassat_case_join(parent,b,1,state)
  0

-> wassat_case_step(gate, parent, i, state) (i32[] i32[] i64 i64[]) i64
  p = 3*i ## i64
  return 0 if gate[p] == 0
  v = wassat_case_find(parent,i) ## i64
  a = wassat_case_find(parent,gate[p]) ## i64
  b = wassat_case_find(parent,gate[p+1]) ## i64
  if state.size > 2
    # A MUX with equal data edges, or an AND with complementary
    # inputs, can force a value without setting its selector.
    state[4] = i
    state[2] = a.abs > 1 && (gate[p+2] != 0 || a.abs == b.abs) ? a.abs : 0
  return wassat_case_and(parent,v,a,b,state) if gate[p+2] == 0
  c = wassat_case_find(parent,gate[p+2]) ## i64
  return wassat_case_join(parent,v,b,state) if a == 1 || b == c
  return wassat_case_join(parent,v,c,state) if a == -1
  if b == -c
    # v = (a == b) for this complementary pair of data inputs.
    return wassat_case_join(parent,v,a*b,state) if b.abs == 1
    return wassat_case_join(parent,v,a == b ? 1 : -1,state) if a.abs == b.abs
    return wassat_case_join(parent,a,v*b,state) if v.abs == 1
  elsif b == 1 || b == a
    return wassat_case_and(parent,-v,-a,-c,state)
  elsif c == 1 || c == -a
    return wassat_case_and(parent,-v,a,-b,state)
  elsif c == -1 || c == a
    return wassat_case_and(parent,v,a,b,state)
  elsif b == -1 || b == -a
    return wassat_case_and(parent,v,-a,c,state)
  0

# Store a simplified clause as three signed literals with zero padding.
# -1 means a contradiction. A different negative result means overflow.
-> wassat_case_emit(rows, p, a, b, c) (i32[] i64 i64 i64 i64) i64
  return p if p < 0 || a == 1 || b == 1 || c == 1 || a == -b || a == -c || b == -c
  if a == -1 || a == b || a == c
    a = b
    b = c
    c = 0
  if a == -1 || a == b
    a = b
    b = 0
  return -1 if a == 0 || a == -1
  if b == -1 || b == c
    b = c
    c = 0
  b = 0 if b == -1
  c = 0 if c == -1
  return -2 if p+3 > rows.size
  rows[p] = a; rows[p+1] = b; rows[p+2] = c
  p+3

# The suffix of the trace holds the uncompressed parent of each
# substituted wire. Negating a link marks it and all its ancestors.
-> wassat_case_mark(state,base,x) (i64[] i64 i64) i64
  while state[base+x] > 0
    v = state[base+x] ## i64
    state[base+x] = -v
    x = v
  0

-> wassat_case_needed(gate,state,base,i) (i32[] i64[] i64 i64) i64
  wassat_case_mark(state,base,i)
  wassat_case_mark(state,base,gate[3*i].abs)
  wassat_case_mark(state,base,gate[3*i+1].abs)
  wassat_case_mark(state,base,gate[3*i+2].abs)
  0

# Re-encode each definition after the proven substitutions. Keeping all
# remaining gate clauses avoids assuming that the quotient is acyclic.
-> wassat_case_reduce(gate, parent, active, rows, n, state) (i32[] i32[] i8[] i32[] i64 i64[]) i64
  i = 2 ## i64
  p = 0 ## i64
  while i <= n
    v = parent[i] ## i64
    k = 3*i ## i64
    i += 1
    next if gate[k] == 0 || (active.size > 0 && active[i-1] == 0)
    x = gate[k] ## i64
    y = gate[k+1] ## i64
    z = gate[k+2] ## i64
    a = x > 0 ? parent[x] : -parent[-x] ## i64
    b = y > 0 ? parent[y] : -parent[-y] ## i64
    before = p
    if z == 0
      p = wassat_case_emit(rows,p,v,-a,-b)
      p = wassat_case_emit(rows,p,-v,a,0)
      p = wassat_case_emit(rows,p,-v,b,0)
    else
      c = z > 0 ? parent[z] : -parent[-z] ## i64
      p = wassat_case_emit(rows,p,-v,-a,b)
      p = wassat_case_emit(rows,p,-v,a,c)
      p = wassat_case_emit(rows,p,v,-a,-b)
      p = wassat_case_emit(rows,p,v,a,-c)
    if state.size > 2 && p != before
      wassat_case_needed(gate,state,5*(n+1),i-1)
    return p if p < 0
  p

-> wassat_case_query(rows, count, names, deadline, work)
  return true if count == -1
  return false if count <= 0 || clock_ms() >= deadline
  n = 0
  p = 0
  while p < count
    x = rows[p]
    if x != 0
      if names[x.abs] == 0
        n += 1
        names[x.abs] = n
      rows[p] = x < 0 ? -names[-x] : names[x]
    p += 1
  owner = wassat_query_storage()
  closed = false
  begin
    clauses = wassat_query_box(owner)
    p = 0
    while p < count
      a = rows[p]; b = rows[p+1]; c = rows[p+2]
      if c != 0
        wassat_cone_owned_clause(clauses,[a,b,c],owner)
      elsif b != 0
        wassat_cone_owned_clause(clauses,[a,b],owner)
      else
        wassat_cone_owned_clause(clauses,[a],owner)
      p += 3
    work[2] += 1
    closed = wassat_bounded_refutation(owner,n,clauses,deadline,3000000)
    wassat_prof_note("gate_cases query=[work[2]] vars=[n] closed=[closed]") if env("WASSAT_PROFILE") == "1"
  ensure
    z = wassat_query_destroy(owner)
  closed

# A guarded implication follows by RUP in each cofactor of the
# selector. One side and the resolvent suffice. Wire 1 is true.
-> wassat_case_implication(out, guard, a, b, split)
  return if a == 1 || b == 1
  if a == -1
    a = b
    b = 0
  b = 0 if b == -1
  a = 0 if a == -1
  if split != 0 && a.abs != split && b.abs != split
    out.clause(guard,split,a,b)
  out.clause(guard,a,b)

# Follow the marked links back to the gates that justified them.
# A contradictory join (x == y in absolute value) always matters.
-> wassat_case_prune(gate,state,base) (i32[] i64[] i64) i64
  p = state[3]-4 ## i64
  while p >= 5
    x = state[p].abs ## i64
    y = state[p+1].abs ## i64
    if x == y || state[base+(x > y ? x : y)] < 0
      wassat_case_needed(gate,state,base,state[p+3])
    else
      state[p+3] = 0
    p -= 4
  0

-> wassat_case_replay(out, guard, state)
  p = 5
  while p < state[3]
    a = state[p]; b = state[p+1]; split = state[p+2]
    # Ordinary propagation of constants needs no lemma.
    if state[p+3] != 0 && (split != 0 || (a.abs > 1 && b.abs > 1))
      wassat_case_implication(out,guard,-a,b,split)
      wassat_case_implication(out,guard,a,-b,split)
    p += 4

-> wassat_case_prove(out, guard, rows, count, n, deadline, work)
  return false if count <= 0 || clock_ms() >= deadline
  out.start_projection
  query = WassatProjection.new(out,n)
  p = 0
  while p < count
    a = rows[p]; b = rows[p+1]; c = rows[p+2]
    if c != 0
      query.add([a,b,c],guard)
    elsif b != 0
      query.add([a,b],guard)
    else
      query.add([a],guard)
    p += 3
  work[2] += 1
  query.solve(deadline,3000000,-guard)

# Start afresh for each cube. Reuse the representative buffer as the
# renaming table once all clauses have been mapped to representatives.
-> wassat_case_close(gate, parent, active, rows, assumptions, deadline, work, state, out)
  n = parent.size-1
  i = 1
  while i <= n
    parent[i] = i
    state[5*(n+1)+i] = 0 if out != nil
    i += 1
  state[0] = 0; state[1] = 0
  guard = -assumptions[assumptions.size-1]
  if out != nil
    state[2] = 0; state[3] = 5; state[4] = 0
  assumptions.each -> (x) wassat_case_join(parent,x,1,state)
  previous = -1
  pass = 0
  while state[0] != previous && pass < 12 && state[1] == 0
    return false if clock_ms() >= deadline
    previous = state[0]
    pass += 1
    i = n
    while i > 1
      wassat_case_step(gate,parent,i,state) if active.size == 0 || active[i] != 0
      i -= 1
    i = 2
    while i <= n && state[1] == 0
      wassat_case_step(gate,parent,i,state) if active.size == 0 || active[i] != 0
      i += 1
  count = -1
  if state[1] == 0
    i = 1
    while i <= n
      parent[i] = wassat_case_find(parent,i)
      i += 1
    count = wassat_case_reduce(gate,parent,active,rows,n,state)
  if out != nil
    wassat_case_prune(gate,state,5*(n+1))
    wassat_case_replay(out,guard,state)
    if count == -1
      out.clause(guard)
      return true
    return wassat_case_prove(out,guard,rows,count,n,deadline,work)
  return true if count == -1
  i = 1
  while i <= n
    parent[i] = 0
    i += 1
  wassat_case_query(rows,count,parent,deadline,work)

# With n = (!a & !b) and the unit !n, either a holds or !a and b
# hold. First try to exclude a using its own definitions alone. Then
# split b, retaining the additional unit assertion in every case.
-> wassat_gate_cases(f, deadline, work, out = nil)
  n = f["nvars"]; nc = f["flat_ncl"]
  return false if n < 4 || n > 16000000 || nc < 6 || nc > 4*n || work.size < 3 || clock_ms() >= deadline
  units = i32[3]
  gate = i32[3*(n+1)]
  return false unless wassat_ordered_gates(f,gate,units,deadline)
  a = -gate[3*n]; b = -gate[3*n+1]
  return false if units[2] != -n || a <= 1 || b <= 1 || gate[3*n+2] != 0
  cases = i32[128]
  total = wassat_case_split(b,gate,cases)
  return false if total < 2
  work[0] = total; work[1] = 0; work[2] = 0
  active = i8[n+1]
  active[a] = 1
  i = a
  while i > 1
    if active[i] != 0
      active[gate[3*i].abs] = 1
      active[gate[3*i+1].abs] = 1
      active[gate[3*i+2].abs] = 1
    i -= 1
  parent = i32[n+1]
  rows = i32[3*(4*n).min(1500000)]
  # At most n-1 unions and one conflict per cube.
  state = i64[out == nil ? 2 : 6*(n+1)]
  return false unless wassat_case_close(gate,parent,active,rows,[a],deadline,work,state,out)
  all_gates = i8[0]
  i = 0
  while i < total
    return false if clock_ms() >= deadline
    return false unless wassat_case_close(gate,parent,all_gates,rows,[-a,b,units[1],cases[i]],deadline,work,state,out)
    i += 1
    work[1] = i
  # With a excluded, b is forced. Falsifying every case propagates
  # through the conjunction to contradict one of b's negative leaves.
  out.clause() if out != nil
  clock_ms() < deadline

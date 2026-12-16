# Local equivalence checking on topologically numbered Tseitin gates.
# A node has a kind (1 AND, -1 OR, 2 XOR, 0 opaque), operand offset and
# width. Opaque nodes are free inputs even if other clauses define them.
# Simulation only nominates pairs. A merge needs a refutation of BOTH
# unequal assignments using a subset of the defining equations.
use xorshift

-> wassat_cs_abs(x) (i64) i64
  x < 0 ? 0 - x : x

# Read a complete AND/OR star or all four clauses of a binary XOR.
# Every clause ends in its output, with strictly earlier operands.
-> wassat_cs_gate(lits, offs, lens, first, last, v, mark, args) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[]) i64
  p = offs[last] ## i64
  if last - first == 3 && lens[first] == 3 && lens[last] == 3
    a = wassat_cs_abs(lits[p]) ## i64
    b = wassat_cs_abs(lits[p+1]) ## i64
    return 0 if a == b
    rows = 0
    i = first
    while i <= last
      return 0 unless lens[i] == 3
      q = offs[i] ## i64
      x = lits[q]; y = lits[q+1]
      return 0 unless wassat_cs_abs(x) == a && wassat_cs_abs(y) == b
      bits = (x < 0 ? 1 : 0) + (y < 0 ? 2 : 0) + (lits[q+2] < 0 ? 4 : 0)
      rows |= 1 << bits
      i += 1
    # The excluded rows with odd numbers of negations are 1, 2, 4, 7.
    return 0 unless rows == 150
    args[p] = a
    args[p+1] = b
    return 2

  n = last - first
  return 0 if n < 2 || lens[last] != n + 1
  y = lits[p+n] ## i64
  kind = y > 0 ? 1 : -1
  i = 0 ## i64
  while i < n
    return 0 unless lens[first+i] == 2
    q = offs[first+i] ## i64
    return 0 unless lits[q+1] == (0 - y)
    x = lits[q] ## i64
    mark[2*wassat_cs_abs(x) + (x < 0 ? 1 : 0)] = v
    i += 1
  i = 0 ## i64
  while i < n
    x = 0 - lits[p+i]
    k = 2*wassat_cs_abs(x) + (x < 0 ? 1 : 0)
    # A repeated operand needs just one matching implication. The
    # output number is a fresh stamp for each group.
    return 0 if mark[k] != v
    args[p+i] = kind * x
    i += 1
  kind

# Group by output, excluding the final assertion. Missing gates only
# weaken the local checks. Keep the original clauses for the CDCL queries.
-> wassat_cs_decode(lits, offs, lens, nc, nv, node, args, deadline) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64) bool
  mark = i64[2*nv+2]
  first = 0
  prev = 0
  while first < nc
    return false if clock_ms() >= deadline
    return false if lens[first] < 2
    v = wassat_cs_abs(lits[offs[first]+lens[first]-1])
    return false if v <= prev || v > nv
    last = first
    while last < nc && lens[last] >= 2 && wassat_cs_abs(lits[offs[last]+lens[last]-1]) == v
      p = offs[last] ## i64
      end_at = p + lens[last] - 1
      while p < end_at
        return false if lits[p] == 0 || wassat_cs_abs(lits[p]) >= v
        p += 1
      last += 1
    kind = wassat_cs_gate(lits, offs, lens, first, last-1, v, mark, args)
    if kind != 0
      node[3*v] = kind
      node[3*v+1] = offs[last-1]
      node[3*v+2] = lens[last-1] - 1
    prev = v
    first = last
  prev == nv

-> wassat_cs_lit(map, x) (i64[] i64) i64
  x < 0 ? 0 - map[0-x] : map[x]

# Local search scratch. trail[0] is its length. Each cone has a bounded
# list of equations and a reverse index from operands to those equations.
-> wassat_cs_assign(val, trail, x) (i64[] i64[] i64) bool
  v = wassat_cs_abs(x) ## i64
  if val[v] != 0
    return (val[v] > 0) == (x > 0)
  val[v] = x > 0 ? 1 : -1
  trail[0] += 1
  trail[trail[0]] = v
  true

-> wassat_cs_step(node, args, val, trail, v) (i64[] i64[] i64[] i64[] i64) bool
  kind = node[3*v] ## i64
  p = node[3*v+1] ## i64
  if kind == 2
    a = args[p] ## i64
    b = args[p+1] ## i64
    s = wassat_cs_lit(val, a) ## i64
    t = wassat_cs_lit(val, b) ## i64
    if s != 0 && t != 0
      return wassat_cs_assign(val, trail, 0 - s*t*v)
    if val[v] != 0
      return wassat_cs_assign(val, trail, 0 - s*val[v]*b) if s != 0
      return wassat_cs_assign(val, trail, 0 - t*val[v]*a) if t != 0
    return true

  # Use De Morgan to treat OR as an AND of complemented literals.
  end_at = p + node[3*v+2] ## i64
  out = kind * val[v] ## i64
  if out == 1
    while p < end_at
      return false unless wassat_cs_assign(val, trail, kind*args[p])
      p += 1
    return true
  unit = 0 ## i64
  while p < end_at
    x = kind*args[p] ## i64
    s = wassat_cs_lit(val, x) ## i64
    return wassat_cs_assign(val, trail, 0 - kind*v) if s < 0
    if s == 0
      unit = unit == 0 ? x : (val.size ## i64)
    p += 1
  return wassat_cs_assign(val, trail, kind*v) if unit == 0
  return wassat_cs_assign(val, trail, 0 - unit) if out < 0 && unit != (val.size ## i64)
  true

-> wassat_cs_undo(val, trail, saved) (i64[] i64[] i64) i64
  while trail[0] > saved
    val[trail[trail[0]]] = 0
    trail[0] -= 1
  0

# A true result means the partial assignment is inconsistent. On a
# cutoff or an unconstrained frontier we learn nothing.
-> wassat_cs_refute(node, args, live, head, edges, order, val, trail, state, q, depth) (i64[] i64[] i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64) bool
  while q < trail[0]
    q += 1
    x = trail[q] ## i64
    if live[x] != 0
      return true unless wassat_cs_step(node, args, val, trail, x)
    e = head[2*x] ## i64
    while e != 0
      return true unless wassat_cs_step(node, args, val, trail, edges[e])
      e = edges[e+1] ## i64
  state[2] -= 1
  return false if state[2] < 0 || depth >= 32

  # Branch near an assigned output, preferring shared operands.
  pick = 0 ## i64
  best = 0 ## i64
  i = 0 ## i64
  while i < state[0]
    v = order[i] ## i64
    i += 1
    next if val[v] == 0
    p = node[3*v+1] ## i64
    end_at = p + node[3*v+2] ## i64
    kind = node[3*v] ## i64
    cand = 0 ## i64
    score = 0 ## i64
    while p < end_at
      l = args[p]
      if kind != 2 && wassat_cs_lit(val, l) == (0 - kind)
        cand = 0 ## i64
        break
      a = wassat_cs_abs(l) ## i64
      if val[a] == 0 && head[2*a+1] > score
        cand = a
        score = head[2*a+1] ## i64
      p += 1
    if cand != 0 && score > best
      best = score
      pick = cand
      break if best >= 4
  return false if pick == 0
  saved = trail[0] ## i64
  # Optional proof scratch. Slots 5..36 hold the negated decisions.
  # After refuting the first child, block just that prefix. Unit
  # propagation then takes the second child under the parent prefix.
  state[5+depth] = 0-pick if state.size > 3
  z = wassat_cs_assign(val, trail, pick)
  return false unless wassat_cs_refute(node, args, live, head, edges, order, val, trail, state, saved, depth+1)
  if state.size > 3
    w = state[3] ## i64
    return false if w+depth+2 > state.size
    state[w] = depth+1
    j = 0 ## i64
    while j <= depth
      state[w+1+j] = state[5+j]
      j += 1
    state[3] = w+depth+2
    state[5+depth] = pick
  wassat_cs_undo(val, trail, saved)
  z = wassat_cs_assign(val, trail, 0-pick)
  wassat_cs_refute(node, args, live, head, edges, order, val, trail, state, saved, depth+1)

-> wassat_cs_gather(node, args, live, head, edges, order, state, v, depth, cap) (i64[] i64[] i8[] i64[] i64[] i64[] i64[] i64 i64 i64) i64
  return 0 if depth < 1 || live[v] != 0 || node[3*v] == 0 || state[0] >= cap
  n = node[3*v+2] ## i64
  return 0 if state[1] + 2*n > edges.size
  live[v] = 1
  order[state[0]] = v
  state[0] += 1
  p = node[3*v+1] ## i64
  end_at = p+n
  while p < end_at
    a = wassat_cs_abs(args[p]) ## i64
    e = state[1] ## i64
    edges[e] = v
    edges[e+1] = head[2*a]
    head[2*a] = e
    head[2*a+1] += 1
    state[1] += 2
    p += 1
  p -= n
  while p < end_at
    wassat_cs_gather(node, args, live, head, edges, order, state, wassat_cs_abs(args[p]), depth-1, cap)
    p += 1
  0

-> wassat_cs_equal(node, args, live, head, edges, order, val, trail, state, a, b, depth, cap, limit) (i64[] i64[] i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64) bool
  state[0] = 0
  state[1] = 1
  state[3] = 37 if state.size > 3
  wassat_cs_gather(node, args, live, head, edges, order, state, wassat_cs_abs(a), depth, cap)
  wassat_cs_gather(node, args, live, head, edges, order, state, wassat_cs_abs(b), depth, cap)
  sign = 1 ## i64
  while sign >= -1
    state[2] = limit
    bad = !wassat_cs_assign(val, trail, sign*a) || !wassat_cs_assign(val, trail, 0-sign*b)
    if !bad
      bad = wassat_cs_refute(node, args, live, head, edges, order, val, trail, state, 0, 0)
    wassat_cs_undo(val, trail, 0)
    break unless bad
    state[4] = state[3] if state.size > 3 && sign == 1
    sign -= 2
  i = 0 ## i64
  while i < state[0]
    v = order[i] ## i64
    live[v] = 0
    p = node[3*v+1] ## i64
    end_at = p + node[3*v+2] ## i64
    while p < end_at
      j = 2*wassat_cs_abs(args[p])
      head[j] = 0
      head[j+1] = 0
      p += 1
    i += 1
  sign < -1

# Fold constants and replace inputs by already proved representatives.
# The constant has its own index beyond the last input variable.
-> wassat_cs_fold(node, args, rep, top, v) (i64[] i64[] i64[] i64 i64) i64
  kind = node[3*v] ## i64
  p = node[3*v+1] ## i64
  if kind == 2
    a = wassat_cs_lit(rep, args[p]) ## i64
    b = wassat_cs_lit(rep, args[p+1]) ## i64
    return (0 - top) if a == b
    return top if a == (0 - b)
    return a == top ? (0 - b) : b if wassat_cs_abs(a) == top
    return b == top ? (0 - a) : a if wassat_cs_abs(b) == top
    args[p] = a
    args[p+1] = b
    return v
  end_at = p + node[3*v+2] ## i64
  q = p
  while p < end_at
    x = wassat_cs_lit(rep, args[p]) ## i64
    return x if x == 0 - kind*top
    if wassat_cs_abs(x) != top
      args[q] = x
      q += 1
    p += 1
  n = q - node[3*v+1]
  node[3*v+2] = n
  return kind*top if n == 0
  return args[q-1] if n == 1
  v

# Vary input density to distinguish sparse conjunctions. Complement the
# whole signature if its first bit is set, so opposite functions meet.
-> wassat_cs_sim(node, args, bits, rng, v) (i64[] i64[] i64[] i64[] i64) i64
  kind = node[3*v] ## i64
  key = 0 ## i64
  sign = 1 ## i64
  j = 0 ## i64
  while j < 16
    b = 0 ## i64
    if kind == 0
      b = wassat_xorshift32(rng)
      k = j % 4
      while k > 0
        b &= wassat_xorshift32(rng)
        k -= 1
      b ^= 4294967295 if (j & 4) != 0
    else
      b = 4294967295 if kind == 1
      p = node[3*v+1] ## i64
      end_at = p + node[3*v+2] ## i64
      while p < end_at
        x = args[p] ## i64
        d = bits[16*wassat_cs_abs(x)+j]
        d ^= 4294967295 if x < 0
        if kind == 1
          b &= d
        elsif kind == -1
          b |= d
        else
          b ^= d
        p += 1
    bits[16*v+j] = b
    sign = -1 if j == 0 && (b & 1) != 0
    b ^= 4294967295 if sign < 0
    key = (key*1000003 + b) & 4294967295
    j += 1
  sign * (key+1)

# 'node' and 'args' are private to this cofactor. Once a candidate has
# been proved equal to an earlier node, future gates only use the latter.
-> wassat_cs_sweep(node, args, nv, control, rep, deadline) (i64[] i64[] i64 i64 i64[] i64) i64
  top = nv+1
  size = top+1
  rep[top] = top
  live = i8[size]
  head = i64[2*size]
  edges = i64[16385]
  order = i64[900]
  val = i64[size]
  val[top] = 1
  trail = i64[size]
  state = i64[3]  # equation count, next edge slot, remaining splits
  bits = i64[16*size]
  key = i64[size]
  link = i64[size]
  cap = 1
  while cap < 2*nv
    cap *= 2
  ht = i64[cap]
  rng = i64[1]
  rng[0] = 1
  merged = 0
  v = 0 ## i64
  while v < nv
    v += 1
    return -1 if (v & 255) == 0 && clock_ms() >= deadline
    if v == wassat_cs_abs(control)
      rep[v] = control > 0 ? top : (0 - top)
      next
    rep[v] = v
    if node[3*v] != 0
      rep[v] = wassat_cs_fold(node, args, rep, top, v)
      if rep[v] != v
        merged += 1
        next
    sig = wassat_cs_sim(node, args, bits, rng, v) ## i64
    next if node[3*v] == 0
    s = sig > 0 ? 1 : -1
    k = wassat_cs_abs(sig) - 1
    slot = (k ^ (k >> 16)) & (cap-1)
    if k == 0
      if wassat_cs_equal(node, args, live, head, edges, order, val, trail, state, v, 0-s*top, 9, 240, 30)
        rep[v] = 0-s*top
        merged += 1
      next
    u = ht[slot]
    tries = 0
    while u != 0 && tries < 3
      if wassat_cs_abs(key[u]) == wassat_cs_abs(sig)
        y = key[u] == sig ? u : (0 - u) ## i64
        tries += 1
        if (
          wassat_cs_equal(node, args, live, head, edges, order, val, trail, state, v, y, 4, 64, 4) ||
          wassat_cs_equal(node, args, live, head, edges, order, val, trail, state, v, y, 8, 240, 20) ||
          wassat_cs_equal(node, args, live, head, edges, order, val, trail, state, v, y, 20, 900, 425)
        )
          rep[v] = y
          merged += 1
          break
      u = link[u]
    if rep[v] == v
      link[v] = ht[slot]
      ht[slot] = v
      key[v] = sig
  merged

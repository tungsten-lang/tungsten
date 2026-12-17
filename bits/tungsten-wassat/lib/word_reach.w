# A sequence of circuit constraints requires a permutation of fixed
# words and one free initial word. To disprove it we can forget the
# order and close the set of available values under all the transitions
# in all the stages. Each transition uses at most two earlier words.
# Accept UNSAT only when every admissible start misses a required value.
#
# Decode topological gates of at most three inputs. Each clause excludes
# one subcube of the truth table. The two masks must partition all rows.
# Primary wires are numbered in encounter order, starting with a spare
# wire, then the permutation, control pairs and the free word.
-> wassat_reach_decode(lits,offs,lens,nv,nc,n,g,primary,units,support,deadline) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[] i32[] i64[] i64) bool
  ci = 0 ## i64
  count = 0 ## i64
  while ci < nc
    return false if (ci & 32767) == 0 && clock_ms() >= deadline
    off = offs[ci] ## i64
    width = lens[ci] ## i64
    return false if width < 1 || width > 4
    if width == 1
      return false if count >= units.size
      lit = lits[off] ## i64
      return false if lit == 0 || lit < -nv || lit > nv
      units[count] = lit; count += 1
    else
      v = 0 ## i64
      j = 0 ## i64
      while j < width
        x = lits[off+j].abs ## i64
        return false if x == 0 || x > nv
        v = x if x > v
        j += 1
      at = 4*v ## i64
      shift = -1 ## i64
      bad = 255 ## i64
      j = 0
      while j < width
        lit = lits[off+j]
        x = lit.abs
        if x == v
          return false if shift >= 0
          shift = lit < 0 ? 8 : 0
        else
          k = 1 ## i64
          while k <= 3 && g[at+k] != 0 && g[at+k] != x
            k += 1
          return false if k > 3
          g[at+k] = x
          pattern = (k == 1 ? 170 : (k == 2 ? 204 : 240)) ## i64
          bad &= lit < 0 ? pattern : (255 ^ pattern)
        j += 1
      g[at] |= bad << shift
    ci += 1
  return false if count != 4*n
  pos = 0 ## i64
  v = 1
  while v <= nv
    at = 4*v
    if g[at+1] == 0
      return false if pos >= primary.size
      primary[pos] = v
      g[at] = -1-pos
      group = 2*n ## i64
      if pos > 0 && pos <= 12*(n-1)
        group = (pos-1) / 12
      elsif pos > 12*(n-1) && pos <= 12*(n-1)+8*n
        group = n + (pos-1-12*(n-1)) / 8
      elsif pos > 12*(n-1)+8*n
        group = n-1
      support[v] = 1 << group
      pos += 1
    else
      h = g[at] & 255 ## i64
      return false if (h ^ (g[at] >> 8)) != 255
      if g[at+3] == 0
        return false if g[at+2] == 0 || !(h == 17 || h == 34 || h == 68 || h == 136 || h == 102 || h == 153)
      else
        return false unless h == 39 || h == 114 || h == 141 || h == 216
      g[at] = h
      support[v] = support[g[at+1]] | support[g[at+2]] | support[g[at+3]]
    v += 1
  pos == primary.size

# Flatten positive products only. A negative leaf remains a literal.
-> wassat_reach_factors(v,g,stack,terms) (i64 i32[] i32[] i32[]) i64
  return 0 if v <= 0
  stack[0] = v
  top = 1 ## i64
  count = 0 ## i64
  visits = 0 ## i64
  while top > 0
    top -= 1
    x = stack[top] ## i64
    code = (x > 0 ? g[4*x] : 0) ## i64
    visits += 1
    return 0 if visits > 2*terms.size
    if code == 136 || code == 68 || code == 34 || code == 17
      return 0 if top+1 >= stack.size
      a = g[4*x+1]; b = g[4*x+2]
      stack[top] = (code == 68 || code == 17) ? -a : a
      stack[top+1] = (code == 34 || code == 17) ? -b : b
      top += 2
    else
      return 0 if count >= terms.size
      terms[count] = x; count += 1
  count

# Each disjunction forces one particular value into some slot. There
# are as many distinct required values as slots, hence no others fit.
-> wassat_reach_values(n,g,primary,units,values) (i64 i32[] i32[] i32[] i32[]) bool
  used = i8[4096]
  stack = i32[64]; terms = i32[32]; bits = i32[12]
  i = 0 ## i64
  while i < n-1
    count = wassat_reach_factors(-units[i+1],g,stack,terms)
    return false if count < 1
    j = 0 ## i64
    while j < count
      return false if wassat_reach_factors(-terms[j],g,stack,bits) != 12
      value = 0 ## i64
      slot = -1 ## i64
      seen = 0 ## i64
      k = 0 ## i64
      while k < 12
        x = bits[k] ## i64
        pos = -g[4*x.abs]-2 ## i64
        return false if pos < 0 || pos >= 12*(n-1)
        slot = pos / 12 if k == 0
        return false if slot != pos / 12
        bit = 1 << (11-pos%12) ## i64
        seen |= bit
        value |= bit if x > 0
        k += 1
      return false if seen != 4095 || (j > 0 && value != values[i])
      values[i] = value
      j += 1
    return false if used[values[i]] != 0
    used[values[i]] = 1
    i += 1
  # The two high control bits cannot both be set. This leaves exactly
  # the twelve codes covered by each side of the simulation.
  i = 0
  while i < 2*n
    v = -units[n+i]
    return false if v <= 0 || g[4*v] != 136
    a = primary[1+12*(n-1)+4*i]; b = primary[2+12*(n-1)+4*i]
    x = g[4*v+1]; y = g[4*v+2]
    return false unless (a == x && b == y) || (a == y && b == x)
    i += 1
  true

# Intern exact gate tuples after mapping a term's inputs to roles.
# Slots 1..12 are the proposed result, 13..20 the control pair,
# 21..32 and 33..44 the two operands. Collisions require a full match.
# m: completed starts, words, next node, stamp, visits, probes, admitted
# starts, max reached, simulated gates, queries, reserved, deadline,
# term kind, stopped.
-> wassat_reach_intern(v,depth,g,stamp,cache,table,defs,uses,m) (i64 i64 i32[] i32[] i32[] i32[] i32[] i8[] i64[]) i64
  return 0 if v == 0
  return cache[v] if g[4*v] < 0 || stamp[v] == m[3]
  return -1 if depth >= 256 || m[4] > 12000000
  m[4] += 1
  a = wassat_reach_intern(g[4*v+1],depth+1,g,stamp,cache,table,defs,uses,m)
  return -1 if a <= 0
  b = wassat_reach_intern(g[4*v+2],depth+1,g,stamp,cache,table,defs,uses,m)
  return -1 if b <= 0
  c = wassat_reach_intern(g[4*v+3],depth+1,g,stamp,cache,table,defs,uses,m)
  return -1 if c < 0 || (g[4*v+3] != 0 && c == 0)
  h = g[4*v] ## i64
  at = (a*73856093 ^ b*19349663 ^ c*83492791 ^ h*2654435761) & 131071 ## i64
  id = table[at] ## i64
  while id != 0
    break if defs[4*id] == h && defs[4*id+1] == a && defs[4*id+2] == b && defs[4*id+3] == c
    m[5] += 1
    return -1 if m[5] > 24000000
    at = (at+1) & 131071
    id = table[at]
  if id == 0
    id = m[2]
    return -1 if id >= 65536
    m[2] += 1
    defs[4*id] = h; defs[4*id+1] = a; defs[4*id+2] = b; defs[4*id+3] = c
    table[at] = id
  uses[id] |= m[12]
  stamp[v] = m[3]; cache[v] = id
  id

-> wassat_reach_slot(cache,primary,n,group,role) (i32[] i32[] i64 i64 i64) i64
  start = group == n-1 ? primary.size-12 : 1+12*group
  i = 0
  while i < 12
    cache[primary[start+i]] = role+i
    i += 1
  0

# A stage introduces exactly one new word. Each alternatives list is
# widened to include every term of its arity at ANY stage, ignoring
# order restrictions. This can lose refutations but cannot add one.
-> wassat_reach_program(n,g,units,primary,support,defs,uses,roots,m,ids) (i64 i32[] i32[] i32[] i64[] i32[] i8[] i8[] i64[] i32[]) bool
  stack = i32[4096]; terms = i32[4096]
  stamp = i32[support.size]; cache = i32[support.size]; table = i32[131072]
  words = (1 << n)-1
  seen = 0 ## i64
  m[2] = 45
  i = 0 ## i64
  while i < n
    root = -units[3*n+i] ## i64
    count = wassat_reach_factors(root,g,stack,terms)
    return false if count == 0
    fresh = support[root] & words & (words ^ seen) ## i64
    return false if fresh == 0 || (fresh & (fresh-1)) != 0
    return false if i == 0 && fresh != (1 << (n-1))
    controls = support[root] >> n ## i64
    return false if controls == 0 || controls > words || (controls & (controls-1)) != 0
    wassat_reach_slot(cache,primary,n,popcount(fresh-1),1)
    base = 1+12*(n-1)+8*popcount(controls-1)
    j = 0
    while j < 8
      cache[primary[base+j]] = 13+j
      j += 1
    j = 0
    while j < count
      return false if (j & 63) == 0 && clock_ms() >= m[11]
      term = -terms[j] ## i64
      return false if term <= 0 || g[4*term] < 0
      earlier = support[term] & seen ## i64
      num = popcount(earlier) ## i64
      return false if num > 2
      role = 21
      while earlier != 0
        low = earlier & (0-earlier)
        wassat_reach_slot(cache,primary,n,popcount(low-1),role)
        role += 12
        earlier &= earlier-1
      m[12] = i == 0 ? 1 : (2 << num)
      m[3] += 1
      id = wassat_reach_intern(term,0,g,stamp,cache,table,defs,uses,m)
      return false if id < 45
      roots[id] |= m[12]
      if ids.size > 0
        return false if ids[term] != 0 && ids[term] != id
        ids[term] = id
      j += 1
    seen |= fresh
    i += 1
  seen == words

# Evaluate a disjunction for a fixed result and operands, trying all
# 12 * 12 control pairs in three batches. Only 16 bits of the last
# batch are valid. A stopped simulation always invalidates the proof.
-> wassat_reach_ask(kind,value,a,b,defs,order,head,controls,state,m) (i64 i64 i64 i64 i32[] i32[] i32[] i64[] i64[] i64[]) bool
  if (m[9] & 127) == 0 && clock_ms() >= m[11]
    m[13] = 1
    return false
  m[9] += 1
  first = head[2*kind] ## i64
  last = head[2*kind+1] ## i64
  stop = head[2*kind+2] ## i64
  return false if stop == last
  j = 0 ## i64
  while j < 12
    state[1+j] = 0-((value >> (11-j)) & 1)
    state[21+j] = 0-((a >> (11-j)) & 1)
    state[33+j] = 0-((b >> (11-j)) & 1)
    j += 1
  full = -1 ## i64
  batch = 0 ## i64
  while batch < 3
    j = 0
    while j < 8
      state[13+j] = controls[8*batch+j]
      j += 1
    m[8] += last-first
    j = first
    while j < last
      v = order[j] ## i64
      h = defs[4*v] ## i64
      x = state[defs[4*v+1]] ## i64
      y = state[defs[4*v+2]] ## i64
      if h == 136
        state[v] = x & y
      elsif h == 17
        state[v] = full ^ (x | y)
      elsif h == 34
        state[v] = x & (full ^ y)
      elsif h == 68
        state[v] = y & (full ^ x)
      elsif h == 102
        state[v] = x ^ y
      elsif h == 153
        state[v] = full ^ (x ^ y)
      else
        z = state[defs[4*v+3]] ## i64
        y ^= full if (h & 2) != 0
        z ^= full if (h & 1) != 0
        state[v] = (x & y) | ((full ^ x) & z)
      j += 1
    mask = (batch == 2 ? 65535 : full) ## i64
    while j < stop
      return true if (state[order[j]] & mask) != 0
      j += 1
    batch += 1
  false

# Kinds 0..3 stand for the initial constraint and then transitions
# with zero, one or two earlier words. List gates in topological order,
# followed by the disjuncts to test for each kind.
-> wassat_reach_closure(values,defs,uses,roots,m,closed) (i32[] i32[] i8[] i8[] i64[] i32[]) bool
  order = i32[8*m[2]]; head = i32[9]
  state = i64[m[2]]; controls = i64[24]
  top = 0 ## i64
  kind = 0 ## i64
  while kind < 4
    v = 45 ## i64
    while v < m[2]
      if (uses[v] & (1 << kind)) != 0
        order[top] = v; top += 1
      v += 1
    head[2*kind+1] = top
    v = 45
    while v < m[2]
      if (roots[v] & (1 << kind)) != 0
        order[top] = v; top += 1
      v += 1
    head[2*kind+2] = top
    kind += 1
  i = 0 ## i64
  while i < 144
    code = 16*(i/12) + i%12 ## i64
    j = 0 ## i64
    while j < 8
      controls[8*(i/64)+j] |= 1 << (i%64) if (code & (1 << (7-j))) != 0
      j += 1
    i += 1

  # Cache all transitions between permutation slots. Two different
  # slots cannot hold the same value. The free word has no such limit.
  size = values.size ## i64
  link = i64[size]; pair = i64[size*size]
  initial = 0 ## i64
  i = 0
  while i < size
    initial |= 1 << i if wassat_reach_ask(1,values[i],0,0,defs,order,head,controls,state,m)
    j = 0
    while j < size
      if i != j
        link[i] |= 1 << j if wassat_reach_ask(2,values[j],values[i],0,defs,order,head,controls,state,m)
        a = 0 ## i64
        while a < size
          if a != i && a != j && wassat_reach_ask(3,values[j],values[i],values[a],defs,order,head,controls,state,m)
            pair[i*size+a] |= 1 << j
            pair[a*size+i] |= 1 << j
          a += 1
      return false if m[13] != 0
      j += 1
    i += 1
  # Split the 4096 possible starts into disjoint residue classes. The
  # program and the fixed-slot tables are read-only after this point.
  workers = 1
  if closed.size == 0 && m[2] >= 1024 && env("WASSAT_SEQUENTIAL") != "1"
    workers = System.cpu_count
    workers = 4 if workers > 4
  if workers <= 1
    return wassat_reach_part(values,defs,order,head,controls,state,m,link,pair,initial,0,1,closed) && m[0] == 4096
  totals = i64[16*workers]
  handles = []
  i = 0
  while i < workers
    handles.push(wassat_reach_start(values,defs,order,head,controls,m[2],m[11],link,pair,initial,i,workers,totals))
    i += 1
  handles.each -> (handle)
    z = handle.join
  i = 0
  while i < workers
    m[0] += totals[16*i]
    m[6] += totals[16*i+6]
    m[7] = totals[16*i+7] if totals[16*i+7] > m[7]
    m[8] += totals[16*i+8]
    m[9] += totals[16*i+9]
    i += 1
  m[0] == 4096 && clock_ms() < m[11]

-> wassat_reach_start(values,defs,order,head,controls,nodes,deadline,link,pair,initial,offset,stride,totals)
  Thread.new ->
    m = i64[14]
    m[11] = deadline
    state = i64[nodes]
    ok = wassat_reach_part(values,defs,order,head,controls,state,m,link,pair,initial,offset,stride,i32[0])
    slot = 16*offset
    totals[slot+6] = m[6]; totals[slot+7] = m[7]
    totals[slot+8] = m[8]; totals[slot+9] = m[9]
    # A timeout, a reachable set or a missing worker leaves a zero
    # count. Only a completely examined partition can contribute.
    totals[slot] = m[0] if ok
    0

-> wassat_reach_part(values,defs,order,head,controls,state,m,link,pair,initial,offset,stride,closed) (i32[] i32[] i32[] i32[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i32[]) bool
  size = values.size ## i64
  all = (1 << size)-1 ## i64
  start = offset ## i64
  while start < 4096
    if wassat_reach_ask(0,start,0,0,defs,order,head,controls,state,m)
      m[6] += 1
      avail = initial ## i64
      j = 0 ## i64
      while j < size
        avail |= 1 << j if wassat_reach_ask(2,values[j],start,0,defs,order,head,controls,state,m)
        j += 1
      # Each newly available slot fires once, also forming pairs
      # with the free word and with every previously processed slot.
      done = 0 ## i64
      while done != avail
        return false if m[13] != 0 || avail == all
        pending = avail ^ done ## i64
        low = pending & (0-pending) ## i64
        i = popcount(low-1) ## i64
        avail |= link[i]
        d = done ## i64
        while d != 0
          a = popcount((d & (0-d))-1) ## i64
          avail |= pair[i*size+a]
          d &= d-1
        done |= low
        j = 0
        while j < size
          if (avail & (1 << j)) == 0
            if wassat_reach_ask(3,values[j],values[i],start,defs,order,head,controls,state,m) || wassat_reach_ask(3,values[j],start,values[i],defs,order,head,controls,state,m)
              avail |= 1 << j
          j += 1
      count = popcount(avail)
      # A zero entry denotes an inadmissible initial word. The proof
      # mode checks the proposed sets independently in a projected CNF.
      closed[start] = 1+avail if closed.size > 0
      m[7] = count if count > m[7]
    return false if m[13] != 0
    m[0] += 1
    start += stride
  m[13] == 0 && clock_ms() < m[11]

-> wassat_reach_refute(lits,offs,lens,nv,nc,nu,m,deadline) (i64[] i64[] i64[] i64 i64 i64 i64[] i64) bool
  return false if nu < 12 || nu > 96 || nu%4 != 0 || nv > 2000000
  n = nu/4 ## i64
  return false if nv < 20*n+1
  m[1] = n-1; m[11] = deadline
  g = i32[4*(nv+1)]; support = i64[nv+1]
  primary = i32[20*n+1]; units = i32[nu]; values = i32[n-1]
  return false unless wassat_reach_decode(lits,offs,lens,nv,nc,n,g,primary,units,support,deadline)
  return false unless wassat_reach_values(n,g,primary,units,values)
  defs = i32[4*65536]; uses = i8[65536]; roots = i8[65536]
  return false unless wassat_reach_program(n,g,units,primary,support,defs,uses,roots,m,i32[0])
  wassat_reach_closure(values,defs,uses,roots,m,i32[0])

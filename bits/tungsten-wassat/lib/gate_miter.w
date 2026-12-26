# Grouped Tseitin gates with an asserted XOR/XNOR comparator. Signatures
# nominate pairs; only UNSAT assumption queries can license new clauses.
use xorshift
use circuit_cones

-> wassat_gm_decode_rows(lits, offs, lens, ci, last, v, args, arity, table) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[]) bool
  n = 0
  i = ci
  while i < last
    j = 1
    while j < lens[i]
      u = lits[offs[i] + j].abs
      return false if u == v
      k = 0
      while k < n && args[4*v + k] != u
        k += 1
      if k == n
        return false if n == 4
        args[4*v + n] = u
        n += 1
      j += 1
    i += 1
  arity[v] = n
  mask = (1 << (1 << n)) - 1
  allow0 = mask
  allow1 = mask
  i = ci
  while i < last
    bad = mask
    j = 1
    while j < lens[i]
      lit = lits[offs[i]+j]
      k = 0
      while args[4*v+k] != lit.abs
        k += 1
      pattern = 43690
      pattern = 52428 if k == 1
      pattern = 61680 if k == 2
      pattern = 65280 if k == 3
      bad &= lit > 0 ? (pattern ^ -1) : pattern
      j += 1
    if lits[offs[i]] > 0
      allow0 &= (bad ^ -1)
    else
      allow1 &= (bad ^ -1)
    i += 1
  table[v] = allow1
  (allow0 ^ allow1) == mask

-> wassat_gm_cone(root, args, arity, flags, side, queue) (i64 i64[] i64[] i64[] i64 i64[])
  queue[0] = root
  flags[root] |= side
  i = 0
  n = 1
  while i < n
    v = queue[i]
    i += 1
    j = 0
    while j < arity[v]
      u = args[4*v+j]
      if (flags[u] & side) == 0
        flags[u] |= side
        queue[n] = u
        n += 1
      j += 1
  n

-> wassat_gm_free4(a, b, c, d) (i64[] i64[] i64[] i64[]) i64
  z = ccall("w_value_free_w", a)
  z = ccall("w_value_free_w", b)
  z = ccall("w_value_free_w", c)
  z = ccall("w_value_free_w", d)
  0

# Select 64 truth-table entries at once. Bit j of a is the low bit
# of the index for lane j. Unused high inputs read the zero word.
-> wassat_gm_mux(sel, low, high) (i64 i64 i64) i64
  low ^ (sel & (high ^ low))

-> wassat_gm_two(t, a, b) (i64 i64 i64) i64
  lo = wassat_gm_mux(a,0-(t & 1),0-((t >> 1) & 1))
  hi = wassat_gm_mux(a,0-((t >> 2) & 1),0-((t >> 3) & 1))
  wassat_gm_mux(b,lo,hi)

-> wassat_gm_four(t, a, b, c, d) (i64 i64 i64 i64 i64) i64
  lo = wassat_gm_mux(c,wassat_gm_two(t,a,b),wassat_gm_two(t >> 4,a,b))
  hi = wassat_gm_mux(c,wassat_gm_two(t >> 8,a,b),wassat_gm_two(t >> 12,a,b))
  wassat_gm_mux(d,lo,hi)

# Simulate one word of patterns in topological order. In support
# mode the same traversal unions sets of primary inputs instead.
-> wassat_gm_word(queue, count, arity, args, table, word, support) (i64[] i64 i64[] i64[] i64[] i64[] bool) i64
  i = 0 ## i64
  while i < count
    v = queue[i] ## i64
    n = arity[v] ## i64
    value = 0 ## i64
    if support
      j = 0 ## i64
      while j < n
        value |= word[args[4*v+j]]
        j += 1
    else
      value = wassat_gm_four(table[v],word[args[4*v]],word[args[4*v+1]],word[args[4*v+2]],word[args[4*v+3]])
    word[v] = value
    i += 1
  0

# Uniform random words rarely distinguish gates deep in a conditional
# computation. Toggle each pin at the all-zero input. Among the pins that
# change the first output, randomize high-fanout pins first and gradually
# enable the others. The remaining inputs vary throughout the sweep.
-> wassat_gm_patterns(nv, a, flags, queue, count, arity, args, table, fixed, sig, width, digest)
  pins = []
  v = 1
  while v <= nv
    pins.push(v) if arity[v] == 0 && flags[v] != 0 && fixed[v] == 0
    v += 1
  return false if pins.size == 0 || pins.size > 512
  word = i64[nv+1]
  fan = i64[nv+1]
  i = 0
  while i < count
    v = queue[i]
    if (flags[v] & 1) != 0
      j = 0
      while j < arity[v]
        fan[args[4*v+j]] += 1
        j += 1
    i += 1
  ranked = []
  start = 0
  while start < pins.size
    i = 0
    while i < pins.size
      word[pins[i]] = i >= start && i < start+48 ? 1 << (i-start) : 0
      i += 1
    wassat_gm_word(queue,count,arity,args,table,word,true)
    i = 0
    while i < count
      v = queue[i]
      bits = word[v] ## i64
      while bits != 0
        bits &= bits-1
        width[v] += 1
      i += 1
    v = 1
    while v <= nv
      word[v] = -1 if fixed[v] > 0 && arity[v] == 0
      v += 1
    wassat_gm_word(queue,count,arity,args,table,word,false)
    baseline = (word[a] >> 48) & 1
    i = start
    while i < start+48 && i < pins.size
      v = pins[i]
      if ((word[a] >> (i-start)) & 1) != baseline
        ranked.push((nv-fan[v])*(nv+1)+v)
      i += 1
    start += 48
  enabled = i64[nv+1]
  rank = 0
  ranked.sort.each -> (key)
    rank += 1
    enabled[key%(nv+1)] = rank
  rng = i64[1]
  rng[0] = 846
  # Normalize a signal and its complement to the same fingerprint.
  # Include the uniform probes, even if every one of them agreed.
  batch = -16
  split = 4*(rank+1)
  samples = count > 65536 ? 64 : 24
  while batch < split + 5*samples
    if batch >= 0
      pins.each -> (pin)
        if batch >= split
          # Long carries are rare on unbiased inputs. Alternate sparse
          # and dense words, halving the minority density in each group.
          bits = -1
          left = 1 + (batch-split) / samples
          while left > 0
            bits &= (wassat_xorshift32(rng) << 32) | wassat_xorshift32(rng)
            left -= 1
          word[pin] = (batch & 1) == 0 ? bits : bits ^ -1
        elsif 4*enabled[pin] <= batch
          word[pin] = (wassat_xorshift32(rng) << 32) | wassat_xorshift32(rng)
        else
          word[pin] = 0
      wassat_gm_word(queue,count,arity,args,table,word,false)
    i = 0
    while i < count
      v = queue[i]
      sample = batch < 0 ? sig[16*v+16+batch] : word[v] ## i64
      sample ^= -1 if (sig[16*v] & 1) != 0
      digest[v] = (digest[v]*1000003+sample) & 576460752303423487
      i += 1
    batch += 1
  wassat_gm_free4(word,fan,enabled,rng)
  true

# Match the shallowest signal on each side. Establish equalities on
# smaller supports before asking about the gates that depend on them.
-> wassat_gm_ranked(nv, a, flags, queue, count, arity, args, table, fixed, sig, order)
  width = i64[nv+1]
  digest = i64[nv+1]
  if !wassat_gm_patterns(nv,a,flags,queue,count,arity,args,table,fixed,sig,width,digest)
    z = ccall("w_value_free_w", width)
    z = ccall("w_value_free_w", digest)
    return nil
  stride = nv+1
  right = {}
  used = {}
  targets = []
  sorted = order.sort
  sorted.each -> (key)
    v = key % stride
    hash = digest[v]
    if hash != 0 && flags[v] == 2 && !right.has_key?(hash)
      right[hash] = v
  sorted.each -> (key)
    v = key % stride
    hash = digest[v]
    if flags[v] == 1 && right.has_key?(hash) && !used.has_key?(hash)
      targets.push(width[v]*stride*stride+key)
      used[hash] = true
  pairs = []
  targets.sort.each -> (key)
    v = key % stride
    y = right[digest[v]]
    pairs.push(v)
    pairs.push(((sig[16*v] ^ sig[16*y]) & 1) == 0 ? y : 0-y)
  z = ccall("w_value_free_w", width)
  z = ccall("w_value_free_w", digest)
  pairs.size > 2 ? pairs : nil

-> wassat_gm_schedule(f, wide = false)
  nc = f["flat_ncl"]
  nv = f["nvars"]
  return nil if nc < 5 || nv > 262144 || nc > 1200000
  return nil if !wide && (nv > 65536 || nc > 262144)
  lens = f["flat_lens"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lits = f["flat_lits"] ## i64[]
  return nil unless lens[0] == 3 && lens[1] == 3 && lens[2] == 3 && lens[3] == 3
  root = lits[0].abs
  return nil unless lits[offs[1]].abs == root && lits[offs[2]].abs == root && lits[offs[3]].abs == root
  arity = i64[nv+1]; args = i64[4*(nv+1)]; table = i64[nv+1]; fixed = i64[nv+1]
  ci = 0
  gates = 0
  assertion = 0
  while ci < nc
    if lens[ci] == 0
      wassat_gm_free4(arity, args, table, fixed)
      return nil
    lit = lits[offs[ci]]
    v = lit.abs
    if lens[ci] == 1
      if fixed[v] != 0
        wassat_gm_free4(arity, args, table, fixed)
        return nil
      fixed[v] = lit
      assertion = lit if v == root
      ci += 1
    else
      if arity[v] != 0 || (!wide && gates >= 16384)
        wassat_gm_free4(arity, args, table, fixed)
        return nil
      last = ci + 1
      while last < nc && lens[last] > 1 && lits[offs[last]].abs == v
        last += 1
      if last - ci > 16 || !wassat_gm_decode_rows(lits, offs, lens, ci, last, v, args, arity, table)
        wassat_gm_free4(arity, args, table, fixed)
        return nil
      if v == root && !(arity[v] == 2 && (table[v] == 6 || table[v] == 9))
        wassat_gm_free4(arity, args, table, fixed)
        return nil
      gates += 1
      ci = last
  if assertion == 0
    wassat_gm_free4(arity, args, table, fixed)
    return nil
  a = args[4*root]; b = args[4*root+1]
  flags = i64[nv+1]; queue = i64[nv+1]
  wassat_gm_cone(a,args,arity,flags,1,queue)
  wassat_gm_cone(b,args,arity,flags,2,queue)
  depth = i64[nv+1]; sig = i64[16*(nv+1)]
  order = []
  seed = 846
  v = 1
  while v <= nv
    if arity[v] > 0
      if v != root && (flags[v] == 0 || fixed[v] != 0)
        wassat_gm_free4(flags, queue, depth, sig)
        wassat_gm_free4(arity, args, table, fixed)
        return nil
      depth[v] = -1
    elsif flags[v] != 0
      order.push(v)
      j = 0
      while j < 16
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        sig[16*v+j] = fixed[v] == 0 ? seed : (fixed[v] > 0 ? -1 : 0)
        j += 1
    v += 1
  # Reverse fanout lists allow a topological pass even if the two circuits
  # use different variable numbering. A gate enters the queue exactly once.
  heads = i64[nv + 1]
  links = i64[4 * gates + 1]
  sinks = i64[4 * gates + 1]
  pending = i64[nv + 1]
  edges = 0
  count = 0
  v = 1
  while v <= nv
    if arity[v] > 0
      j = 0
      while j < arity[v]
        u = args[4*v+j]
        if arity[u] > 0
          pending[v] += 1
          edges += 1
          sinks[edges] = v
          links[edges] = heads[u]
          heads[u] = edges
        j += 1
      if pending[v] == 0
        queue[count] = v
        count += 1
    v += 1
  i = 0
  while i < count
    v = queue[i]
    level = 0
    j = 0
    while j < arity[v]
      dep = depth[args[4*v+j]]
      level = dep if dep > level
      j += 1
    depth[v] = level + 1
    order.push(depth[v]*(nv+1)+v) if v != root
    k = 0
    while k < 16
      sig[16*v+k] = wassat_gm_four(table[v],sig[16*args[4*v]+k],sig[16*args[4*v+1]+k],sig[16*args[4*v+2]+k],sig[16*args[4*v+3]+k])
      k += 1
    edge = heads[v]
    while edge != 0
      u = sinks[edge]
      pending[u] -= 1
      if pending[u] == 0
        queue[count] = u
        count += 1
      edge = links[edge]
    i += 1
  wassat_gm_free4(heads, links, sinks, pending)
  # A cycle, or a sampled input satisfying the asserted comparator, makes
  # an equivalence sweep unproductive. Leave it to the ordinary solver.
  consistent = count == gates
  j = 0
  while j < 16 && consistent
    consistent = sig[16*root+j] == (assertion > 0 ? 0 : -1)
    j += 1
  unless consistent
    wassat_gm_free4(arity,args,table,fixed)
    wassat_gm_free4(flags,queue,depth,sig)
    return nil
  if wide
    pairs = wassat_gm_ranked(nv,a,flags,queue,count,arity,args,table,fixed,sig,order)
    wassat_gm_free4(flags,queue,depth,sig)
    if pairs == nil
      wassat_gm_free4(arity,args,table,fixed)
      return nil
    z = ccall("w_value_free_w", arity)
    z = ccall("w_value_free_w", table)
    z = ccall("w_value_free_w", fixed)
    return { "pairs": pairs, "assertion": assertion, "ranked": true, "inputs": args }
  wassat_gm_free4(arity, args, table, fixed)
  z = ccall("w_value_free_w", queue)
  z = ccall("w_value_free_w", depth)
  reps = {}
  pairs = []
  cross = false
  order.sort.each -> (key)
    x = key % (nv+1)
    word = sig[16*x]
    h = word < 0 ? (word ^ -1) : word
    if reps.has_key?(h)
      y = reps[h]
      flip = word == sig[16*y] ? 0 : -1
      same = true
      k = 1
      while k < 16
        same = false if sig[16*x+k] != (sig[16*y+k] ^ flip)
        k += 1
      if same && !((x == a && y == b) || (x == b && y == a))
        pairs.push(x)
        pairs.push(flip == 0 ? y : 0-y)
        cross = true if (flags[x] == 1 && flags[y] == 2) || (flags[x] == 2 && flags[y] == 1)
    else
      reps[h] = x
  z = ccall("w_value_free_w", flags)
  z = ccall("w_value_free_w", sig)
  return nil unless cross
  { "pairs": pairs, "assertion": assertion }

# Limit the initial decision priorities to a small neighborhood of the
# current comparison. Stop at previously proved equalities. The solver
# still sees the entire circuit and may branch beyond this boundary.
-> wassat_gm_priority(inputs, seen, matched, stamp, x, y)
  vars = [x,y.abs]
  seen[x] = stamp
  seen[y.abs] = stamp
  i = 0
  while i < vars.size && vars.size < 96
    v = vars[i]
    i += 1
    if matched[v] == 0
      j = 0
      while j < 4
        u = inputs[4*v+j]
        break if u == 0
        if seen[u] != stamp
          vars.push(u)
          seen[u] = stamp
        j += 1
  vars

-> wassat_gm_map(nodes, ids, lit)
  v = lit.abs
  if ids[v] == 0
    nodes.push(v)
    ids[v] = nodes.size
  lit > 0 ? ids[v] : 0-ids[v]

# A fixed number of gates may stop halfway through a carry chain.
# Traverse unmatched logic freely, charging one level for crossing an
# established equality. Queue a gate again if a cheaper path reaches it.
# Reserve consecutive ids for the first occurrence of each pair and
# append their partners afterwards. Both original definitions stay live.
-> wassat_gm_frontier(owner, inputs, nodes, ids, matched, depth)
  queue = wassat_query_box(owner)
  nodes.each -> (v)
    depth[v] = 3
    queue.push(v)
  i = 0
  while i < queue.size
    v = queue[i]
    i += 1
    left = depth[v]
    peer = matched[v].abs
    left -= 1 if peer != 0
    if left > 0
      u = v
      while u != 0
        j = 0
        while j < 4
          w = inputs[4*u+j]
          break if w == 0
          p = matched[w].abs
          w = p if p != 0 && p < w
          if depth[w] < left
            depth[w] = left
            queue.push(w)
            z = wassat_gm_map(nodes,ids,w)
          j += 1
        u = u == v ? peer : 0
    return false if nodes.size > 90000
  count = nodes.size
  i = 0
  while i < count
    v = nodes[i]
    p = matched[v].abs
    if p != 0
      z = wassat_gm_map(nodes,ids,p)
      depth[p] = depth[v]
    i += 1
  true

# Extract a bounded neighborhood of the two signals, including the
# definitions on BOTH sides of previously established equivalences.
# Only copy original rows and the two proved implications for a pair.
# At the frontier, unexpanded inputs are free. Thus local SAT or a
# budget miss says nothing, while a local refutation is valid globally.
-> wassat_gm_local(f, first, ids, matched, x, y, limit, mode, work, inputs = nil)
  owner = wassat_query_storage()
  nodes = wassat_query_box(owner)
  rows = wassat_query_box(owner)
  lens = f["flat_lens"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lits = f["flat_lits"] ## i64[]
  nc = f["flat_ncl"]
  a = wassat_gm_map(nodes,ids,x)
  b = wassat_gm_map(nodes,ids,y)
  depth = nil
  if inputs != nil
    depth = wassat_query_i64(owner,ids.size)
    if !wassat_gm_frontier(owner,inputs,nodes,ids,matched,depth)
      nodes.each -> (v)
        ids[v] = 0
      z = wassat_query_destroy(owner)
      return nil
    limit = nodes.size
  i = 0
  while i < nodes.size && i < limit
    v = nodes[i]
    i += 1
    u = matched[v]
    if u != 0
      peer = wassat_gm_map(nodes,ids,u)
      if peer.abs > i
        wassat_cone_owned_clause(rows,[0-i,peer],owner)
        wassat_cone_owned_clause(rows,[i,0-peer],owner)
    ci = first[v]-1
    ci = -1 if depth != nil && u != 0 && depth[v] <= 1
    while ci >= 0 && ci < nc && lits[offs[ci]].abs == v
      row = []
      j = 0
      while j < lens[ci]
        row.push(wassat_gm_map(nodes,ids,lits[offs[ci]+j]))
        j += 1
      wassat_cone_owned_clause(rows,row,owner)
      ci += 1
  nodes.each -> (v)
    ids[v] = 0
  query = Wassat.new(nodes.size,rows,WASSAT_PROOF_DRAT,0,false,owner)
  wassat_query_keep(owner,query,0)
  query.disable_walk
  query.disable_inprocess
  cap = inputs == nil ? 12000 : 32000
  r = query.solve_assuming_budget([a,0-b],cap)
  if r["status"] == -1 && x > 0
    r = query.solve_assuming_budget([0-a,b],cap)
  work[0] += 1
  work[1] += r["conflicts"]
  proof = nil
  if r["status"] == -1
    work[2] += 1
    proof = mode == WASSAT_PROOF_DRAT ? wassat_cone_lift_drat(r["drat"],nodes) : []
  z = wassat_query_destroy(owner)
  proof

-> wassat_gm_solve(f, plan, mode, path, long_search = false)
  started = clock_ms()
  nv = f["nvars"]
  nc = f["flat_ncl"]
  lens = f["flat_lens"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lits = f["flat_lits"] ## i64[]
  assertion = plan["assertion"]
  salive = i64[nc]
  spgid = i64[mode == WASSAT_PROOF_WRAT ? nc : 0]
  kept = 0
  ci = 0
  while ci < nc
    unless lens[ci] == 1 && lits[offs[ci]] == assertion
      salive[ci] = 1
      spgid[ci] = kept + 1 if mode == WASSAT_PROOF_WRAT
      kept += 1
    ci += 1
  art = wassat_raw_artifact(f, nv)
  orig_empty = art["falive"]
  art["fsynth"] = false
  art["falive"] = salive
  art["fpgid"] = spgid
  art["next_gid"] = kept + 1
  solver = Wassat.from_flat(nv, art, 0, mode)
  z = ccall("w_value_free_w", salive)
  z = ccall("w_value_free_w", spgid)
  z = ccall("w_value_free_w", orig_empty)
  z = ccall("w_value_free_w", art["gone"])
  solver.stream_proofs(nil, path) if path != nil
  pairs = plan["pairs"]
  partial = plan["partial"] == true
  ranked = plan["ranked"] == true
  if ranked
    solver.disable_walk
    solver.disable_inprocess
  focus = ranked && plan["inputs"] != nil
  seen = i64[focus ? nv+1 : 0]
  matched = i64[focus ? nv+1 : 0]
  localize = focus && nv > 65536 && mode != WASSAT_PROOF_WRAT
  first = i64[localize ? nv+1 : 0]
  ids = i64[localize ? nv+1 : 0]
  work = i64[3]
  if localize
    ci = nc
    while ci > 0
      ci -= 1
      v = lits[offs[ci]].abs
      first[v] = ci+1 if v != assertion.abs
  solver.enable_focused_only if focus || partial
  # A short parallel scout can discard most of a productive sweep before
  # the comparator is restored. For a long solve, give the equivalence
  # queries time to finish even when the portfolio has other workers.
  fast_coop = mode == WASSAT_PROOF_NONE && !wassat_sequential? && !long_search
  deadline = started + (fast_coop ? 1500 : 45000)
  deadline = started + 180000 if long_search
  # Keep a large sweep moving while the incremental queries are productive.
  # Reserve time for the final solve after restoring the comparator.
  deadline = started + 4200000 if ranked
  final_cap = fast_coop ? 10000 : 200000
  deadline = started + 1200000 if partial
  i = 0
  proved = 0
  profile = env("WASSAT_PROFILE") == "1"
  while i < pairs.size && clock_ms() < deadline
    x = pairs[i]; y = pairs[i+1]
    if focus
      vars = wassat_gm_priority(plan["inputs"],seen,matched,i+1,x,y)
    sign = 1
    local_proof = false
    while sign >= -1 && clock_ms() < deadline
      u = sign*x; v = sign*y
      unless local_proof
        cap = ranked && i+2 == pairs.size ? 400000 : 15000
        solver.promote_control_vars(vars) if focus
        # A zero partner denotes a unit candidate, checked once.
        # A spurious match gets a small budget and no special status.
        cap = 128 if partial
        r = solver.solve_assuming_budget(v == 0 ? [u] : [u,0-v],localize ? 96 : cap)
        if localize && r["status"] == 0
          lines = wassat_gm_local(f,first,ids,matched,u,v,2048,mode,work)
          if lines == nil && clock_ms() < deadline
            lines = wassat_gm_local(f,first,ids,matched,u,v,12288,mode,work)
          if lines == nil && clock_ms() < deadline
            lines = wassat_gm_local(f,first,ids,matched,u,v,0,mode,work,plan["inputs"])
          if lines != nil
            local_proof = true
            if path == nil
              lines.each -> (line)
                solver.log_drat_line(line)
            elsif !lines.empty?
              solver.log_drat_line(lines.join("\n"))
          elsif clock_ms() < deadline
            r = solver.solve_assuming_budget([u,0-v],cap)
        break unless local_proof || r["status"] == -1
      fact = v == 0 ? [0-u] : [0-u,v]
      solver.reset_query
      solver.log_clause(fact) if mode != WASSAT_PROOF_NONE
      solver.add_input_clause(fact)
      proved += 1
      break if v == 0
      sign -= 2
    if focus && sign < -1
      matched[x] = y
      matched[y.abs] = y > 0 ? x : 0-x
    i += 2
    if profile && ranked && i % 4096 == 0
      wassat_prof_note("gate_miter checked=[i / 2] directions=[proved] sweep_ms=[clock_ms() - started]")
  wassat_prof_note("gate_miter directions=[proved] candidates=[pairs.size / 2] sweep_ms=[clock_ms() - started]") if profile
  wassat_prof_note("gate_miter local=[work[0]] solved=[work[2]] conflicts=[work[1]]") if profile && localize
  wassat_gm_free4(seen,matched,first,ids)
  # The comparator assertion is an original unit. Restore it only after
  # the sweep so the two directions were established independently of it.
  solver.reset_query
  solver.add_input_clause([assertion])
  r = solver.solve_budget(final_cap)
  r["conflicts"] += work[1]
  z = ccall("w_value_free_w", work)
  if path != nil
    if r["status"] == -1
      solver.flush_proof_sinks
    else
      solver.abort_proof_sinks
    solver.close_proof_sinks
  solver.release_arenas
  r

# The formulas produced by polarity-aware gate encoders may omit
# implications. Simulate the full gates only to propose queries.
# Each lemma still requires a refutation on the original clauses.
-> wassat_gm_partial(f)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return nil if nv < 2 || nv > 300000 || nc < 2 || nc > nv*3
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return nil if lens[nc-1] != 1
  assertion = lits[offs[nc-1]]
  return nil unless assertion.abs == nv
  left = i32[nv+1]; right = i32[nv+1]; invert = i8[nv+1]
  prev = 0
  c = 0
  while c < nc-1
    at = offs[c]
    v = lits[at].abs
    return nil if v <= prev
    prev = v
    if lens[c] == 3
      a = -lits[at+1]
      b = -lits[at+2]
      invert[v] = 1 if lits[at] < 0
      c += 1
    else
      return nil unless lens[c] == 2 && lens[c+1] == 2 && lits[offs[c+1]] == lits[at]
      a = lits[at+1]; b = lits[offs[c+1]+1]
      invert[v] = 1 if lits[at] > 0
      c += 2
      if c < nc-1 && lens[c] == 3 && lits[offs[c]] == -lits[at]
        c += 1
    return nil if a.abs >= v || b.abs >= v
    left[v] = a; right[v] = b
  word = i64[nv+1]
  sig = i64[nv+1]
  # Complement a whole signature if the first simulation bit was
  # set, so opposite polarities hash to the same bucket.
  tail = i64[nv+1]
  rng = i64[1]; rng[0] = 7357
  j = 0
  while j < 64
    v = 1
    while v <= nv
      a = left[v]
      if a == 0
        z = wassat_xorshift32(rng) | (wassat_xorshift32(rng) << 32)
      else
        b = right[v]
        x = word[a.abs]; y = word[b.abs]
        x ^= -1 if a < 0
        y ^= -1 if b < 0
        z = x & y
        z ^= -1 if invert[v] != 0
      word[v] = z
      if j == 0
        tail[v] = -(z & 1)
      t = z ^ tail[v]
      sig[v] = ((sig[v] << 1) ^ (sig[v] >> 60)) ^ t
      v += 1
    j += 1
  pairs = []
  index = {}
  v = 1
  while v < nv
    hash = sig[v]
    if hash == 0
      pairs.push(tail[v] == 0 ? v : -v)
      pairs.push(0)
    elsif index.has_key?(hash)
      other = index[hash]
      pairs.push(v)
      pairs.push(tail[v] == tail[other] ? other : -other)
    else
      index[hash] = v
    v += 1
  # Spend the query budget only when many signals coincide.
  return nil if pairs.size < nv / 4
  { "assertion": assertion, "pairs": pairs, "ranked": true, "partial": true }

# Starting from an asserted negative output, resolve a reached -v
# against (v OR a OR b) and keep its two alternatives. Descending
# variable order makes this terminate even with shared subtrees.
# We need no converse gate implications or independence assumptions.
-> wassat_gm_cases(f)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return nil if nv < 2 || nv > 300000 || nc < 2 || nc > nv*3
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return nil if lens[nc-1] != 1 || lits[offs[nc-1]] != -nv
  # Full AND circuits go to the simulated equivalence sweep.
  return nil if nc == 3*(nv-lits[offs[0]].abs+1)+1
  source = i32[nv+1]
  c = 0
  last = 0
  while c < nc-1
    p = offs[c]
    return nil if lens[c] < 2 || lens[c] > 3 || lits[p].abs < last
    last = lits[p].abs
    if lens[c] == 3 && lits[p] > 0 && lits[p+1].abs < lits[p] && lits[p+2].abs < lits[p]
      source[lits[p]] = p+1
    c += 1
  reachable = i8[nv+1]; reachable[nv] = 1
  positive = i8[nv+1]
  v = nv
  while v > 0
    if reachable[v] != 0 && source[v] > 0
      reachable[v] = 0
      p = source[v]
      j = 0
      while j < 2
        x = lits[p+j]
        if x > 0
          positive[x] = 1
        else
          reachable[-x] = 1
        j += 1
    v -= 1
  pairs = []
  v = 1
  while v <= nv
    pairs.push(v) if positive[v] == 1
    pairs.push(-v) if reachable[v] == 1
    v += 1
  return nil if pairs.size < 8 || pairs.size > 2048
  pairs

# A branch is a possible failing output in the disjunction. Solve
# under its literal in the original formula. Only a failed assumption
# can justify adding a permanent unit. A final unconditioned solve
# checks the result even when not every branch has been settled.
-> wassat_case_loop(f,pairs,mode,path)
  solver = Wassat.from_flat(f["nvars"], wassat_raw_artifact(f,f["nvars"]), 0, mode)
  solver.stream_proofs(nil,path) if path != nil
  solver.disable_walk
  solver.disable_inprocess
  solver.enable_focused_only
  left = pairs.size
  start = clock_ms()
  # Start with cheap obligations. Retain their units and learned
  # clauses when increasing the conflict budget for harder cases.
  budget = 4000
  while budget <= 4000000 && left > 0 && clock_ms() < start+2000000
    i = 0
    while i < pairs.size && left > 0 && clock_ms() < start+2000000
      x = pairs[i]
      i += 1
      next if x == 0
      r = solver.solve_assuming_budget([x],budget)
      if r["status"] == 1
        if path != nil
          solver.abort_proof_sinks
          solver.close_proof_sinks
        solver.release_arenas
        return r
      if r["status"] == -1
        solver.reset_query
        solver.log_clause([0-x]) if mode == WASSAT_PROOF_DRAT
        solver.add_input_clause([0-x])
        left -= 1
        pairs[i-1] = 0
      if env("WASSAT_PROFILE") == "1" && ((i & 15) == 0 || pairs.size < 40 || i == pairs.size)
        wassat_prof_note("branches [i]/[pairs.size] left=[left] budget=[budget] conf=[r["conflicts"]] ms=[clock_ms()-start]")
    budget *= 10
  solver.reset_query
  r = solver.solve_budget(left == 0 ? 1000 : 200000)
  if path != nil
    if r["status"] == -1
      solver.flush_proof_sinks
    else
      solver.abort_proof_sinks
    solver.close_proof_sinks
  solver.release_arenas
  r

# Experimental case split for an unrolled, two-wide instruction buffer.
# The matcher only suggests a partition. No inferred signal or step count
# becomes a unit, and no branch can be skipped on the strength of a match.
use ./horn_projection

# Four ternaries for a selector with signed data and a positive control.
# Keep [control, then, else] at each MUX output. A partial definition is
# insufficient even for matching, as the branches would be ambiguous.
-> horn_rank_muxes(f,cone)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  mux = {}
  v = 1 ## i64
  while v < b.size
    i = a[v] ## i64
    if b[v]-i == 4 && cl[i] == 3 && cl[i+1] == 3 && cl[i+2] == 3 && cl[i+3] == 3
      p = cs[i] ## i64
      x = 0-ls[p] ## i64
      c = 0-ls[p+1] ## i64
      y = 0-ls[cs[i+2]] ## i64
      if c > 0 && c < v && x.abs < v && y.abs < v
        j = 0
        while j < 4
          k = cs[i+j] ## i64
          data = j < 2 ? x : y
          break if ls[k] != ((j & 1) == 0 ? 0-data : data)
          break if ls[k+1] != (j < 2 ? 0-c : c)
          break if ls[k+2] != ((j & 1) == 0 ? v : 0-v)
          j += 1
        mux[v] = [c,x,y] if j == 4
    v += 1
  mux

# Given v = x & y, return the other input y.
-> horn_rank_other(f,cone,v,x)
  return 0 if v <= 0
  i = cone["start"][v]
  stop = cone["end"][v]
  return 0 if stop-i != 3
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  return 0 if horn_and(ls,cs,cl,i,stop) != i+2 || ls[cs[i]+1] != 0-v
  return ls[cs[i+1]] if ls[cs[i]] == x
  return ls[cs[i]] if ls[cs[i+1]] == x
  0

# The second valid bit is held on a stall, set on single issue, and
# masked by the prediction on double issue. A redirect clears the bit.
-> horn_rank_cycles(f,cone)
  mux = horn_rank_muxes(f,cone)
  chain = {}
  best = []
  mux.keys.sort.each -> (v)
    hold = mux[v]
    one = mux[hold[2]]
    if one != nil && one[1] < 0
      two = mux[one[2]]
      if two != nil && two[2] > 0
        stall = hold[0]
        issue = horn_rank_other(f,cone,one[0],0-stall)
        alt = horn_rank_other(f,cone,two[0],0-stall)
        prior = horn_rank_other(f,cone,hold[1],one[1])
        pred = horn_rank_other(f,cone,two[1],one[1])
        if issue > 0 && alt == 0-issue && prior == two[2] && pred < 0
          path = chain[prior] == nil ? [] : chain[prior]
          return [] if path.size >= 64
          cycle = [stall,one[0],two[0],0-pred,0-one[1]]
          chain[v] = path + [cycle]
          best = chain[v] if chain[v].size > best.size
  best

# Look for another redirect, an OR of four causes suppressed by both
# preceding redirects. The final stages drain the buffer after fetch ends.
-> horn_rank_next(f,cone,left,right)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  v = right+1 ## i64
  while v < b.size
    i = a[v] ## i64
    if b[v]-i == 5 && horn_and(ls,cs,cl,i,b[v]) == i+4 && ls[cs[i]+1] == v
      j = i
      while j < i+4
        u = 0-ls[cs[j]] ## i64
        break if u <= 0 || u >= v
        k = a[u] ## i64
        break if k >= b[u] || horn_and(ls,cs,cl,k,b[u]) != b[u]-1 || ls[cs[k]+1] != 0-u
        found = 0
        while k+1 < b[u]
          found |= 1 if ls[cs[k]] == 0-left
          found |= 2 if ls[cs[k]] == 0-right
          k += 1
        break if found != 3
        j += 1
      return v if j == i+4
    v += 1
  0

-> horn_rank_pattern(f)
  return nil if f["flat_lits_bits"] == 32
  cone = horn_cone(f)
  return nil if cone == nil
  cycles = horn_rank_cycles(f,cone)
  return nil if cycles.size < 2
  redirects = []
  cycles.each -> (c) redirects.push(c[4])
  while redirects.size < cycles.size+4
    n = redirects.size
    v = horn_rank_next(f,cone,redirects[n-2],redirects[n-1])
    return nil if v == 0
    redirects.push(v)
  { "cycles": cycles, "redirects": redirects }

# Define the fresh pivot in both directions. Negative occurrences come
# first, so the positive definition has only tautological RAT resolvents.
-> horn_rank_and(net,inputs)
  v = net["n"]+1
  net["n"] = v
  row = [v]
  inputs.each -> (x)
    net["rows"].push([0-v,x])
    row.push(0-x)
  net["rows"].push(row)
  v

-> horn_rank_slots(pattern,n)
  cycles = pattern["cycles"]
  r = pattern["redirects"]
  net = { "n": n, "rows": [] }
  slots = []
  cycles.each_with_index -> (c,i)
    # The leading instruction needs three clear cycles. The trailing
    # one needs a fourth, and a stall there can defer it one more cycle.
    active = horn_rank_and(net,[0-r[i],0-r[i+1],0-r[i+2]])
    tail = 0-r[i+3]
    if i+1 < cycles.size
      late = horn_rank_and(net,[cycles[i+1][0],r[i+4]])
      tail = horn_rank_and(net,[tail,0-late])
    single = horn_rank_and(net,[c[1],tail])
    neither = horn_rank_and(net,[0-c[2],0-single])
    slots.push(horn_rank_and(net,[active,0-neither]))
    slots.push(horn_rank_and(net,[active,c[2],0-c[3],tail]))
  net["slots"] = slots
  net

-> horn_rank_counter(pattern,n)
  net = horn_rank_slots(pattern,n)
  slots = net["slots"]
  # Insertion sort with OR and AND comparators. After each insertion,
  # entry j is true if at least j+1 slots have survived.
  levels = [[]]
  slots.each -> (carry)
    row = []
    levels[levels.size-1].each -> (x)
      row.push(0-horn_rank_and(net,[0-x,0-carry]))
      carry = horn_rank_and(net,[x,carry])
    row.push(carry)
    levels.push(row)
  net["levels"] = levels
  net

# The first false threshold always has a true predecessor (except at
# zero). The last branch covers all-true. This covers even unsorted
# thresholds, so the interpretation of the gates is never trusted.
-> horn_rank_case(level,k)
  a = []
  a.push(level[k-1]) if k > 0
  a.push(0-level[k]) if k < level.size
  a

-> horn_rank_load(s,f,net,original,path)
  unless path == nil
    s.stream_proofs(nil,path)
    horn_log_sharing(s,f,original)
  s.load_flat(wassat_raw_artifact(f,net["n"]))
  net["rows"].each -> (row)
    s.log_clause(row) unless path == nil
    s.add_input_clause(row)
  s.disable_walk
  s.disable_inprocess
  s.disable_substitution
  s.enable_focused_only

-> horn_rank(orig,limit,path = nil)
  return nil if limit <= 0
  pattern = horn_rank_pattern(orig)
  return nil if pattern == nil
  f = horn_share(orig)
  return nil if f == nil
  net = horn_rank_counter(pattern,f["nvars"])
  return nil if net["n"] > WASSAT_MAX_VARIABLE_INDEX || f["flat_ncl"]+net["rows"].size > WASSAT_MAX_CLAUSE_INDEX
  mode = path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT
  s = Wassat.new(net["n"],[],mode,0,true)
  horn_rank_load(s,f,net,orig["nvars"],path)
  level = net["levels"][net["slots"].size]
  done = 0
  conflicts = 0
  result = nil
  k = 0
  while k <= level.size && conflicts < limit
    cap = (limit-conflicts) / (level.size+1-k)
    cap = 1 if cap < 1
    r = s.solve_assuming_budget(horn_rank_case(level,k),cap)
    conflicts = r["conflicts"]
    wassat_prof_note("rank [k]/[level.size] status=[r["status"]] conflicts=[conflicts]")
    if r["status"] > 0
      result = horn_original_model(orig,r["model"])
      break
    if r["status"] < 0
      if r["core"].empty?
        result = { "status": -1, "model": [] }
        break
      done += 1
    k += 1
  # Failed queries logged their negated cores. Together these propagate
  # the thresholds from left to right until the last core conflicts.
  if done == level.size+1
    s.log_clause([]) unless path == nil
    result = { "status": -1, "model": [] }
  unless path == nil
    s.flush_proof_sinks
    s.close_proof_sinks
  s.release_arenas
  result

# Retain the circuit through the kth comparison plus the final gate,
# unit and implications. Dropping the intervening definitions is a
# relaxation. Only a refutation transfers from this slice to the input.
-> horn_rank_slice(f,width,k,cone = nil)
  cone = horn_cone(f) if cone == nil
  return nil if cone == nil || k <= 0 || k > width
  top = cone["unit"]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  i = a[top] ## i64
  return nil if b[top]-i != width+1 || horn_and(ls,cs,cl,i,b[top]) != i+width
  return nil if ls[cs[i]+1] != top
  inputs = []
  while i < b[top]-1
    inputs.push(ls[cs[i]].abs)
    i += 1
  v = inputs.sort[k-1]
  return nil if v >= top || b[v] == 0
  [b[v],a[top]]

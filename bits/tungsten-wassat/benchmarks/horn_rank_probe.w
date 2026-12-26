# Local proof search under a count condition. Probe the agreement of
# data selectors first. They are heuristics, never input constraints.
use ./horn_rank
use ./horn_rank_fanout

# A new instruction bit defaults to a fresh input. Consecutive MUXes
# choose an earlier input on an address hit. Index by default variable.
-> horn_rank_chains(f,cone)
  b = cone["end"] ## i32[]
  mux = horn_rank_muxes(f,cone)
  chains = {}
  mux.keys.sort.each -> (v)
    u = v-1
    if b[u] == 0
      hits = {}
      while mux[u+1] != nil
        m = mux[u+1]
        break if m[2] != u || m[1] <= 0 || b[m[1]] != 0
        hits[m[1]] = m[0]
        u += 1
      chains[v-1] = [u,hits] unless hits.empty?
  chains

# At the first two comparisons one of the two initial addresses may
# be absent from each selector. Match the shared suffix and the prior
# default, then follow this data field across the remaining comparisons.
-> horn_rank_field(f,cone,width,k)
  return nil if width < 4 || k < 2
  chains = horn_rank_chains(f,cone)
  keys = chains.keys.sort
  field = []
  raw = []
  keys.each -> (v)
    hits = chains[v][1]
    if hits.size == width-1
      keys.each -> (u)
        next if u <= v
        more = chains[u][1]
        next if more.size != width || more[v] == nil
        union = hits.keys
        more.keys.each -> (x) union.push(x) if hits[x] == nil
        union = union.sort
        next if union.size != width+1 || union[width] != v
        field = [v,u]
        raw = union
        break
      break unless field.empty?
  return nil if field.empty?
  while field.size < k
    last = field[field.size-1]
    keys.each -> (x)
      if x > last && chains[x][1][last] != nil
        field.push(x)
        break
    return nil if field[field.size-1] == last
  inputs = []
  i = 0
  while i < width
    v = raw[i]
    inputs.push(chains[v] == nil ? v : chains[v][0])
    i += 1
  { "chains": chains, "raw": raw, "inputs": inputs, "field": field }

-> horn_rank_address_probes(net,field)
  rows = []
  slots = net["slots"]
  field["field"].each_with_index -> (v,i)
    hits = field["chains"][v][1]
    p = slots.size
    while p > i
      p -= 1
      addr = hits[field["raw"][p]]
      next if addr == nil || (i == 0 && (p & 1) == 1)
      rows.push(horn_rank_case(net["levels"][p],i) + [slots[p],0-addr])
  rows

# Descending combinations. A trailing slot alone is impossible for this
# circuit shape. Omission is safe even for a false match because the final
# queries below have no slot assumptions.
-> horn_rank_positions(width,k)
  work = [[]]
  while work.size > 0 && work[0].size < k
    more = []
    work.each -> (positions)
      p = positions.empty? ? width : positions[positions.size-1]
      forced = (p & 1) == 1
      while p >= k-positions.size
        p -= 1
        more.push(positions+[p]) if (p & 1) == 0 || positions.size+1 < k
        return [] if more.size > 4096
        break if forced
    work = more
  work

# When almost every slot survives, describe a path by the few slots
# absent from it. Try matching the address selectors in program order.
# For a hit on an earlier entry, both chains should choose the same
# original data input. A missing selector acts like a constant false.
-> horn_rank_path(rows,cube,field,i,p)
  chains = field["chains"]
  raw = field["raw"]
  ref = chains[field["field"][i]]
  impl = chains[raw[p]]
  addr = ref[1][raw[p]]
  rows.push(cube+[0-addr]) unless addr == nil
  j = 0
  while j < p
    x = ref[1][raw[j]]
    y = impl == nil ? nil : impl[1][raw[j]]
    if x == nil
      rows.push(cube+[y]) unless y == nil
    elsif y == nil
      rows.push(cube+[x])
    elsif x != y
      rows.push(cube+[x,0-y])
      rows.push(cube+[0-x,y])
    j += 1
  x = field["inputs"][p]
  y = ref[0]
  rows.push(cube+[x,0-y])
  rows.push(cube+[0-x,y])

-> horn_rank_dense(net,field,checks,k)
  slots = net["slots"]
  rows = []
  horn_rank_positions(slots.size,k).each -> (positions)
    cube = []
    slots.each_with_index -> (x,i)
      cube.push(0-x) unless positions.include?(i)
    if field != nil
      positions.reverse.each_with_index -> (p,i)
        horn_rank_path(rows,cube,field,i,p)
    unless cube.empty?
      checks.each -> (out) rows.push(cube+[0-out])
  rows

-> horn_rank_probes(net,field,checks,k)
  rows = field == nil ? [] : horn_rank_address_probes(net,field)
  slots = net["slots"]
  horn_rank_positions(slots.size,k).each -> (positions)
    cube = []
    slots.each_with_index -> (x,i)
      cube.push(positions.include?(i) ? x : 0-x)
    if field != nil
      x = field["inputs"][positions[0]]
      y = field["chains"][field["field"][k-1]][0]
      rows.push(cube+[x,0-y])
      rows.push(cube+[0-x,y])
    checks.each -> (out) rows.push(cube+[0-out])
  rows

# Confirm the final negative unit rules out each comparison group.
# A group is a conjunction, so proving its inputs under the same count
# condition suffices. Keep the original input order for scheduling.
-> horn_rank_checks(f,cone,range)
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  top = cone["unit"]
  return nil if b[top] >= f["flat_ncl"] || cl[b[top]] != 1 || ls[cs[b[top]]] != 0-top
  last = range[0]-1
  v = ls[cs[last]+cl[last]-1] ## i64
  return nil if v <= 0 || last < a[v]+2 || b[v] != last+1 || horn_and(ls,cs,cl,a[v],b[v]) != last
  i = a[top] ## i64
  while i < b[top]-1 && ls[cs[i]] != 0-v
    i += 1
  return nil if i == b[top]-1
  checks = []
  i = a[v]
  while i < last
    checks.push(ls[cs[i]])
    i += 1
  checks

# No count units and no final gate in the local solver. Keep all the
# trailing implications, including ones about later signals. Each row
# occurs in the exact query, up to rotation of the fresh AND clauses.
-> horn_rank_local(f,net,cut,tail)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  nc = cut+net["rows"].size+f["flat_ncl"]-tail
  size = cs[cut] ## i64
  net["rows"].each -> (row) size += row.size
  size += f["flat_nlits"]-cs[tail] if tail < f["flat_ncl"]
  oc = i64[nc]
  ol = i64[nc]
  out = i64[size]
  c = 0 ## i64
  t = 0 ## i64
  i = 0 ## i64
  while i < f["flat_ncl"]
    if i == cut
      net["rows"].each -> (row)
        oc[c] = t
        ol[c] = row.size
        j = 1
        while j < row.size
          out[t] = row[j]
          t += 1
          j += 1
        out[t] = row[0]
        t += 1
        c += 1
      i = tail
      break if i == f["flat_ncl"]
    oc[c] = t
    ol[c] = cl[i]
    j = 0
    while j < cl[i]
      out[t] = ls[cs[i]+j]
      t += 1
      j += 1
    c += 1
    i += 1
  { "nvars": net["n"], "flat_nlits": t, "flat_ncl": c, "flat_lits": out, "flat_offs": oc, "flat_lens": ol }

# Only the final queries count towards the proof. Each one leaves a
# clause over the count thresholds and the corresponding check. The
# exact query supplies the threshold units and forbids the whole group.
-> horn_rank_prove(orig,net,range,k,budget,path)
  cone = horn_cone(orig)
  checks = horn_rank_checks(orig,cone,range)
  return false if checks == nil
  width = net["slots"].size
  field = horn_rank_field(orig,cone,width,k)
  dense = width <= 24 && width-k <= 2
  rows = dense ? horn_rank_dense(net,field,checks,k) : horn_rank_probes(net,field,checks,k)
  required = []
  condition = horn_rank_case(net["levels"][width],k)
  group = dense ? [] : condition
  checks.each -> (out)
    required.push(rows.size)
    rows.push(group+[0-out])
  tail = cone["end"][cone["unit"]]+1
  f = horn_share(horn_rank_local(orig,net,range[0],tail))
  return false if f == nil
  horn_rank_run(f,net["n"],dense ? condition : [],rows,required,k,budget,path)

# In an exact-count search the local roots are the threshold units.
# In a path search the common definitions were already written by the
# caller. It will guard every addition with the conjunction of roots.
-> horn_rank_run(f,original,roots,rows,required,k,budget,path,work = nil,warm = [],endings = nil)
  mode = path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT
  s = Wassat.new(f["nvars"],[],mode,0,true)
  s.stream_proofs(nil,path) unless path == nil
  horn_log_sharing(s,f,original) unless original == nil
  if work == nil
    s.load_flat(wassat_raw_artifact(f,f["nvars"]))
    roots.each -> (x) s.add_input_clause([x])
  elsif !horn_rank_prepare(s,f,work,roots,rows)
    s.log_clause([])
    s.flush_proof_sinks
    s.release_arenas
    wassat_prof_note("rank step=[k] root contradiction conflicts=0")
    return true
  s.disable_walk
  s.disable_inprocess
  s.enable_focused_only
  s.disable_substitution
  hits = 0
  closed = true
  terminal = false
  conflicts = 0
  rows.each_with_index -> (query,i)
    if work != nil && warm.include?(i)
      # The address and operand probes may have established new units.
      # A contradiction here ends the path with the empty clause below.
      break unless horn_rank_sweep(s,s,work["signals"])
    r = s.solve_assuming_budget(query,budget)
    conflicts = r["conflicts"]
    if r["status"] < 0
      hits += 1
      if r["core"].empty?
        terminal = true
        break
      if !roots.empty? && r["core"].size == 1
        # The failed query has already logged this unit. Propagate it
        # at the root so later paths can use it without re-assuming it.
        s.reset_query
        x = 0-r["core"][0]
        s.add_input_clause([x]) if s.value(x) == 0
    elsif required.include?(i)
      closed = false
      break
    wassat_prof_note("rank query=[i+1]/[rows.size] proved=[hits] conflicts=[conflicts]") if (i & 31) == 31
  # All check inputs now hold under the condition. The original top
  # gate and its negative unit (absent locally) contradict that group.
  if closed && !terminal
    # Each failed comparison rules out its condition. For a grouped
    # search the three blocking clauses force a, then both b and -b.
    if endings != nil && endings.size > 1
      endings.each -> (guard) s.log_clause(guard.map -> (x) 0-x)
    s.log_clause([])
  s.flush_proof_sinks
  s.close_proof_sinks
  s.release_arenas
  wassat_prof_note("rank step=[k] probes=[rows.size-required.size] checks=[required.size] proved=[hits] conflicts=[conflicts]")
  closed

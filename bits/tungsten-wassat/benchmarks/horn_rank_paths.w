# Fix surviving slots at level zero and guard each private RUP proof
# by its pattern. Cover either one exact count or the original input.
use ../lib/wassat
use ./horn_rank_probe

# Match a conditional branch from the two instruction selectors and a
# result selector. The unconditional jump and the conditional test feed
# a single OR. Keep the opcode conditions in the circuit's input order.
-> horn_rank_branches(f,cone,field)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  chains = field["chains"]
  by_opcode = {}
  chains.keys.sort.each -> (v)
    w = chains[v][0]
    next if w+2 >= b.size
    i = a[w+1]
    next if b[w+1]-i != 4 || horn_and(ls,cs,cl,i,b[w+1]) != i+3
    next if ls[cs[i]+1] != 0-w-1 || ls[cs[i+2]] != w
    y = ls[cs[i]]
    x = 0-ls[cs[i+1]]
    next if x <= 0 || y <= x || y+1 >= v
    next if chains[x+1] == nil || chains[x+1][0] != y
    next if horn_rank_other(f,cone,y+1,x) != 0-y
    j = a[w+2]
    next if b[w+2]-j != 3 || horn_and(ls,cs,cl,j,b[w+2]) != j+2
    next if ls[cs[j]+1] != w+2 || ls[cs[j]] != 0-y-1 || ls[cs[j+1]] != 0-w-1
    by_opcode[x] = [chains[v][1],y,0-x,w+2]
  branches = []
  field["field"].each -> (v) branches.push(by_opcode[chains[v][0]])
  branches

# Try each possible arrival cycle for a result. A stall can defer
# the next issue by one cycle. If that cycle itself has a surviving
# slot, skip the stall probe. During drain there are no more stalls.
-> horn_rank_arrivals(cycles,positions,starts,delay)
  turns = []
  starts.each -> (start)
    n = start[0]+1
    t = start[0]+delay
    cube = start[1]
    if n < cycles.size
      stall = cycles[n][0]
      turns.push([t,cube+[0-stall]])
      turns.push([t+1,cube+[stall]]) unless positions.include?(2*n)
    else
      turns.push([t,cube])
  turns

# A leading instruction takes one issue opportunity. A trailing one
# (including the sole instruction of a single issue) needs a second.
# When just one survives, try both explanations under the issue bit.
-> horn_rank_turns(cycles,positions,p)
  i = p >> 1
  dual = cycles[i][2]
  if (p & 1) == 1
    starts = []
    late = []
  elsif positions.include?(p+1)
    return horn_rank_arrivals(cycles,positions,[[i,[]]],0)
  else
    starts = [[i,[dual]]]
    late = [0-dual]
  trailing = horn_rank_arrivals(cycles,positions,[[i,late]],1)
  horn_rank_arrivals(cycles,positions,starts+trailing,0)

# The register and memory comparisons are disjunctions of matches.
# For a two-input term, try proving the comparison under its first
# input (the implementation selector). These probes may fail. Always
# ask the unpartitioned question afterwards, even if every probe passed.
-> horn_rank_terms(rows,f,cone,output,cube,backwards,mux = nil)
  return if output <= 0
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  l = cone["start"][output]
  r = cone["end"][output]
  return if r-l <= 5 || horn_and(ls,cs,cl,l,r) != r-1 || ls[cs[l]+1] != output
  controls = []
  i = l
  while i < r-1
    j = backwards ? r-2-(i-l) : i
    v = 0-ls[cs[j]]
    if v > 0
      a = cone["start"][v]
      b = cone["end"][v]
      if b-a == 3 && horn_and(ls,cs,cl,a,b) == b-1 && ls[cs[a]+1] == 0-v
        x = ls[cs[a]]
        rows.push([0-output,x]+cube)
        # The implementation selects the most recent write first.
        # Several terms can share the same tail of older writes.
        if mux != nil
          while x > 0 && mux[x] != nil
            select = mux[x]
            controls.push(select[0]) unless controls.include?(select[0])
            x = select[2]
    i += 1
  # Try each distinct write control under exactly the same conditions.
  # The caller must still prove the comparison without any such control.
  unless controls.empty?
    controls.sort.reverse.each -> (w) rows.push([0-output,w]+cube)

# Ask for the last two operand matches only under the opcode that
# uses them. Each probe retains its timing assumptions. A SAT or
# inconclusive probe leaves the final checks unchanged.
-> horn_rank_operands(rows,f,cone,branch,inputs,turns,terms = false,mux = nil)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  turns.each -> (turn)
    next if turn[0] >= inputs.size
    hit = branch[0][inputs[turn[0]]]
    next if hit == nil
    a = cone["start"][hit]
    b = cone["end"][hit]
    cube = [branch[1],branch[2]]+turn[1]
    if b-a >= 3 && horn_and(ls,cs,cl,a,b) == b-1
      i = b-3
      while i < b-1
        x = ls[cs[i]]
        horn_rank_terms(rows,f,cone,x,cube,true,mux) if terms
        rows.push([0-x]+cube)
        i += 1
    rows.push([0-hit]+cube)

# Decode a signed AND. For an OR of products ask for the negative
# output and negate each returned input to recover its product.
-> horn_rank_factors(f,cone,x)
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  v = x.abs
  return [] if v == 0 || v >= a.size || b[v]-a[v] < 3
  i = a[v] ## i64
  return [] unless horn_and(ls,cs,cl,i,b[v]) == b[v]-1 && ls[cs[i]+1] == 0-x
  inputs = []
  while i < b[v]-1
    inputs.push(ls[cs[i]])
    i += 1
  inputs

# Earlier alternatives in a data selector exclude later ones. The last
# term has the form
#   !a1 ... !am  function operand argument  !b1 ... !bn
# Each earlier term can contain the three inputs of an a and the three
# inputs of a b. Match these triples within that same term. This only
# suggests two implications to try, never an equality to assume.
-> horn_rank_triples(f,cone,tail)
  hits = {}
  tail.each -> (x)
    next if x >= 0
    inputs = horn_rank_factors(f,cone,0-x)
    hits[inputs.join(",")] = 0-x if inputs.size == 3
  hits

-> horn_rank_write_pairs(f,cone,terms,last,j)
  left = horn_rank_triples(f,cone,last[0...j])
  right = horn_rank_triples(f,cone,last[j+3...last.size])
  pairs = []
  terms.each -> (x)
    part = horn_rank_factors(f,cone,0-x)
    a = nil
    b = nil
    i = 0
    while i+2 < part.size
      key = part[i...i+3].join(",")
      a = left[key] if left[key] != nil
      b = right[key] if right[key] != nil
      i += 1
    pairs.push([a,b]) if a != nil && b != nil
  pairs

# Align a memory comparison with a branch comparison by the function
# and first operand. The last data term must repeat the function and
# second operand. Use gate identity, independent of lane numbering.
-> horn_rank_write(f,cone,hit,match)
  branch = horn_rank_factors(f,cone,hit)
  return nil unless branch.size == 3 && match.size >= 4
  return nil unless match[0] == branch[0] && match[1] == branch[1]
  return nil if match[0] <= 0 || branch[2] <= 0 || match[2] <= 0 || match[3] <= 0
  terms = horn_rank_factors(f,cone,0-match[3])
  return nil if terms.empty? || terms.last >= 0
  last = horn_rank_factors(f,cone,0-terms.last)
  j = 0
  while j < last.size && last[j] < 0
    j += 1
  return nil if j+2 >= last.size || last[j] != branch[0] || last[j+1] != branch[2] || last[j+2] <= 0
  pairs = horn_rank_write_pairs(f,cone,terms,last,j)
  [match[2],branch[2],last[j+2],match[3],pairs]

-> horn_rank_writes(f,cone,branches,mux)
  groups = horn_rank_factors(f,cone,0-cone["unit"]).map -> (x) x.abs
  table = {}
  groups.sort.each_with_index -> (v,i)
    break if i >= branches.size
    # The first two addresses have incomplete selectors.
    next if i < 2 || branches[i] == nil
    checks = horn_rank_factors(f,cone,v)
    next if checks.size != 3 || checks[2] <= 0
    horn_rank_factors(f,cone,0-checks[2]).each -> (x)
      next if x >= 0
      term = horn_rank_factors(f,cone,0-x)
      next if term.empty? || mux[term.last] == nil
      match = horn_rank_factors(f,cone,mux[term.last][1])
      next if match.size < 4 || match[0] <= 0
      branches[i][0].values.each -> (hit)
        row = horn_rank_write(f,cone,hit,match)
        table[hit] = row unless row == nil
  table

# With one survivor per cycle, each instruction might have taken either
# lane. Try the more expensive component matches after three such cycles
# in a row. The surviving slots are in descending order, so a gap of two
# between leading slots rules out a surviving trailing slot between them.
-> horn_rank_single_tail(positions)
  positions.size >= 3 && (positions[0] & 1) == 0 &&
    positions[1] == positions[0]-2 && positions[2] == positions[0]-4

# Keep the same probe order for earlier writes across all endings of a
# group. The last cycle can complete or interrupt a run of single issues.
# Only the probe selection is shared. Each comparison keeps its condition.
-> horn_rank_components(mode,variants)
  return false unless mode == "grouped" || mode == "components"
  variants.each -> (chosen)
    return true if horn_rank_single_tail(chosen)
  false

-> horn_rank_write_probes(rows,f,cone,branch,inputs,turns,mux,table,cycles,p,components = false)
  h = p >> 1
  turns.each -> (turn)
    next if turn[0] >= inputs.size
    hit = branch[0][inputs[turn[0]]]
    next if hit == nil || table[hit] == nil
    write = table[hit]
    guard = turn[1]
    # A trailing instruction can move to the other lane if the next
    # issue is double. Keep this probe on the original lane.
    if (p & 1) == 1 || guard.include?(0-cycles[h][2])
      c = h+1
      c += 1 if c < cycles.size && guard.include?(cycles[c][0])
      guard = guard+[0-cycles[c][2]] if c < cycles.size
    horn_rank_terms(rows,f,cone,write[0],guard,false,mux)
    rows.push([0-write[0]]+guard)
    horn_rank_terms(rows,f,cone,write[1],guard,true,mux)
    rows.push([0-write[1]]+guard)
    rows.push([0-write[2]]+guard)
    write[4].each -> (pair)
      if components
        left = horn_rank_factors(f,cone,pair[0])
        right = horn_rank_factors(f,cone,pair[1])
        left.each_with_index -> (x,j)
          rows.push([x,0-right[j]]+guard)
          rows.push([0-x,right[j]]+guard)
      rows.push([pair[0],0-pair[1]]+guard)
      rows.push([0-pair[0],pair[1]]+guard)
    rows.push([0-write[3]]+guard)

-> horn_rank_path_queries(orig,cone,field,branches,cycles,positions,terms,mux = nil,writes = nil,components = false)
  rows = []
  return rows if field == nil
  inputs = branches[0] == nil ? [] : branches[0][0].keys.sort
  positions.reverse.each_with_index -> (p,i)
    horn_rank_path(rows,[],field,i,p)
    if branches[i] != nil
      turns = horn_rank_turns(cycles,positions,p)
      horn_rank_operands(rows,orig,cone,branches[i],inputs,turns,terms,mux)
      # If both slots survive, try ruling out a redirect by the first.
      if (p & 1) == 0 && positions.include?(p+1)
        rows.push([branches[i][3]])
      unless writes == nil
        horn_rank_write_probes(rows,orig,cone,branches[i],inputs,turns,mux,writes,cycles,p,components)
  rows

# Under z, every slot unit used locally is available by propagation.
# Prefix every addition with -z, including the final empty clause. Local
# deletions can be dropped because the entire suffix is RUP.
-> horn_rank_lift(writer,src,z)
  data = read_file_bytes(src) ## u8[]
  raise "missing path proof" if data == nil || data.size < 2
  prefix = "-[z] "
  head = u8[prefix.size]
  j = 0
  while j < prefix.size
    head[j] = prefix.byte_at(j)
    j += 1
  out = u8[1048576]
  pos = 0 ## i64
  i = 0 ## i64
  last = 0 ## i64
  while i < data.size
    if data[i] == 100
      while i < data.size && data[i] != 10
        i += 1
      i += 1
      next
    last = i
    if pos+head.size >= out.size
      writer.write_proof_handle_bytes(false,out,pos)
      pos = 0
    j = 0
    while j < head.size
      out[pos] = head[j]
      pos += 1
      j += 1
    while i < data.size
      if pos == out.size
        writer.write_proof_handle_bytes(false,out,pos)
        pos = 0
      out[pos] = data[i]
      pos += 1
      i += 1
      break if data[i-1] == 10
  raise "incomplete path proof" unless last+2 == data.size && data[last] == 48 && data[last+1] == 10
  writer.write_proof_handle_bytes(false,out,pos) if pos > 0
  released = ccall("w_value_free_w",data)

# Resolve away one slot per pass. With both children excluded, the
# parent forces opposite values of that slot. When only one child was
# enumerated, the slot definitions must supply the other implication.
# Verify each step by propagation, all the way to the empty prefix.
-> horn_slot_cover(writer,net,cubes)
  return false if net["slots"].empty?
  s = Wassat.new(net["n"],[],WASSAT_PROOF_NONE,0,true)
  begin
    net["rows"].each -> (row) s.add_input_clause(row)
    frontier = cubes
    width = net["slots"].size
    stats = i64[4]
    while !frontier.empty?
      parents = []
      seen = {}
      frontier.each -> (cube)
        return false if cube.size != width
        if width < net["slots"].size && s.propagation_snapshot(cube,nil,stats) >= 0
          return false
        block = cube.map -> (x) 0-x
        writer.log_clause(block)
        return true if width == 0
        s.add_input_clause(block)
        parent = cube[0...width-1]
        key = parent.join(",")
        unless seen[key]
          parents.push(parent)
          seen[key] = true
      frontier = parents
      width -= 1
  ensure
    s.release_arenas
  false

# Only the conditional tool may assume a count. For the original input
# use the slot definitions and proved exclusions alone.
-> horn_rank_cover(writer,net,k,cubes,budget)
  writer.log_drat_line("c wassat cover")
  return horn_slot_cover(writer,net,cubes) if k == nil
  net["rows"].each -> (row) writer.add_input_clause(row)
  horn_rank_case(net["levels"][net["slots"].size],k).each -> (x) writer.add_input_clause([x])
  cubes.each -> (cube)
    block = cube.map -> (x) 0-x
    writer.log_clause(block)
    writer.add_input_clause(block)
  writer.disable_walk
  writer.disable_inprocess
  writer.disable_substitution
  writer.enable_focused_only
  writer.solve_budget(budget)["status"] < 0

# Share gates once across all reference states. Discard later comparisons
# locally, then walk backwards through the fresh pair definitions to keep
# just those used by the retained gates. This only drops clauses. Every
# local literal keeps the same number as in the common proof.
-> horn_rank_prefix(f,original,slot_limit,last,suffix)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  nc = f["flat_ncl"] ## i64
  n = f["nvars"] ## i64
  live = i8[n+1]
  keep = i8[nc]
  count = 0 ## i64
  size = 0 ## i64
  i = nc
  while i > 0
    i -= 1
    if i < nc-suffix && cl[i] > 0
      end = cs[i]+cl[i]-1 ## i64
      v = ls[end].abs ## i64
      next if v > last && v <= original
      next if v > slot_limit && live[v] == 0
      j = cs[i] ## i64
      while j < end
        live[ls[j].abs] = 1
        j += 1
    keep[i] = 1
    size += cl[i]
    count += 1
  out = i64[size]
  oc = i64[count]
  ol = i64[count]
  i = 0
  c = 0 ## i64
  t = 0 ## i64
  while i < nc
    if keep[i] != 0
      oc[c] = t
      ol[c] = cl[i]
      j = cs[i]
      end = j+cl[i]
      while j < end
        out[t] = ls[j]
        t += 1
        j += 1
      c += 1
    i += 1
  { "nvars": n, "flat_lits": out, "flat_nlits": t, "flat_offs": oc, "flat_lens": ol, "flat_ncl": c }

# Leave the last issue cycle undecided. If the leader is absent, require
# the same checks regardless of the trailing bit. If present, split on
# the trailing bit. This covers both bits without trusting any decoding.
-> horn_slot_endings(slots)
  n = slots.size
  a = slots[n-2]
  b = slots[n-1]
  [[0-a],[a,0-b],[a,b]]

# Run a probe once without a condition only when it starts all three
# searches. A failed proof attempt is harmless here. The state checks
# themselves always retain the condition of their comparison.
-> horn_rank_common(probes)
  n = probes[0].size
  probes.each -> (rows)
    i = 0
    while i < n && i < rows.size && rows[i] == probes[0][i]
      i += 1
    n = i
  n

-> horn_rank_batch(orig,cone,pattern,f,batches,cubes,writer,budget,path,input,mode,endings)
  batch = batches[0]
  k = batch["count"]
  choices = batch["choices"]
  grouped = mode == "grouped"
  terms = mode != "paths"
  probe_writes = mode == "writes" || mode == "components" || grouped
  sweep = mode == "fanout" || probe_writes
  mux = mode == "selectors" || sweep ? horn_rank_muxes(orig,cone) : nil
  width = 2*pattern["cycles"].size
  tables = []
  batches.each -> (part)
    field = horn_rank_field(orig,cone,width,part["count"])
    branches = field == nil ? [] : horn_rank_branches(orig,cone,field)
    writes = probe_writes ? horn_rank_writes(orig,cone,branches,mux) : nil
    tables.push([field,branches,writes])
  suffix = orig["flat_ncl"]-cone["end"][cone["unit"]]-1
  work = sweep ? horn_rank_workspace(f,suffix,grouped) : nil
  choices.each_with_index -> (positions,i)
    variants = [positions]
    if grouped
      variants.push([width-2]+positions)
      variants.push([width-1,width-2]+positions)
    components = horn_rank_components(mode,variants)
    probes = []
    variants.each_with_index -> (chosen,j)
      table = tables[j]
      probes.push(horn_rank_path_queries(orig,cone,table[0],table[1],pattern["cycles"],chosen,terms,mux,table[2],components))
    common = grouped ? horn_rank_common(probes) : probes[0].size
    rows = grouped ? probes[0][0...common] : probes[0]
    warm = []
    required = []
    batches.each_with_index -> (part,j)
      condition = endings[j]
      if grouped
        probes[j][common...probes[j].size].each -> (q) rows.push(condition+q)
      warm.push(rows.size) unless rows.empty?
      part["checks"].each -> (x)
        horn_rank_terms(rows,orig,cone,x,condition,false,mux) if terms
        required.push(rows.size)
        rows.push(condition+[0-x])
    wassat_prof_note("rank count=[k] path=[i+1]/[choices.size]")
    idx = batch["offset"]+i
    tmp = wassat_reserve_output(path,input,"private proof")
    begin
      return false unless horn_rank_run(f,nil,cubes[idx],rows,required,k,budget,tmp,work,warm,endings)
      horn_rank_lift(writer,tmp,f["nvars"]+idx+1) unless tmp == nil
    ensure
      wassat_discard_output(tmp,path)
  true

# Count zero has no reference state of its own. Try the first comparison
# for that pattern too. The choice is a heuristic: every check is required.
-> horn_rank_plan(orig,cone,slots,range,k,width)
  batches = []
  cubes = []
  first = k == nil ? 0 : k
  last = k == nil ? width : k
  count = first
  while count <= last
    r = k == nil ? horn_rank_slice(orig,width,count == 0 ? 1 : count,cone) : range
    return nil if r == nil
    checks = horn_rank_checks(orig,cone,r)
    return nil if checks == nil
    choices = []
    if count <= slots.size
      choices = horn_rank_positions(slots.size,count)
      return nil if choices.empty?
    end = r[0]-1
    v = orig["flat_lits"][orig["flat_offs"][end]+orig["flat_lens"][end]-1]
    batches.push({ "count": count, "choices": choices, "checks": checks,
                   "offset": cubes.size, "cut": r[0], "output": v })
    choices.each -> (positions)
      cube = []
      slots.each_with_index -> (x,i) cube.push(positions.include?(i) ? x : 0-x)
      cubes.push(cube)
    count += 1
  { "batches": batches, "cubes": cubes }

-> horn_rank_paths(orig,pattern,net,range,k,budget,path,input,mode)
  cone = horn_cone(orig)
  return false if cone == nil
  slots = net["slots"]
  grouped = mode == "grouped"
  return false if grouped && (k != nil || slots.size < 4)
  fixed = grouped ? slots[0...slots.size-2] : slots
  endings = grouped ? horn_slot_endings(slots) : [[]]
  plan = horn_rank_plan(orig,cone,fixed,range,k,slots.size)
  return false if plan == nil
  batches = plan["batches"]
  cubes = plan["cubes"]
  tail = cone["end"][cone["unit"]]+1
  f = horn_share(horn_rank_local(orig,net,batches.last["cut"],tail))
  return false if f == nil || f["nvars"]+cubes.size > WASSAT_MAX_VARIABLE_INDEX
  writer = Wassat.new(net["n"],[],path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT)
  closed = false
  begin
    unless path == nil
      writer.stream_proofs(nil,path)
      basis = mode != "paths" && mode != "terms"
      writer.log_drat_line("c wassat basis") if basis
      # The unrestricted input has no slot definitions. Introduce them
      # in dependency order before any shared gate can use them.
      if k == nil
        net["rows"].each -> (row) writer.log_clause(row)
      horn_log_sharing(writer,f,net["n"],basis)
      if basis
        batches.each -> (batch) writer.log_clause([0-batch["output"]])
        unless k == nil
          horn_rank_case(net["levels"][slots.size],k).each -> (x) writer.log_clause([x])
      guards = { "n": f["nvars"], "rows": [] }
      cubes.each -> (cube) horn_rank_and(guards,cube)
      guards["rows"].each -> (row) writer.log_clause(row)
      writer.log_drat_line("c wassat paths")
    batches.each_with_index -> (batch,i)
      break if batch["choices"].empty?
      parts = batches[i...i+endings.size]
      local = f
      if parts.last["cut"] < batches.last["cut"]
        local = horn_rank_prefix(f,orig["nvars"],net["n"],parts.last["output"],orig["flat_ncl"]-tail)
      return false unless horn_rank_batch(orig,cone,pattern,local,parts,cubes,writer,budget,path,input,mode,endings)
    cover = grouped ? { "slots": fixed, "n": net["n"], "rows": net["rows"] } : net
    closed = horn_rank_cover(writer,cover,k,cubes,budget)
    writer.flush_proof_sinks
  ensure
    writer.release_arenas
  closed

-> horn_slots(orig,budget,path,input,grouped = false)
  pattern = horn_rank_pattern(orig)
  return nil if pattern == nil
  net = horn_rank_slots(pattern,orig["nvars"])
  return nil if net["n"] > WASSAT_MAX_VARIABLE_INDEX
  mode = grouped ? "grouped" : "components"
  return nil unless horn_rank_paths(orig,pattern,net,nil,nil,budget,path,input,mode)
  { "status": -1, "model": [] }

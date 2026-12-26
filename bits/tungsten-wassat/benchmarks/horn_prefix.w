# Probe the common prerequisites of several gates with one query. Keep
# the solver for these queries independent of the final search.
use ./horn_projection

# Choose the lower median input of the gate driving the unit to end a
# smaller circuit. This is only a size heuristic. The prefix need not
# determine the final output or even contain all its own dependencies.
-> horn_prefix_cut(f,cone)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  v = cone["unit"] ## i64
  return 0 if b[v] == 0
  i = a[v] ## i64
  stop = horn_and(ls,cs,cl,i,b[v])
  return 0 if stop == 0 || stop+1 != b[v]
  inputs = []
  while i < stop
    inputs.push(ls[cs[i]].abs)
    i += 1
  cut = inputs.sort[(inputs.size-1) >> 1]
  return 0 if cut >= v || b[cut] == 0
  cut

# Each retained input x must have an original binary (x OR -v).
# Sorting signed literals gives the same key for permuted conjunctions.
-> horn_prefix_groups(f,cone,cut,candidates)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  groups = {}
  candidates.each -> (v)
    i = a[v] ## i64
    if i < b[v] && cl[i] == 2 && ls[cs[i]+1] == 0-v
      stop = horn_and(ls,cs,cl,i,b[v])
      if stop != 0 && stop+1 == b[v]
        inputs = []
        while i < stop
          x = ls[cs[i]] ## i64
          inputs.push(x) if x.abs <= cut
          i += 1
        if inputs.size >= 2
          guards = inputs.sort
          key = guards.join(",")
          groups[key] = [guards,[]] if groups[key] == nil
          groups[key][1].push(v)
  # Larger groups first. Preserve the input order at equal sizes.
  buckets = {}
  groups.keys.each -> (key)
    group = groups[key]
    k = group[1].size
    buckets[k] = [] if buckets[k] == nil
    buckets[k].push(group)
  ordered = []
  buckets.keys.sort.reverse.each -> (k)
    buckets[k].each -> (g) ordered.push(g)
  ordered

-> horn_prefix_probes(orig,cone,cut,groups,limit,path = nil)
  last = cone["end"][cut]
  n = orig["nvars"]
  prefix = { "nvars": n, "flat_ncl": last, "flat_nlits": orig["flat_offs"][last],
             "flat_lits": orig["flat_lits"], "flat_offs": orig["flat_offs"], "flat_lens": orig["flat_lens"] }
  f = horn_share(prefix)
  return nil if f == nil
  mode = path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT
  s = Wassat.new(f["nvars"],[],mode,0,true)
  unless path == nil
    s.stream_proofs(nil,path)
    horn_log_sharing(s,f,n)
  s.load_flat(wassat_raw_artifact(f,f["nvars"]))
  s.disable_walk
  s.disable_inprocess
  s.disable_substitution
  s.enable_focused_only
  blocked = []
  cores = {}
  conflicts = 0
  count = 0
  closed = false
  while count < groups.size && conflicts < limit
    group = groups[count]
    count += 1
    cap = group[1].size > 1 ? 500 : 15
    left = limit-conflicts
    r = s.solve_assuming_budget(group[0],left < cap ? left : cap)
    conflicts = r["conflicts"]
    # SAT on this subset says nothing about the complete instance.
    if r["status"] == -1
      if r["core"].empty?
        closed = true
        break
      # Only original literals were assumed. The two solvers can use
      # different numbers for their fresh variables. A failed core is
      # valid in both, even when it also excludes untested gates.
      clause = []
      r["core"].each -> (x) clause.push(0-x)
      cores[clause.sort.join(",")] = clause
      # Wassat logged the negated core. The original binary clauses
      # propagate its assumptions from each output, making -v RUP.
      group[1].each -> (v)
        blocked.push(v)
        s.log_clause([0-v]) unless path == nil
  unless path == nil
    s.flush_proof_sinks
    s.close_proof_sinks
  s.release_arenas
  wassat_prof_note("prefix cut=[cut] groups=[groups.size] queries=[count] blocked=[blocked.size] cores=[cores.size] conflicts=[conflicts]")
  { "blocked": blocked, "closed": closed, "cores": cores, "conflicts": conflicts }

-> horn_prepare_prefix(orig,limit,path = nil)
  state = horn_prepare(orig,limit)
  return nil if state == nil
  cone = state["cone"]
  cut = horn_prefix_cut(orig,cone)
  return state if cut == 0
  candidates = horn_candidates(orig,cone,state["h"],256,cut)
  groups = horn_prefix_groups(orig,cone,cut,candidates)
  info = horn_prefix_probes(orig,cone,cut,groups,limit,path)
  return state if info == nil
  return { "status": -1, "model": [] } if info["closed"]
  state["limit"] -= info["conflicts"]
  state["blocked"] = info["blocked"]
  state["cores"] = info["cores"]
  state

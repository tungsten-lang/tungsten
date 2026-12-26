# Use the gate order of horn_share. In a binary gate clause the first
# literal is an input. Count its fan-out across both signs once per count.
-> horn_rank_fanout(f)
  n = f["nvars"] ## i64
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  nc = f["flat_ncl"] ## i64
  count = i32[n+1]
  i = 0 ## i64
  while i < nc
    if cl[i] == 2
      v = ls[cs[i]] ## i64
      count[v.abs] += 1
    i += 1
  signals = []
  i = 1
  while i <= n
    signals.push(i) if count[i] >= 10
    i += 1
  signals

# Trial restores the root trail. Commit a unit only after a propagation
# conflict, and record it before using it in any subsequent trial. As with
# the rest of the local proof, the path guard will scope every addition.
# False means that propagation at the root itself found a contradiction.
-> horn_rank_sweep(s,writer,signals)
  s.reset_query
  return false if !s.ok || s.propagate >= 0
  signals.each -> (v)
    next if s.value(v) != 0
    if s.trial(v) < 0
      unit = [0-v]
    elsif s.trial(0-v) < 0
      unit = [v]
    else
      next
    writer.log_clause(unit)
    s.add_input_clause(unit)
    return false if s.propagate >= 0
  true

# Reuse the output arrays across patterns. load_flat copies their live
# prefix into the private solver before the next pattern can overwrite it.
-> horn_rank_workspace(f,suffix,trim_units = false)
  n = f["nvars"]
  nc = f["flat_ncl"]
  { "nvars": n, "cut": nc-suffix, "signals": horn_rank_fanout(f), "trim_units": trim_units,
    "flat_lits": i64[f["flat_nlits"]+n], "flat_offs": i64[nc+n], "flat_lens": i64[nc+n] }

# Simplify with the root trail and keep the signed fan-in of every query.
# In the gate prefix the last literal is the output. A query assuming x
# needs the clauses that conclude -x. To use such a clause we in turn
# need negations of its other literals. Keep all the trailing rules and
# any unsatisfied clause whose output has already been assigned.
#
# The dependency walk is only a filter. Every retained clause is an
# original clause shortened by propagated literals. Removing too much
# can leave a required query open, never justify a new refutation.
-> horn_rank_restrict(f,work,s,queries)
  n = f["nvars"] ## i64
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  nc = f["flat_ncl"] ## i64
  cut = work["cut"] ## i64
  val = i8[2*n+1]
  need = i8[2*n+1]
  # -1 pending, 0 discarded, 1 retained.
  keep = i8[nc]
  v = 1 ## i64
  while v <= n
    val[n+v] = s.value(v)
    val[n-v] = 0-val[n+v]
    v += 1
  queries.each -> (query)
    query.each -> (x) need[n-x] = 1
  i = 0 ## i64
  while i < nc
    j = cs[i] ## i64
    end = j+cl[i] ## i64
    while j < end && val[n+ls[j]] <= 0
      j += 1
    if j == end
      if i < cut && cl[i] > 0
        keep[i] = -1
      else
        keep[i] = 1
    i += 1
  more = true
  while more
    more = false
    i = cut
    while i > 0
      i -= 1
      next if keep[i] >= 0
      j = cs[i] ## i64
      end = j+cl[i]-1 ## i64
      x = ls[end] ## i64
      next if val[n+x] == 0 && need[n+x] == 0
      keep[i] = 1
      while j < end
        y = ls[j] ## i64
        if val[n+y] == 0 && need[n-y] == 0
          need[n-y] = 1
          more = true
        j += 1
  out = work["flat_lits"] ## i64[]
  oc = work["flat_offs"] ## i64[]
  ol = work["flat_lens"] ## i64[]
  i = 0
  t = 0 ## i64
  c = 0 ## i64
  while i < nc
    if keep[i] > 0
      j = cs[i] ## i64
      end = j+cl[i] ## i64
      oc[c] = t
      while j < end
        y = ls[j] ## i64
        if val[n+y] == 0
          out[t] = y
          t += 1
        j += 1
      ol[c] = t-oc[c]
      c += 1
    i += 1
  # Shortening removed every occurrence of each fixed variable. Only
  # queries can still mention one. For long batches avoid replaying
  # unrelated units at each reset. The fan-in walk only sets new need
  # bits for unassigned variables, so either bit on a fixed variable
  # means a query mentioned it, possibly with the opposite sign.
  trim = work["trim_units"]
  v = 1
  while v <= n
    if val[n+v] != 0 && (!trim || need[n+v] != 0 || need[n-v] != 0)
      oc[c] = t
      ol[c] = 1
      out[t] = v*val[n+v]
      t += 1
      c += 1
    v += 1
  work["flat_nlits"] = t
  work["flat_ncl"] = c

# Use a disposable solver for path propagation. Forward the failed
# literals to the actual proof stream in discovery order. The other
# root units follow by propagation from these and the path assumptions.
-> horn_rank_prepare(s,f,work,roots,rows)
  base = Wassat.new(f["nvars"],[],WASSAT_PROOF_NONE,0,true)
  begin
    base.load_flat(wassat_raw_artifact(f,f["nvars"]))
    roots.each -> (x) base.add_input_clause([x])
    return false unless horn_rank_sweep(base,s,work["signals"])
    horn_rank_restrict(f,work,base,rows)
  ensure
    base.release_arenas
  s.load_flat(wassat_raw_artifact(work,f["nvars"]))
  true

# Experimental Wassat search for ordered gate networks with a trailing
# block of implications. The normal competition driver does not use it.
use ./horn_probe

# Signed DIMACS pairs. Compare the full pair on a hash collision.
-> horn_key(a,b) (i64 i64) i64
  return (a << 32) | (b & 4294967295) if a.abs < b.abs
  (b << 32) | (a & 4294967295)

-> horn_slot(t,a,b) (i64[] i64 i64) i64
  k = horn_key(a,b)
  j = (((k >> 32)*2654435761) ^ ((k & 4294967295)*1000003)) & (t.size-1)
  while t[j] != 0 && t[j] != k
    j = (j+1) & (t.size-1)
  t[j] = k
  j

# Recognize y <-> AND(inputs) only when all binaries and the matching
# reverse clause are present. The signed output y can also encode a NAND.
-> horn_and(ls,cs,cl,i,nc) (i64[] i64[] i64[] i64 i64) i64
  return 0 if cl[i] != 2
  y = ls[cs[i]+1] ## i64
  j = i ## i64
  while j < nc && cl[j] == 2 && ls[cs[j]+1] == y
    j += 1
  return 0 if j >= nc || j-i < 2 || cl[j] != j-i+1 || ls[cs[j]+j-i] != 0-y
  k = 0 ## i64
  while k < j-i
    return 0 if ls[cs[i+k]] != 0-ls[cs[j]+k]
    k += 1
  j

# Factor adjacent pairs that occur at least six times. A fresh gate is
# defined in both directions, so projecting a model back to the old
# variables preserves the original clauses. Leave non-gates untouched.
-> horn_share(f)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  nc = f["flat_ncl"] ## i64
  n = f["nvars"] ## i64
  # Offset, frequency, two links per rule and new variable IDs fit i32.
  return nil if nc > (WASSAT_MAX_CLAUSE_INDEX >> 1) || n+nc > WASSAT_MAX_VARIABLE_INDEX
  nv = n
  used = i8[nc]
  head = i32[nc]
  pos = i32[nc]
  len = i32[nc]
  a = i32[nc]
  count = 0 ## i64
  last = 0 ## i64
  i = 0 ## i64
  while i < nc && cl[i] > 1
    stop = horn_and(ls,cs,cl,i,nc)
    if stop == 0
      i += 1
      next
    head[count] = ls[cs[stop]+stop-i]
    pos[count] = last
    len[count] = stop-i
    count += 1
    while i < stop
      used[i] = 1
      a[last] = ls[cs[i]]
      last += 1
      i += 1
    used[i] = 1
    i += 1
  cap = 256
  while cap < 2*last
    cap *= 2
  key = i64[cap]
  freq = i32[cap]
  var = i32[cap]
  xs = i32[nc]
  ys = i32[nc]
  # Number the starts from one in each frequency bucket. Reserve both
  # inputs of a pair before considering less frequent neighbours. Equal
  # frequencies are resolved left to right within each definition.
  bucket = i32[last+1]
  link = i32[last]
  taken = i8[last+1]
  step = 0
  while step < 12
    h = 0
    while h < cap
      key[h] = 0
      freq[h] = 0
      var[h] = 0
      h += 1
    i = 0
    while i < count
      j = pos[i] ## i64
      stop = j+len[i]
      if len[i] > 2
        while j+1 < stop
          freq[horn_slot(key,a[j],a[j+1])] += 1
          j += 1
      i += 1
    peak = 0 ## i64
    i = count
    while i > 0
      i -= 1
      j = pos[i]+len[i]-1
      if len[i] > 2
        taken[j] = 0
        while j > pos[i]
          j -= 1
          taken[j] = 0
          hits = freq[horn_slot(key,a[j],a[j+1])] ## i64
          if hits >= 6
            link[j] = bucket[hits]
            bucket[hits] = j+1
            peak = hits if hits > peak
    while peak >= 6
      j = bucket[peak]-1
      bucket[peak] = 0
      while j >= 0
        if taken[j] == 0 && taken[j+1] == 0
          taken[j] = 1
          taken[j+1] = -1
          h = horn_slot(key,a[j],a[j+1])
          # The original frequency included overlapping occurrences.
          # A negative value now counts only the selected occurrences.
          freq[h] = 0 if freq[h] > 0
          freq[h] -= 1
        j = link[j]-1
      peak -= 1
    i = 0
    before = nv
    while i < count
      j = pos[i]
      k = j
      stop = j+len[i]
      if len[i] > 2
        while j < stop
          x = a[j] ## i64
          if taken[j] == 1
            h = horn_slot(key,x,a[j+1])
            if freq[h] <= -6
              if var[h] == 0
                xs[nv-n] = x
                ys[nv-n] = a[j+1]
                nv += 1
                var[h] = nv
              x = var[h]
              j += 1
          a[k] = x
          k += 1
          j += 1
        len[i] = k-pos[i]
      i += 1
    step += 1
    break if before == nv
  # Emit definitions and rewritten exact gates. Preserve all other clauses.
  cells = f["flat_nlits"]+7*(nv-n)
  oc = i64[nc+3*(nv-n)]
  ol = i64[nc+3*(nv-n)]
  out = i64[cells]
  c = 0 ## i64
  t = 0 ## i64
  i = 0
  while i < nv-n+count
    pair = i < nv-n
    v = pair ? n+1+i : head[i-(nv-n)]
    w = pair ? 2 : len[i-(nv-n)]
    j = 0
    while j < w
      oc[c] = t
      ol[c] = 2
      out[t] = pair ? (j == 0 ? xs[i] : ys[i]) : a[pos[i-(nv-n)]+j]
      out[t+1] = 0-v
      t += 2
      c += 1
      j += 1
    oc[c] = t
    ol[c] = w+1
    j = 0
    while j < w
      out[t+j] = 0-out[t-2*(w-j)]
      j += 1
    out[t+w] = v
    t += w+1
    c += 1
    i += 1
  i = 0
  while i < nc
    if used[i] == 0
      oc[c] = t
      ol[c] = cl[i]
      j = 0
      while j < cl[i]
        out[t] = ls[cs[i]+j]
        t += 1
        j += 1
      c += 1
    i += 1
  wassat_prof_note("compact gates=[count] vars=[nv] clauses=[c] lits=[t]")
  { "nvars": nv, "flat_nlits": t, "flat_ncl": c, "flat_lits": out, "flat_offs": oc, "flat_lens": ol }

# Project ternary Horn rules onto the variables they share
# with the preceding clauses. Each rule is a & b -> c. Mark the true
# shared atoms, close under rules, and trace any false shared conclusion
# back to its true premises. Every resulting clause follows by unit
# propagation on the suffix alone.
-> horn_read(f,first)
  n = f["nvars"]
  nc = f["flat_ncl"]
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  return nil if first < 0 || first >= nc
  # A negative marker means the atom occurs only in the rules. Positive
  # markers are the interface with the preceding clauses.
  shared = i8[n+1]
  atoms = i32[n+1]
  count = 0 ## i64
  src = i32[2*(nc-first)]
  dst = i32[nc-first]
  head = i32[n+1]
  link = i32[2*(nc-first)]
  i = first ## i64
  while i < nc
    return nil if cl[i] != 3
    j = 0 ## i64
    k = 0 ## i64
    r = i-first ## i64
    while j < 3
      x = ls[cs[i]+j] ## i64
      v = x.abs ## i64
      if shared[v] == 0
        atoms[count] = v
        shared[v] = -1
        count += 1
      if x > 0
        return nil if dst[r] != 0
        dst[r] = v
      else
        return nil if k == 2
        p = 2*r+k ## i64
        src[p] = v
        link[p] = head[v]
        head[v] = p+1
        k += 1
      j += 1
    i += 1
  i = 0
  while i < cs[first]
    x = ls[i].abs ## i64
    shared[x] = 1 if shared[x] != 0
    i += 1
  { "shared": shared, "atoms": atoms, "count": count, "src": src, "dst": dst, "head": head, "link": link,
    "why": i32[n+1], "todo": i32[count], "seen": i32[n+1], "stack": i32[count] }

# First try a partial assignment selected by the circuit. A conflict
# found here is sufficient to reject the entire candidate. If none is
# found, repeat using all shared variables before accepting any model.
# Only the full pass needs to complete the private variables.
-> horn_project(h,val,keep,focus)
  shared = h["shared"] ## i8[]
  atoms = h["atoms"] ## i32[]
  src = h["src"] ## i32[]
  dst = h["dst"] ## i32[]
  head = h["head"] ## i32[]
  link = h["link"] ## i32[]
  why = h["why"] ## i32[]
  todo = h["todo"] ## i32[]
  stack = h["stack"] ## i32[]
  seen = h["seen"] ## i32[]
  count = h["count"] ## i64
  # Reasons are zero for unseen atoms, -1 for premises, and a one-based
  # rule index for derived atoms. Each reason refers to earlier atoms.
  endq = 0 ## i64
  i = 0 ## i64
  while i < count
    v = atoms[i] ## i64
    why[v] = 0
    seen[v] = 0
    if shared[v] > 0 && val[v] > 0 && (!focus || keep[v] != 0)
      todo[endq] = v
      endq += 1
      why[v] = -1
    i += 1
  i = 0
  while i < endq
    p = head[todo[i]]-1 ## i64
    while p >= 0
      w = dst[p >> 1] ## i64
      # Focused mode stops a chain as soon as it forces a false input.
      # The unrestricted baseline also derives downstream conflicts.
      y = src[p ^ 1] ## i64
      blocked = focus && why[y] > 0 && shared[y] > 0 && keep[y] != 0
      if why[w] == 0 && why[y] != 0 && !blocked
        why[w] = (p >> 1)+1
        if !focus || shared[w] < 0 || keep[w] == 0
          todo[endq] = w
          endq += 1
      p = link[p]-1
    i += 1
  rows = []
  i = 0
  while i < count
    v = atoms[i] ## i64
    if shared[v] < 0
      val[v] = why[v] != 0 ? 1 : -1 unless focus
    elsif why[v] > 0 && (!focus || keep[v] != 0)
      # Resolve away intermediates. Use v as the stamp so a premise
      # reached by two paths occurs only once in this clause.
      row = [v]
      stack[0] = v
      size = 1 ## i64
      while size > 0
        size -= 1
        x = stack[size] ## i64
        if why[x] < 0
          row.push(0-x)
        else
          j = 2*(why[x]-1) ## i64
          stop = j+2 ## i64
          while j < stop
            u = src[j] ## i64
            if seen[u] != v
              stack[size] = u
              seen[u] = v
              size += 1
            j += 1
      rows.push(row)
    i += 1
  rows

# Mark a subset of essential inputs by following one forcing clause per
# visited output, backwards from the unit to the leaves. Only a heuristic
# to prioritize Horn conflicts. The full model check remains authoritative.
-> horn_cone(f)
  n = f["nvars"] ## i64
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = i32[n+1]; b = i32[n+1]
  i = 0 ## i64
  last = 0 ## i64
  nc = f["flat_ncl"] ## i64
  while i < nc && cl[i] > 1
    v = ls[cs[i]+cl[i]-1].abs ## i64
    return nil if v < last
    a[v] = i if v > last
    b[v] = i+1
    last = v
    i += 1
  return nil if i >= nc || cl[i] != 1
  { "start": a, "end": b, "unit": ls[cs[i]].abs, "keep": i8[n+1] }

-> horn_support(f,cone,val)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  a = cone["start"] ## i32[]
  b = cone["end"] ## i32[]
  keep = cone["keep"] ## i8[]
  v = f["nvars"] ## i64
  while v > 0
    keep[v] = 0
    v -= 1
  v = cone["unit"]
  keep[v] = 1
  while v > 0
    if keep[v] != 0 && b[v] > 0
      c = a[v] ## i64
      while c < b[v]
        j = cs[c] ## i64
        stop = j+cl[c]-1 ## i64
        if ls[stop]*val[v] > 0
          while j < stop && ls[j]*val[ls[j].abs] < 0
            j += 1
          if j == stop
            j = cs[c]
            while j < stop
              keep[ls[j].abs] = 1
              j += 1
            break
        c += 1
    v -= 1
  keep

# Keep the ternary implications whose three atoms all participate in the
# circuit. SAT propagation sees conflicts on those atoms immediately.
-> horn_attach(f,first,h)
  # The rule index owns a separate copy of the two inputs and output.
  # Compact the remaining rows in place only after building that index.
  r = first ## i64
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  shared = h["shared"] ## i8[]
  nc = f["flat_ncl"] ## i64
  t = cs[first] ## i64
  i = first ## i64
  while i < nc
    p = cs[i] ## i64
    a = ls[p] ## i64
    b = ls[p+1] ## i64
    c = ls[p+2] ## i64
    if shared[a.abs] > 0 && shared[b.abs] > 0 && shared[c.abs] > 0
      cs[r] = t
      ls[t] = a
      ls[t+1] = b
      ls[t+2] = c
      cl[r] = 3
      t += 3
      r += 1
    i += 1
  f["flat_ncl"] = r
  f["flat_nlits"] = t
  wassat_prof_note("eager rules=[r-first] ncl=[r]")

-> horn_check_model(orig,val)
  pm = i64[2]
  pm[1] = orig["flat_ncl"]
  wassat_verify_flat_i8(orig["flat_lits"],orig["flat_offs"],orig["flat_lens"],val,pm)
  raise "Horn projection returned an invalid model" if pm[0] == 0
  true

# horn_share emits the new definitions first, in dependency order. Put
# the fresh pivot first for RAT. Every rewritten gate clause mentioning
# a fresh input is then RUP from those definitions and its original gate.
-> horn_log_sharing(s,f,original,basis = false)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  defs = 3*(f["nvars"]-original) ## i64
  i = 0 ## i64
  while i < defs
    p = cs[i] ## i64
    x = ls[p] ## i64
    y = ls[p+2] ## i64
    v = ls[p+6] ## i64
    s.drat_log_pair(0-v,x,0)
    s.drat_log_pair(0-v,y,0)
    s.log_clause([v,0-x,0-y])
    i += 3
  while i < f["flat_ncl"] && (basis || cl[i] > 1)
    j = cs[i] ## i64
    stop = j+cl[i] ## i64
    while j < stop
      if basis || ls[j].abs > original
        s.drat_log_buf(ls,cs[i],cl[i],0)
        break
      j += 1
    i += 1
  s.flush_proof_sinks

# Keep every implication in the search. No assumptions or projected
# clauses are needed, so ordinary CDCL can continue the proof directly.
-> horn_whole(orig,limit,path = nil)
  return nil if limit <= 0 || orig["flat_lits_bits"] == 32
  f = horn_share(orig)
  return nil if f == nil
  n = f["nvars"]
  mode = path == nil ? WASSAT_PROOF_NONE : WASSAT_PROOF_DRAT
  s = Wassat.new(n,[],mode,0,true)
  s.want_kissat_search
  unless path == nil
    s.stream_proofs(nil,path)
    horn_log_sharing(s,f,orig["nvars"])
  s.load_flat(wassat_raw_artifact(f,n))
  s.disable_walk
  s.enable_inprocess(12000,20000)
  r = s.solve_budget(limit)
  unless path == nil
    s.flush_proof_sinks
    s.close_proof_sinks
  s.release_arenas
  wassat_prof_note("whole conflicts=[r["conflicts"]] decisions=[r["decisions"]] props=[r["props"]]")
  return nil if r["status"] == 0
  return { "status": -1, "model": [] } if r["status"] < 0
  horn_original_model(orig,r["model"])

-> horn_original_model(orig,lits)
  model = []
  val = i8[orig["nvars"]+1]
  lits.each -> (x)
    if x.abs <= orig["nvars"]
      model.push(x)
      val[x.abs] = x > 0 ? 1 : -1
  horn_check_model(orig,val)
  { "status": 1, "model": model }

# Finish and close the probe trace before the potentially long search.
# A completed probe phase can be checked even if the search times out.
-> horn_prepare(orig,limit,probe_cap = 0,path = nil)
  return nil if orig["flat_lits_bits"] == 32
  cone = horn_cone(orig)
  return nil if cone == nil || limit <= 0
  f = horn_share(orig)
  return nil if f == nil
  first = 0
  while first < f["flat_ncl"] && f["flat_lens"][first] != 1
    first += 1
  first += 1
  h = horn_read(f,first)
  return nil if h == nil
  blocked = []
  if probe_cap > 0
    info = horn_probe(orig,cone,h,1024,probe_cap,limit,path)
    return { "status": -1, "model": [] } if info["closed"]
    if info["model"] != nil
      probe_vals = i8[orig["nvars"]+1]
      info["model"].each -> (x)
        probe_vals[x.abs] = x > 0 ? 1 : -1
      horn_check_model(orig,probe_vals)
      return { "status": 1, "model": info["model"] }
    limit -= info["conflicts"]
    blocked = info["blocked"]
  { "status": 0, "cone": cone, "f": f, "h": h, "first": first, "limit": limit, "blocked": blocked }

# Budget is cumulative across probes, rejected candidates and restarts.
# The caller separately enforces elapsed time. A failed recognition or a
# depleted budget gives UNKNOWN. A SAT result must pass a full replay.
-> horn_finish(orig,state,focus,trace = false,direct = false)
  return state if state == nil || state["status"] != 0
  limit = state["limit"]
  return nil if limit <= 0
  f = state["f"]
  h = state["h"]
  first = state["first"]
  n = f["nvars"]
  cone = state["cone"]
  blocked = state["blocked"]
  if direct
    horn_attach(f,first,h)
  else
    f["flat_ncl"] = first
    f["flat_nlits"] = f["flat_offs"][first]
  solver = Wassat.from_flat(n,wassat_raw_artifact(f,n),0,WASSAT_PROOF_NONE)
  solver.disable_walk
  solver.disable_inprocess
  solver.enable_focused_only
  blocked.each -> (v)
    solver.add_input_clause([0-v])
  cores = state["cores"]
  unless cores == nil
    cores.keys.each -> (key) solver.add_input_clause(cores[key])
  val = i8[n+1]
  total = 0
  it = 0
  conflicts = 0
  while conflicts < limit
    left = limit-conflicts
    r = solver.solve_budget(left < 50000 ? left : 50000)
    conflicts = r["conflicts"]
    if r["status"] == -1
      solver.release_arenas
      return { "status": -1, "model": [] }
    if r["status"] == 0
      wassat_prof_note("search conflicts=[conflicts] decisions=[r["decisions"]] props=[r["props"]]")
      next
    solver.reset_query
    r["model"].each -> (x)
      val[x.abs] = x > 0 ? 1 : -1
    keep = cone["keep"]
    batch = []
    if focus
      keep = horn_support(orig,cone,val)
      batch = horn_project(h,val,keep,true)
    batch = horn_project(h,val,keep,false) if batch.empty?
    if batch.empty?
      horn_check_model(orig,val)
      model = []
      i = 1
      while i <= orig["nvars"]
        model.push(val[i] > 0 ? i : 0-i)
        i += 1
      solver.release_arenas
      return { "status": 1, "model": model }
    batch.each -> (row)
      << "c horn " + row.join(" ") + " 0" if trace
      solver.add_input_clause(row)
    total += batch.size
    it += 1
    wassat_prof_note("horn rejected=[it] learned=[total] conflicts=[conflicts]")
  solver.release_arenas
  nil

-> horn_search(orig,focus,limit,trace = false,direct = false,probe_cap = 0)
  horn_finish(orig,horn_prepare(orig,limit,probe_cap),focus,trace,direct)

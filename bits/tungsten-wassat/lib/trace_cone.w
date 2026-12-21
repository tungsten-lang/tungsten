# Collapse repeated logic in ordered, polarity-sensitive AND encodings.
# Keep every primary input free. For each use of a wire as a literal,
# require the clauses that justify that polarity from its two inputs.
use solver
use preprocess

# Modes 1 and 2 record one or both binary clauses (-v a), (-v b).
# Bit 4 records (v -a -b). A negative occurrence of v requires bit 4,
# a positive occurrence requires both binaries. Earlier gates are final
# when we check their uses, since gate numbers strictly increase.
-> wassat_trace_gate(gates, mode, base, v, x, y) (i32[] i8[] i64 i64 i64 i64) bool
  i = v.abs ## i64
  return false if x == 0 || x.abs >= i || y.abs >= i
  return false if x.abs >= base && (mode[x.abs] & (x > 0 ? 2 : 4)) == 0
  return false if y.abs >= base && (mode[y.abs] & (y > 0 ? 2 : 4)) == 0
  p = 2*i ## i64
  if v < 0
    return false if y != 0 || mode[i] >= 2
    gates[p+mode[i]] = x
    mode[i] += 1
  else
    return false if y == 0 || (mode[i] != 0 && mode[i] != 2)
    if mode[i] == 2
      a = gates[p] ## i64
      b = gates[p+1] ## i64
      return false unless (a == -x && b == -y) || (a == -y && b == -x)
    gates[p] = -x
    gates[p+1] = -y
    mode[i] |= 4
  true

-> wassat_trace_read(f, n, gates, mode, deadline, negative_root = false)
  nc = f["flat_ncl"]
  compact = f["flat_lits_bits"] == 32
  return 0 if compact && f["offs_sentinel"] != true
  ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
  base = 0
  last = 0
  ci = 0
  while ci < nc
    return 0 if (ci & 262143) == 0 && clock_ms() >= deadline
    pos = cs[ci]
    size = compact ? cs[ci+1]-pos : cl[ci]
    return 0 if size < 1 || size > 3
    v = ls[pos]
    if negative_root && ci+1 == nc
      return 0 unless size == 1 && v == 0-n
    elsif !negative_root && (ci == 0 || ci+1 == nc)
      return 0 if size != 1 || v != (ci == 0 ? 1 : n)
    else
      return 0 if size < 2 || v.abs > n
      if last == 0
        base = v.abs
        return 0 if base < 3
      elsif v.abs != last
        return 0 if v.abs != last+1 || mode[last] < 2
      last = v.abs
      return 0 unless wassat_trace_gate(gates,mode,base,v,ls[pos+1],size == 3 ? ls[pos+2] : 0)
    ci += 1
  required = negative_root ? 4 : 2
  last == n && (mode[n] & required) != 0 ? base : 0

# Signed names reserve 1 for true. Compact the gate list in place.
# Compare both inputs on every hit, even for a matching hash.
-> wassat_trace_fold(gates, base, names, table, deadline) (i32[] i64 i32[] i32[] i64) i64
  i = 1 ## i64
  while i < base
    names[i] = i
    i += 1
  next_id = base ## i64
  while i < names.size
    return 0 if (i & 262143) == 0 && clock_ms() >= deadline
    a = gates[2*i] ## i64
    b = gates[2*i+1] ## i64
    x = a < 0 ? -names[-a] : names[a] ## i64
    y = b < 0 ? -names[-b] : names[b] ## i64
    if x == -1 || y == -1 || x == -y
      names[i] = -1
    elsif x == 1 || x == y
      names[i] = y
    elsif y == 1
      names[i] = x
    else
      if x > y
        t = x ## i64
        x = y
        y = t
      h = (x*64373937+y*268693291) & 4294967295 ## i64
      h = ((h ^ (h >> 16))*2246822519) & 4294967295
      h = (h ^ (h >> 15)) & (table.size-1)
      limit = 0 ## i64
      while table[h] != 0
        u = table[h] ## i64
        break if gates[2*u] == x && gates[2*u+1] == y
        limit += 1
        return 0 if limit == 1024
        h = (h+1) & (table.size-1)
      if table[h] == 0
        table[h] = next_id
        gates[2*next_id] = x
        gates[2*next_id+1] = y
        next_id += 1
      names[i] = table[h]
    i += 1
  next_id-base

-> wassat_trace_rows(gates, base, count, root, ls, cs) (i32[] i64 i64 i64 i32[] i32[])
  ls[0] = root > 0 ? root-1 : root+1
  cs[1] = 1
  i = 0 ## i64
  while i < count
    v = base+i-1 ## i64
    a = gates[2*(base+i)] ## i64
    b = gates[2*(base+i)+1] ## i64
    a += a < 0 ? 1 : -1
    b += b < 0 ? 1 : -1
    p = 7*i+1 ## i64
    ls[p] = v
    ls[p+1] = -a
    ls[p+2] = -b
    ls[p+3] = -v
    ls[p+4] = a
    ls[p+5] = -v
    ls[p+6] = b
    cs[3*i+2] = p+3
    cs[3*i+3] = p+5
    cs[3*i+4] = p+7
    i += 1

-> wassat_trace_extend(names, phase) (i32[] i8[])
  model = i64[names.size-1]
  i = 1 ## i64
  while i < names.size
    v = names[i] ## i64
    model[i-1] = (phase[v.abs] > 0) == (v > 0) ? i : -i
    i += 1
  model

# For any original model, evaluate all gates on its primary inputs.
# Inductively each true signed use stays true. Positive uses require both
# fanins, negative uses require at least one negated fanin. In particular
# the asserted output stays true. Thus refuting the full definitions
# after constant folding and merging is sufficient to refute the input.
-> wassat_trace_query(f, deadline, work, owner, proof = nil)
  n = f["nvars"]
  gates = wassat_query_i32(owner,2*n+2)
  mode = wassat_query_i8(owner,n+1)
  base = wassat_trace_read(f,n,gates,mode,deadline)
  return nil if base == 0
  work[0] = base-2
  names = wassat_query_i32(owner,n+1)
  capacity = 1
  while 5*capacity < 8*(n-base+1)
    capacity *= 2
  table = wassat_query_i32(owner,capacity)
  count = wassat_trace_fold(gates,base,names,table,deadline)
  size = base-2+count
  work[1] = size
  work[2] = count
  return nil if count == 0 || names[n].abs <= 1 || clock_ms() >= deadline
  return nil if n > 1024 && size*2 > n
  nc = 3*count+1
  work[3] = nc
  ls = wassat_query_i32(owner,7*count+1)
  cs = wassat_query_i32(owner,nc+1)
  wassat_trace_rows(gates,base,count,names[n],ls,cs)
  return nil if clock_ms() >= deadline
  if env("WASSAT_PROFILE") == "1"
    wassat_prof_note("trace_cone inputs=[work[0]] vars=[size] clauses=[nc]")
  reduced = { "nvars": size, "clauses": [], "boxed": false, "flat_lits": ls,
    "flat_offs": cs, "flat_lens": i32[0], "flat_ncl": nc, "flat_nlits": cs[nc],
    "flat_lits_bits": 32, "offs_sentinel": true }
  solver = Wassat.new(size,[],WASSAT_PROOF_DRAT,0,true,owner)
  wassat_query_keep(owner,solver,0)
  solver.load_flat(wassat_raw_artifact(reduced,size))
  solver.disable_walk
  solver.disable_inprocess
  solver.simplify_raw
  while work[4] < 1000000 && clock_ms() < deadline
    r = solver.solve_budget(10000)
    if r["status"] == 1
      return nil if proof != nil
      phase = wassat_query_i8(owner,size+2)
      phase[1] = 1
      i = 0
      while i < r["model"].size
        lit = r["model"][i]
        phase[lit.abs+1] = lit > 0 ? 1 : -1
        i += 1
      return wassat_trace_extend(names,phase)
    if r["status"] == -1
      if proof != nil
        return nil unless proof.finish(gates,names,mode,base,count,r["drat"],deadline,owner)
      work[5] = -1
      return nil
    return nil if r["conflicts"] <= work[4]
    work[4] = r["conflicts"]
  nil

-> wassat_trace_model(f, deadline, work, proof = nil)
  n = f["nvars"]; nc = f["flat_ncl"]
  return nil if work.size < 6
  work[5] = 0
  return nil if n < 4 || n > 50000000 || nc < n || nc > 3*n || clock_ms() >= deadline
  owner = wassat_query_storage()
  model = nil
  begin
    model = wassat_trace_query(f,deadline,work,owner,proof)
  ensure
    z = wassat_query_destroy(owner)
  model != nil && wassat_model_satisfies?(f,model) ? model : nil

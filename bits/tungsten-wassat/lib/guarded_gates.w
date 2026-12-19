# Congruence closure for circuits specified by guarded word equations.
# A negative unit on (s & !word) asserts s -> word. Match equalities
# under opposite selectors to expose muxes, then propagate equalities
# through repeated slices. Only refutations of a full cover count.
use gate_cases
use circuit_cones
use preprocess

# If two negative leaves are !(s & !p) and !(!s & !q), branching on
# s exposes one of p and q. Look for nested choices under a frequent
# guard. Which literals we split on affects cost, never soundness.
-> wassat_guard_choices(gates, word, stack, leaves) (i32[] i64 i32[] i32[]) i64
  return 0 if word <= 1
  size = wassat_case_leaves(word,gates,stack,leaves) ## i64
  return 0 if size != 2 || leaves[0] >= 0 || leaves[1] >= 0
  a = -3*leaves[0] ## i64
  b = -3*leaves[1] ## i64
  return 0 if gates[a+2] != 0 || gates[b+2] != 0 || gates[a] != -gates[b]
  gates[a].abs

+ WassatGuardedGates
  ro :clash

  -> new(@n)
    @items = i32[4*(2*@n+1)]
    @last = 0
    @parent = i32[@n+1]
    @head = i32[@n+1]
    @tail = i32[@n+1]
    @choice = i32[4]
    @history = i32[0]; @used = 0; @pivot = 0

  # A row (v,a,b,0) means v = a & b, otherwise v = a ? b : c.
  # Signed output wires let us represent complementary functions too.
  -> append(v, a, b, c) (i64 i64 i64 i64) bool
    return false if @last >= 2*@n
    @last += 1
    p = 4*@last
    @items[p] = v
    @items[p+1] = a
    @items[p+2] = b
    @items[p+3] = c
    true

  -> definitions(gates) (i32[]) bool
    i = 2
    while i <= @n
      a = gates[3*i]; b = gates[3*i+1]; c = gates[3*i+2]
      if a != 0
        return false unless append(i,a,b,c)
        if c == 0 && a < 0 && b < 0
          # !(p & q) & !(!p & !q) is p XOR q.
          x = -3*a; y = -3*b
          p = gates[x]; q = gates[x+1]
          if p != 0 && gates[x+2] == 0 && gates[y+2] == 0
            if (gates[y] == -p && gates[y+1] == -q) || (gates[y] == -q && gates[y+1] == -p)
              return false unless append(i,p,-q,q)
      i += 1
    true

  -> binding(seen, value, guard, x, y) (i32[] i32[] i64 i64 i64) bool
    if x < 0
      x = -x
      y = -y
    if guard > 0
      seen[x] = guard
      value[x] = y
    elsif seen[x] == -guard
      return append(x,-guard,value[x],y)
    true

  # A positive leaf fixes a wire. A signed equivalence fixes either
  # input in terms of the other, so index both directions.
  -> bind_word(gates, guard, word, stack, leaves, seen, value) (i32[] i64 i64 i32[] i32[] i32[] i32[]) bool
    size = wassat_case_leaves(word,gates,stack,leaves)
    return false if size < 0
    j = 0
    while j < size
      t = leaves[j]
      p = 3*t.abs
      x = gates[p]; y = gates[p+1]; z = gates[p+2]
      if x == 0
        return false unless binding(seen,value,guard,t,1)
      elsif z != 0 && y == -z
        x = -x if t < 0
        return false unless binding(seen,value,guard,x,y) && binding(seen,value,guard,y,x)
      j += 1
    true

  -> guards(gates, units) (i32[] i32[]) bool
    heads = i32[2*@n+2]
    following = i32[units.size]
    words = i32[units.size]
    freq = i32[@n+1]
    i = 1
    while i < units.size
      u = units[i]
      if u < 0 && gates[-3*u+2] == 0
        guard = gates[-3*u]
        b = gates[-3*u+1]
        if b > 0
          t = b
          b = guard
          guard = t
        if guard.abs > 1 && b < 0
          f = guard.abs
          k = 2*f+(guard < 0 ? 1 : 0)
          freq[f] += 1
          following[i] = heads[k]
          heads[k] = i
          words[i] = -b
      i += 1
    i = 2
    while i <= @n
      if freq[i] > freq[@choice[0]]
        @choice[0] = i
      if gates[3*i+2] != 0 && gates[3*i+2] == -gates[3*i+1] && freq[i] > freq[@choice[3]]
        @choice[3] = i
      i += 1
    return false if freq[@choice[0]] < 6 || freq[@choice[3]] < 2 || @choice[3] == @choice[0]
    stack = i32[4096]; leaves = i32[4096]
    side = 2*@choice[0]
    while side <= 2*@choice[0]+1 && @choice[2] == 0
      j = heads[side]
      while j > 0 && @choice[2] == 0
        test = wassat_guard_choices(gates,words[j],stack,leaves)
        if test > 1
          left = -gates[-3*leaves[0]+1]
          right = -gates[-3*leaves[1]+1]
          nested = wassat_guard_choices(gates,left,stack,leaves)
          nested = wassat_guard_choices(gates,right,stack,leaves) if nested <= 1
          if nested > 1
            @choice[1] = test
            @choice[2] = nested
        j = following[j]
      side += 1
    return false if @choice[2] == 0
    seen = i32[@n+1]; value = i32[@n+1]
    i = 2
    while i <= @n
      if heads[2*i] != 0 && heads[2*i+1] != 0
        side = 0
        while side < 2
          j = heads[2*i+side]
          while j > 0
            return false unless bind_word(gates,side == 0 ? i : -i,words[j],stack,leaves,seen,value)
            j = following[j]
          side += 1
      i += 1
    true

  -> allocate
    @links = i32[4*(@last+1)]
    @queue = i32[8*@last+1]
    @dirty = i8[@last+1]
    cap = 1
    while cap < 4*@last
      cap *= 2
    @mask = cap-1
    @stamp = i32[cap]
    @table = i32[4*cap]
    @epoch = 0

  # Each occurrence links to the list of rows using its representative.
  # After a merge, queue only rows using the name that just disappeared.
  -> reset
    i = 1
    while i <= @n
      @parent[i] = i
      @head[i] = 0
      i += 1
    i = 4
    while i <= 4*@last+3
      v = @items[i].abs
      if v > 1
        @links[i] = @head[v]
        @tail[v] = i if @head[v] == 0
        @head[v] = i
      i += 1
    @used = 0; @pivot = 0
    @epoch += 1
    @failed = false
    @clash = false
    @end = @last
    i = 1
    while i <= @last
      @dirty[i] = 1
      @queue[i] = i
      i += 1
    0

  -> merge(x, y) (i64 i64) i64
    a = wassat_case_find(@parent,x)
    b = wassat_case_find(@parent,y)
    return 0 if a == b
    if @history.size > 0 && !@clash
      @history[@used] = a
      @history[@used+1] = b
      @history[@used+2] = @pivot
      @used += 3
    if a == -b
      @clash = true
      return 0
    if a.abs < b.abs
      tmp = a
      a = b
      b = tmp
    @parent[a.abs] = a < 0 ? -b : b
    i = @head[a.abs]
    return 0 if i == 0
    while i != 0
      row = i / 4
      if @dirty[row] == 0
        if @end+1 >= @queue.size
          @failed = true
          return 0
        @end += 1
        @queue[@end] = row
        @dirty[row] = 1
      i = @links[i]
    if b.abs != 1
      @links[@tail[a.abs]] = @head[b.abs]
      @tail[b.abs] = @tail[a.abs] if @head[b.abs] == 0
      @head[b.abs] = @head[a.abs]
    0

  # Entries are implications of the current case. Entries under retired
  # names remain valid but cannot be hit by newer representatives.
  # If both (a & b) and (!a & !b) are forced false the inputs
  # differ. Look up the complementary pair in the same table.
  -> opposite(a, b) (i64 i64) i64
    h = slot(-a,-b,0)
    k = 0
    while @stamp[h] == @epoch && k < 256
      p = 4*h
      if @table[p] == -a && @table[p+1] == -b && @table[p+2] == 0
        return merge(a,-b) if wassat_case_find(@parent,@table[p+3]) == -1
        return 0
      h = (h+1) & @mask
      k += 1
    0

  -> slot(a, b, c) (i64 i64 i64) i64
    h = (a*751411+b*2756197391+c*1622549119) & 4294967295
    h = ((h ^ (h >> 15))*2146121005) & 4294967295
    (h ^ (h >> 16)) & @mask

  -> record(v, a, b, c) (i64 i64 i64 i64) i64
    if c == 0
      if a.abs > b.abs
        tmp = a
        a = b
        b = tmp
    else
      if a < 0
        a = -a
        tmp = b
        b = c
        c = tmp
      if b < 0
        v = -v
        b = -b
        c = -c
      if b == -c && a > b
        tmp = a
        a = b
        b = tmp
        c = -b
    opposite(a,b) if c == 0 && v == -1
    h = slot(a,b,c)
    k = 0
    while @stamp[h] == @epoch
      p = 4*h
      if @table[p] == a && @table[p+1] == b && @table[p+2] == c
        @pivot = a if c != 0
        return merge(v,@table[p+3])
      k += 1
      if k == 256
        @failed = true
        return 0
      h = (h+1) & @mask
    @stamp[h] = @epoch
    @table[4*h] = a
    @table[4*h+1] = b
    @table[4*h+2] = c
    @table[4*h+3] = v
    0

  # For v = (a == b), any two signed wires determine the third.
  # Register all three orientations so shared sums expose equal inputs.
  -> equivalence(v, a, b) (i64 i64 i64) i64
    @pivot = a.abs == 1 ? b : a
    return merge(a,v*b) if v.abs == 1
    return merge(v,a*b) if a.abs == 1 || b.abs == 1
    return merge(b,v == a ? 1 : -1) if v.abs == a.abs
    if v.abs == b.abs
      # Split on the repeated wire. Splitting on the fact being
      # derived would make one branch tautological.
      @pivot = b
      return merge(a,v == b ? 1 : -1)
    return merge(v,a == b ? 1 : -1) if a.abs == b.abs
    record(v,a,b,-b)
    record(a,v,b,-b)
    record(b,v,a,-a)

  -> step(i) (i64) i64
    p = 4*i
    v = wassat_case_find(@parent,@items[p])
    a = wassat_case_find(@parent,@items[p+1])
    b = wassat_case_find(@parent,@items[p+2])
    @pivot = 0
    if @items[p+3] == 0
      return merge(v,-1) if a == -1 || b == -1 || a == -b
      return merge(v,b) if a == 1 || a == b
      return merge(v,a) if b == 1
      return merge(v,-1) if v == -a || v == -b
      if v == 1
        merge(a,1)
        return merge(b,1)
      return record(v,a,b,0)
    @pivot = a
    c = wassat_case_find(@parent,@items[p+3])
    return merge(v,b) if a == 1 || b == c
    return merge(v,c) if a == -1
    return equivalence(v,a,b) if b == -c
    if v.abs == 1
      return merge(a,-1) if b == -v
      return merge(a,1) if c == -v
    record(v,a,b,c)

  -> propagate(units, mask, deadline) (i32[] i64 i64) bool
    reset
    i = 0
    while i < units.size
      merge(units[i],1)
      i += 1
    i = 0
    while mask >= 0 && i < @choice.size
      merge(@choice[i],(mask & (1 << i)) == 0 ? -1 : 1)
      i += 1
    i = 1
    while i <= @end && !@clash && !@failed
      return false if (i & 16383) == 0 && clock_ms() >= deadline
      row = @queue[i]
      @dirty[row] = 0
      step(row)
      i += 1
    !@failed

  -> single_trace(f, gates, units, deadline, work, proof = nil)
    return false unless definitions(gates)
    allocate
    @history = i32[3*(@n+1)] if proof != nil
    return false unless propagate(units,-1,deadline)
    replay(proof,[]) if proof != nil
    return true if @clash
    i = 1
    while i <= @n
      name = wassat_case_find(@parent,i)
      work[0] += 1 if name == i
      i += 1
    # A pair of repeated slices can retain slightly more than half
    # the variables when some inputs belong to only one side.
    wassat_prof_note("mixed_trace classes=[work[0]]") if env("WASSAT_PROFILE") == "1"
    return false if @n > 1024 && work[0]*3 > 2*@n
    wassat_guarded_query(f,@parent,deadline,work,proof,[])

  # For an equality of mux outputs, splitting on the common selector
  # makes each implication RUP. The second branch follows by propagation.
  -> replay(proof, prefix)
    i = 0
    while i < @used
      a = @history[i]; b = @history[i+1]; pivot = @history[i+2]
      if pivot.abs > 1
        proof.row(prefix+[0-a,b,pivot])
        proof.row(prefix+[a,0-b,pivot])
      proof.row(prefix+[0-a,b])
      proof.row(prefix+[a,0-b])
      i += 3

  -> refute(f, gates, units, deadline, work, proof = nil)
    return false unless guards(gates,units) && definitions(gates)
    allocate
    @history = i32[3*(@n+1)] if proof != nil
    work[0] = 1 << @choice.size
    if env("WASSAT_PROFILE") == "1"
      wassat_prof_note("guarded_gates choices=[@choice[0]],[@choice[1]],[@choice[2]],[@choice[3]] rows=[@last]")

    while work[1] < work[0]
      return false if clock_ms() >= deadline
      return false unless propagate(units,work[1],deadline)
      prefix = []
      if proof != nil
        i = 0
        while i < @choice.size
          prefix.push((work[1] & (1 << i)) == 0 ? @choice[i] : 0-@choice[i])
          i += 1
        replay(proof,prefix)
      if !@clash
        i = 1
        while i <= @n
          z = wassat_case_find(@parent,i)
          i += 1
        return false unless wassat_guarded_query(f,@parent,deadline,work,proof,prefix)
      if proof != nil
        proof.row(prefix)
        # Low selector bits enumerate first. Resolve each completed
        # sibling pair before moving to the next case.
        mask = work[1]; i = 1
        while (mask & 1) != 0
          row = []; j = i
          while j < @choice.size
            row.push(prefix[j]); j += 1
          proof.row(row)
          mask = mask >> 1; i += 1
      work[1] += 1
    clock_ms() < deadline

# Apply all established equalities to the original clauses. Preserve
# their order and assign compact names on first use.
-> wassat_guarded_reduce(ls, cs, cl, total, parent, names, small, starts, work) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i32[] i64[]) i64
  wassat_guarded_project(ls,cs,cl,total,parent,names,small,starts,work,i8[0])

-> wassat_guarded_project(ls, cs, cl, total, parent, names, small, starts, work, repeated) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i32[] i64[] i8[]) i64
  i = 0 ## i64
  size = 0 ## i64
  nc = 0 ## i64
  n = 0 ## i64
  while i < total
    pos = cs[i] ## i64
    last = pos+cl[i] ## i64
    start = size ## i64
    keep = true; duplicate = false
    while pos < last
      x = ls[pos] ## i64
      pos += 1
      v = x > 0 ? parent[x] : -parent[-x] ## i64
      next if v == -1
      if v == 1
        keep = false
        break
      j = start ## i64
      while j < size && small[j].abs != v.abs
        j += 1
      if j < size
        keep = false if small[j] == -v
        duplicate = true
      else
        small[size] = v
        size += 1
    if keep
      return -1 if start == size
      while start < size
        v = small[start] ## i64
        if names[v.abs] == 0
          n += 1
          names[v.abs] = n
        small[start] = v < 0 ? -names[-v] : names[v]
        start += 1
      repeated[nc] = 1 if duplicate && repeated.size > 0
      nc += 1
      starts[nc] = size
    else
      size = start
    i += 1
  work[0] = n
  nc

-> wassat_guarded_query(f, parent, deadline, work, proof = nil, prefix = nil)
  owner = wassat_query_storage()
  begin
    names = wassat_query_i32(owner,parent.size)
    ls = wassat_query_i32(owner,f["flat_nlits"]+1)
    cs = wassat_query_i32(owner,f["flat_ncl"]+1)
    meta = i64[1]
    repeated = i8[proof == nil ? 0 : f["flat_ncl"]]
    nc = wassat_guarded_project(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],parent,names,ls,cs,meta,repeated)
    return true if nc == -1
    n = meta[0]
    return false if nc == 0 || n == 0 || clock_ms() >= deadline
    work[2] += 1
    if env("WASSAT_PROFILE") == "1"
      wassat_prof_note("guarded_gates mask=[work[1]] vars=[n] clauses=[nc]")
    reduced = { "nvars": n, "clauses": [], "boxed": false, "flat_lits": ls,
      "flat_offs": cs, "flat_lens": i32[0], "flat_ncl": nc, "flat_nlits": cs[nc],
      "flat_lits_bits": 32, "offs_sentinel": true }
    solver = Wassat.new(n,[],WASSAT_PROOF_DRAT,0,true,owner)
    wassat_query_keep(owner,solver,0)
    solver.load_flat(wassat_raw_artifact(reduced,n))
    solver.disable_walk
    solver.disable_inprocess
    solver.simplify_raw
    conflicts = 0
    while conflicts < 120000 && clock_ms() < deadline
      r = solver.solve_budget(5000)
      if r["status"] != 0 || r["conflicts"] <= conflicts
        wassat_prof_note("guarded_gates result=[r["status"]] conflicts=[r["conflicts"]]") if env("WASSAT_PROFILE") == "1"
        return false unless r["status"] == -1
        if proof != nil
          reverse = wassat_query_i32(owner,n)
          i = 1
          while i < names.size
            reverse[names[i]-1] = i if names[i] != 0
            i += 1
          # Collapsed duplicate operands can block unit propagation in
          # the original clause until its shorter form has been added.
          i = 0
          while i < nc
            if repeated[i] != 0
              row = []; j = cs[i]
              while j < cs[i+1]
                x = ls[j]
                row.push(x < 0 ? 0-reverse[-x-1] : reverse[x-1])
                j += 1
              proof.row(prefix+row)
            i += 1
          return false if wassat_cone_lift_drat_owned(r["drat"],reverse,deadline,nil,owner,proof,n,prefix) == nil
        return true
      conflicts = r["conflicts"]
  ensure
    z = wassat_query_destroy(owner)
  false

-> wassat_guarded_gates(f, count, deadline, work, proof = nil)
  n = f["nvars"]
  return false if f["flat_lits_bits"] == 32 || f["flat_lens"].size < f["flat_ncl"]
  return false if n < 4 || n > 500000 || count < 4 || count > 4096 || work.size < 3 || clock_ms() >= deadline
  work[0] = 0
  work[1] = 0
  work[2] = 0
  gates = i32[3*(n+1)]
  units = i32[count]
  return false unless wassat_ordered_gates(f,gates,units,deadline)
  WassatGuardedGates.new(n).refute(f,gates,units,deadline,work,proof)

-> wassat_mux_drat(formula, writer, deadline)
  count = 0; i = 0
  lens = formula["flat_lens"]
  while i < formula["flat_ncl"]
    count += 1 if lens[i] == 1
    i += 1
  wassat_guarded_gates(formula,count,deadline,i64[3],writer)

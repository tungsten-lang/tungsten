# Refute circuits with guarded word equalities. Each search branch assumes
# a few control bits. Inside a branch, an asserted !(g & !word) lets us
# use the word's bit equalities under g. If two wires agree under g and
# under !g, we can merge them in the whole branch. Congruence then exposes
# later stages of the circuit. Only a complete cover may return UNSAT.
use gate_closure
use preprocess

# Every AND accounts for two binary clauses and one ternary clause.
# The remaining muxes and parity gates take four ternaries each.
-> wassat_guard_candidate?(config)
  return false unless config.max_clause_size == 3 && config.units >= 6 && config.binary >= 12
  return false if config.nvars > 900000 || config.nclauses > 3000000 || (config.binary & 1) != 0
  ands = config.binary / 2
  rest = config.ternary_count - ands
  rest >= 4 && (rest & 3) == 0 && ands + rest / 4 <= config.nvars

+ WassatGuardClosure
  -> new(f, @deadline, @work)
    @nv = f["nvars"]; @nc = f["flat_ncl"]; @nl = f["flat_nlits"]
    @top = @nv+1; @one = 2*@top
    @kind = i8[@top]; @a = i32[@top]; @b = i32[@top]; @c = i32[@top]
    @units = i32[@top]; @nu = 0
    @primary = 0; @parity = 0; @nested = 0; @when = 0
    @aborted = false; @nf = 0; @ng = 0; @refs = 0; @jobs = 0; @tick = 0
    @trail = i64[4]
    @record = 0

  # Literal indices have the same parity encoding as Wassat's gate closure.
  # Accept only complete binary ANDs, XNORs and multiplexers. Some muxes have
  # complementary arms. Those and only those are binary parity gates here.
  -> decode(ls, cs, cl) (i64[] i64[] i64[]) bool
    return false if cs.size < @nc || cl.size < @nc || ls.size < @nl
    i = 0; pos = 0
    while i < @nc
      return false if cl[i] < 1 || cl[i] > 3 || cs[i] != pos
      pos += cl[i]; i += 1
    return false if pos != @nl
    i = 0
    while i < @nc
      return false if (i & 8191) == 0 && clock_ms() >= @deadline
      o = cs[i]; x = ls[o]
      if cl[i] == 1
        return false if @nu >= @nv || x == 0 || x > @nv || x < 0-@nv
        @units[@nu] = wassat_watch_lit_index(x); @nu += 1; i += 1
        next
      return false if i+2 >= @nc || cl[i] != 3
      y = ls[o+1]; z = ls[o+2]; p = cs[i+1]; q = cs[i+2]
      if cl[i+1] == 2 && cl[i+2] == 2
        v = z
        return false unless v > 0 && v <= @nv && @kind[v] == 0
        return false unless x != 0 && y != 0 && x.abs < v && y.abs < v
        return false unless ls[p] == 0-v && ls[p+1] == 0-x && ls[q] == 0-v && ls[q+1] == 0-y
        @kind[v] = 1; @a[v] = wassat_watch_lit_index(0-x); @b[v] = wassat_watch_lit_index(0-y)
        i += 3
      else
        return false if i+3 >= @nc || cl[i+1] != 3 || cl[i+2] != 3 || cl[i+3] != 3
        v = 0-x; r = cs[i+3]; t = ls[p+2]
        if ls[q+1] == 0-y
          tmp = q; q = r; r = tmp
        return false unless v > 0 && v <= @nv && @kind[v] == 0
        return false unless y != 0 && z != 0 && t != 0 && y.abs < v && z.abs < v && t.abs < v
        return false unless ls[p] == x && ls[p+1] == 0-y
        return false unless ls[q] == v && ls[q+1] == y && ls[q+2] == 0-z
        return false unless ls[r] == v && ls[r+1] == 0-y && ls[r+2] == 0-t
        @a[v] = wassat_watch_lit_index(y); @b[v] = wassat_watch_lit_index(t)
        @kind[v] = z == 0-t ? 2 : 3
        @c[v] = wassat_watch_lit_index(z) if @kind[v] == 3
        i += 4
    true

  # Recognize !(a & b) & !(!a & !b) as a != b, in either input order.
  -> parity_gates
    v = @nv
    while v > 0
      if @kind[v] == 1 && (@a[v] & @b[v] & 1) != 0
        x = @a[v] >> 1; y = @b[v] >> 1
        if @kind[x] == 1 && @kind[y] == 1
          l = @a[x] ^ 1; r = @b[x] ^ 1
          if (l == @a[y] && r == @b[y]) || (l == @b[y] && r == @a[y])
            @kind[v] = 2; @a[v] = @a[x]; @b[v] = r
      v -= 1
    0

  # A conditional with two ANDs under negation. Splitting is a heuristic
  # only. Both polarities are visited even if the recognition is unhelpful.
  -> fork_at(lit) (i64) i64
    v = lit >> 1
    return 0 if (lit & 1) != 0 || @kind[v] != 1 || (@a[v] & @b[v] & 1) == 0
    x = @a[v] >> 1; y = @b[v] >> 1
    return 0 unless @kind[x] == 1 && @kind[y] == 1 && @a[x] == (@a[y] ^ 1)
    @a[x]

  # Prefer the most frequent two-sided guard and the most frequent parity
  # guard. A nested conditional provides up to two more local splits.
  -> plan
    counts = i32[@one]; peak = 0; parity = 0; i = 0
    while i < @nu
      x = @units[i]; v = x >> 1
      if (x & 1) != 0 && @kind[v] == 1
        counts[@a[v]] += 1; counts[@b[v]] += 1
      i += 1
    i = 1
    while i <= @nv
      k = counts[2*i]; k = counts[2*i+1] if counts[2*i+1] < k
      if @kind[i] == 2 && k > parity
        @parity = 2*i; parity = k
      elsif @kind[i] != 2 && k > peak
        @primary = 2*i; peak = k
      i += 1
    return false if peak < 2 || parity == 0
    i = 0
    while i < @nu
      v = @units[i] >> 1
      if (@units[i] & 1) != 0 && @kind[v] == 1 && (@a[v] >> 1) == (@primary >> 1)
        out = @b[v] ^ 1
        if fork_at(out) != 0
          @when = @a[v]; @nested = out
          break
      i += 1
    @nested != 0

  # Each group holds pairs that must be equal if its premise is true.
  # Limit expansion since a shared AND DAG need not have a small tree.
  -> collect(g, x) (i64 i64) bool
    @ng += 1; @guard[@ng] = g; @start[@ng] = @nf
    n = 1; @stack[0] = x
    while n > 0
      n -= 1; l = @stack[n]; v = l >> 1
      return false if @nf + 2 >= @left.size
      @left[@nf] = l; @right[@nf] = @one; @nf += 1
      if @kind[v] == 2
        @left[@nf] = @a[v]; @right[@nf] = @b[v] ^ (l & 1); @nf += 1
      elsif @kind[v] == 1 && (l & 1) == 0
        return false if n+1 >= @top
        @stack[n] = @a[v]; @stack[n+1] = @b[v]; n += 2
    @start[@ng+1] = @nf
    true

  -> groups
    @stack = i32[@top]; @guard = i32[2*@nu+2]; @start = i32[2*@nu+2]
    @left = i32[4*@top]; @right = i32[4*@top]
    i = 0
    while i < @nu
      v = @units[i] >> 1
      if (@units[i] & 1) != 0 && @kind[v] == 1
        return false unless collect(@a[v], @b[v] ^ 1) && collect(@b[v], @a[v] ^ 1)
      i += 1
    true

  -> allocate
    n = @top+1
    @rep = i64[n]; @queue = i64[n]; @st = i64[WASSAT_GC_WORK_SIZE]
    @pos = i64[n]; @neg = i64[n]; @touched = i32[n]; @scratch = i64[n]; @temp = i64[WASSAT_GC_WORK_SIZE]
    @changed = i8[n]; @dirty = i8[@ng+1]; @head = i32[2*n]; @next = i32[@ng+1]; @todo = i32[n]
    @watch = i32[n]; @pending = i8[n]; @gates = i32[n]
    edges = 4*n + @ng + 2*@nf
    @targets = i32[edges]; @links = i32[edges]
    size = 1024
    while size < 4*n
      size *= 2
    @mask = size-1
    @hx = i32[size]; @hy = i32[size]; @hz = i32[size]; @hv = i32[size]
    @nt = 0
    0

  -> join(x, y) (i64 i64) i64
    return link(x,y,0) if @record != 0
    wassat_gc_merge(@rep, @queue, @st, @top, x, y)

  # Keep the two pre-merge representatives, in order. Parity and mux
  # congruence need a case split on one shared input. The constant
  # representative is never a DIMACS variable.
  -> link(x,y,pivot) (i64 i64 i64) i64
    if @record != 0 && @st[1] == 0
      a = wassat_gc_find(@rep,x); b = wassat_gc_find(@rep,y)
      if a != b
        @history[@used] = a
        @history[@used+1] = b
        @history[@used+2] = pivot
        @used += 3
    wassat_gc_merge(@rep,@queue,@st,@top,x,y)

  # An entry denotes out = f(x,y,z). Old entries remain valid after unions.
  # Compare all arguments after hashing. z=0 tags AND, z=1 tags XNOR, and
  # a proper third literal denotes a mux.
  # Triangular probing visits every slot of a power-of-two table.
  -> remember(x, y, z, out) (i64 i64 i64 i64) i64
    h = (x*314159269) ^ (y*89301719) ^ (z*174763)
    h = (h ^ (h >> 19)) & @mask
    n = 0
    while @hv[h] != 0
      if @hx[h] == x && @hy[h] == y && @hz[h] == z
        return link(out,@hv[h],z == 0 ? 0 : x)
      n += 1
      if n >= 256
        @aborted = true
        return 0
      h = (h+n) & @mask
    @hx[h] = x; @hy[h] = y; @hz[h] = z; @hv[h] = out
    0

  -> parity(x, y, v) (i64 i64 i64) i64
    if x > y
      t = x; x = y; y = t
    remember(x, y, 1, v)

  -> mux(g, x, y, v) (i64 i64 i64 i64) i64
    if (g & 1) != 0
      g = g ^ 1; t = x; x = y; y = t
    return link(v,x,g) if x == y || g == @one
    if (x & 1) != 0
      x = x ^ 1; y = y ^ 1; v = v ^ 1
    remember(g, x, y, v)

  -> gate(i) (i64) i64
    v = wassat_gc_find(@rep, 2*i)
    x = wassat_gc_find(@rep, @a[i]); y = wassat_gc_find(@rep, @b[i])
    if @kind[i] == 1
      return join(v, @one+1) if x == @one+1 || y == @one+1 || x == (y ^ 1)
      return join(v, y) if x == @one || x == y
      return join(v, x) if y == @one
      if v == @one
        join(x, @one)
        return join(y, @one)
      if x > y
        t = x; x = y; y = t
      return remember(x, y, 0, v)
    if @kind[i] == 3
      return mux(x, y, wassat_gc_find(@rep, @c[i]), v)
    # XNOR is symmetric in all three literals. Index all directions so
    # shared sums and carries can imply equality of their unknown inputs.
    sign = (v ^ x ^ y) & 1
    x = x & -2; y = y & -2; v = v & -2
    return link(v,@one ^ sign,x) if x == y
    return link(x,@one ^ sign,v) if v == y
    return link(y,@one ^ sign,v) if v == x
    return join(v, y ^ sign) if x == @one
    return join(v, x ^ sign) if y == @one
    return join(x, y ^ sign) if v == @one
    parity(x, y, v ^ sign)
    parity(x, v, y ^ sign)
    parity(y, v, x ^ sign)

  -> watch(l, target) (i64 i64) i64
    v = l >> 1; @refs += 1
    @links[@refs] = @watch[v]; @watch[v] = @refs; @targets[@refs] = target
    0

  # Gates and implications mentioning a losing representative need another
  # look. Splice their watches onto the surviving class for the next union.
  -> notify_merge(v) (i64) i64
    p = @watch[v]; first = p; @watch[v] = 0
    return 0 if p == 0
    root = wassat_gc_find(@rep, 2*v) >> 1
    last = 0
    while p != 0
      t = @targets[p]
      if t < 0
        @dirty[0-t] = 1
      elsif @pending[t] == 0
        @pending[t] = 1; @gates[@jobs] = t; @jobs += 1
      last = p; p = @links[p]
    if root != @top
      @links[last] = @watch[root]; @watch[root] = first
    0

  -> touch(l) (i64) i64
    v = l >> 1
    if @pos[v] == 0
      @pos[v] = 2*v; @neg[v] = 2*v
      @touched[@nt] = v; @nt += 1
    0

  # Temporary equivalence classes for one side of a split. They must not
  # affect global representatives until both sides have been considered.
  -> side(parent, g) (i64[] i64) bool
    @temp[0] = 0; @temp[1] = 0; @temp[4] = 0
    wassat_gc_merge(parent, @scratch, @temp, @top, g, @one)
    z = @head[g]
    while z > 0
      j = @start[z]
      while j < @start[z+1]
        x = wassat_gc_find(@rep, @left[j]); y = wassat_gc_find(@rep, @right[j])
        if x != y
          touch(x); touch(y)
          wassat_gc_merge(parent, @scratch, @temp, @top, x, y)
          return false if @temp[1] != 0
        j += 1
      z = @next[z]
    true

  -> check_guard(g) (i64) i64
    if g == @one
      z = @head[g]
      while z > 0
        j = @start[z]
        while j < @start[z+1]
          join(@left[j], @right[j]); j += 1
        z = @next[z]
      return 0
    return 0 if @head[g] == 0 || @head[g+1] == 0
    @nt = 0; touch(g); touch(@one)
    if !side(@pos, g)
      link(g,@one+1,@temp[2])
    elsif !side(@neg, g+1)
      link(g,@one,@temp[2])
    else
      i = 0
      while i < @nt
        v = 2*@touched[i]
        x = wassat_gc_find(@pos, v); y = wassat_gc_find(@neg, v)
        # v equals x on the positive side and y on the negative side.
        # Two wires with the same pair agree on every assignment.
        mux(g, x, y, v) if x != v || y != v
        i += 1
    i = 0
    while i < @nt
      v = @touched[i]; @pos[v] = 0; @neg[v] = 0; i += 1
    0

  -> sweep
    n = 0; z = 1
    while z <= @ng
      l = wassat_gc_find(@rep, @guard[z]); v = l >> 1
      if @head[2*v] == 0 && @head[2*v+1] == 0
        @todo[n] = v; n += 1
      @next[z] = @head[l]; @head[l] = z
      if @dirty[z] != 0
        @dirty[z] = 0; @changed[v] = 1
      z += 1
    i = 0
    while i < n
      v = @todo[i]; i += 1
      if @changed[v] != 0
        @changed[v] = 0
        check_guard(2*v)
      @head[2*v] = 0; @head[2*v+1] = 0
    0

  -> reset_branch(depth)
    @used = 0; @st[22] = 0
    wassat_gc_init_rep(@rep, @top)
    @st[0] = 0; @st[1] = 0; @st[4] = 0
    @jobs = 0; @refs = 0
    i = 0
    while i <= @mask
      @hv[i] = 0; i += 1
    i = 1
    while i <= @top
      @watch[i] = 0; @pending[i] = 0; i += 1
    i = 0
    while i < @nu
      join(@units[i], @one); i += 1
    i = 0
    while i < depth
      join(@trail[i], @one); i += 1
    z = 1
    while z <= @ng
      @dirty[z] = 1; watch(@guard[z], 0-z); j = @start[z]
      while j < @start[z+1]
        watch(@left[j], 0-z)
        watch(@right[j], 0-z) if @right[j] != @one
        j += 1
      z += 1
    i = 1
    while i <= @nv
      if @kind[i] != 0
        watch(2*i, i); watch(@a[i], i); watch(@b[i], i)
        watch(@c[i], i) if @kind[i] == 3
        gate(i)
      i += 1
    0

  # Finish ordinary propagation before regrouping implications by the
  # current representative of each guard. A new merge restarts propagation.
  -> close_branch(depth)
    reset_branch(depth)
    q = 0; rounds = 0
    loop
      return false if @aborted || clock_ms() >= @deadline
      return true if @st[1] != 0
      while q < @st[4] || @jobs > 0
        while q < @st[4]
          notify_merge(@queue[q]); q += 1
        while @jobs > 0
          @jobs -= 1; v = @gates[@jobs]; @pending[v] = 0
          gate(v)
          @tick += 1
          return false if @aborted || @tick > 100000000
          return false if (@tick & 16383) == 0 && clock_ms() >= @deadline
      return true if @st[1] != 0
      sweep
      rounds += 1
      return false if @aborted || rounds > 2048
      break if q == @st[4]
    @work[0] += @st[0]
    true

  # Rewrite every original clause using the proved branch equalities.
  # The core omits the equivalence definitions and assigned units, so only
  # UNSAT is useful. Fast-mode callers have no proof or conflict budget.
  -> refute(f, depth)
    @work[1] += 1
    return false unless close_branch(depth)
    return certify_branch(f,depth) if @record != 0
    wassat_prof_note("guard_closure branch=[@work[1]] merges=[@st[0]] clash=[@st[1]]")
    if @st[1] == 0
      return false if clock_ms() >= @deadline || @st[0] * 8 < @nv
      info = i64[5]
      rc = wassat_gc_rewrite_core(
        f["flat_lits"], f["flat_offs"], f["flat_lens"], @nc, @nv, @rep,
        @data, @offs, @lens, @mark, @stamp, @new_units, info, @st, @deadline)
      return false if clock_ms() >= @deadline
      if rc >= 0
        @offs[info[0]] = info[1]
        core = {"nvars": @nv, "flat_lits": @data, "flat_offs": @offs, "flat_lens": @lens,
                "flat_ncl": info[0], "flat_nlits": info[1], "clauses": [], "boxed": false}
        s = Wassat.from_flat_kissat(@nv, wassat_raw_artifact(core, @nv))
        s.disable_walk
        s.disable_inprocess
        r = s.solve_budget(20000)
        s.release_arenas
        @work[3] += r["conflicts"]; @work[4] += r["decisions"]; @work[5] += r["props"]
        wassat_prof_note("guard_closure core=[info[0]] status=[r["status"]] conflicts=[r["conflicts"]]")
        return false unless r["status"] == -1
      else
        return false unless @st[1] != 0
    @work[2] += 1
    true

  # The maximum depth limits the number of branches. At the limit we
  # check the whole remaining subproblem under the current assumptions.
  -> descend(f, node, depth)
    g = fork_at(node)
    return refute(f, depth) if g == 0 || depth >= 4
    v = node >> 1
    @trail[depth] = g
    return false unless descend(f, @b[@a[v] >> 1] ^ 1, depth+1)
    @trail[depth] = g ^ 1
    return false unless descend(f, @b[@b[v] >> 1] ^ 1, depth+1)
    @writer.row(assumptions(depth)) if @record != 0
    true

  -> solve(f)
    return false unless decode(f["flat_lits"], f["flat_offs"], f["flat_lens"])
    parity_gates
    return false unless plan && groups
    wassat_prof_note("guard_closure guards=[@ng] facts=[@nf] control=[@primary >> 1] parity=[@parity >> 1]")
    allocate
    @data = i64[f["flat_nlits"]+8]; @offs = i64[@nc+8]; @lens = i64[@nc+8]
    @mark = i64[2*@top+4]; @stamp = i64[1]; @new_units = i64[@top+3]
    # Cover both polarities of both global guards. The nested split
    # applies only on the side that asserts its conditional.
    i = 0
    while i < 4
      @trail[0] = @primary + (i & 1)
      @trail[1] = @parity + (i >> 1)
      node = @trail[0] == @when ? @nested : 0
      return false unless descend(f, node, 2)
      i += 1
      @writer.clause(0-literal(@trail[1])) if @record != 0 && i%2 == 0
    @writer.clause if @record != 0
    @work[2] == @work[1]

# Work records merges, attempted and closed branches and CDCL counters.
-> wassat_guard_closure(f, deadline, work)
  return false unless f.has_key?("flat_ncl") && work.size >= 6 && f["flat_lits_bits"] != 32
  nv = f["nvars"]; nc = f["flat_ncl"]
  return false if nv < 4 || nv > 900000 || nc < 4 || nc > 3000000 || f["flat_nlits"] > 9000000
  return false if clock_ms() >= deadline || f["flat_nlits"] < nc
  worker = WassatGuardClosure.new(f, deadline, work)
  worker.solve(f)

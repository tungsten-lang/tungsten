# Eliminate intermediate words from a conjunction of circuit assertions.
# Pairs with identical support suggest implicit definitions. A decision
# diagram checks totality and uniqueness before any input is replaced.
# Only a contradiction of the remaining conjunction can decide the CNF.
use relation_bdd

+ WassatFunctionalCircuit
  -> new(f, @work)
    @nv = f["nvars"]; @nc = f["flat_ncl"]; @nl = f["flat_nlits"]
    @split = @nv+1
    @kind = i8[@split]; @pos = i32[@split]; @width = i32[@split]
    @args = i32[@nl]; @top = 0; @unit = 0
    @head = i32[@split]; @link = i32[@nc+1]; @mark = i32[2*@split]
    @depth = i32[@split]; @primary = 0

  # Group clauses by their largest variable. Reject repeated outputs
  # within a clause and require every operand to precede its output.
  -> index(ls, cs, cl) (i64[] i64[] i64[]) bool
    return false if ls.size < @nl || cs.size < @nc || cl.size < @nc
    c = 0; p = 0
    while c < @nc
      return false if cs[c] != p || cl[c] < 1 || cl[c] > @nl-p
      last = p+cl[c]; v = 0; repeat = false
      while p < last
        x = ls[p]
        return false if x == 0 || x < 0-@nv || x > @nv
        if x.abs > v
          v = x.abs
          repeat = false
        elsif x.abs == v
          repeat = true
        p += 1
      return false if repeat
      if cl[c] == 1
        return false if @unit != 0
        @unit = ls[p-1]
      else
        @link[c+1] = @head[v]
        @head[v] = c+1
      c += 1
    p == @nl && @unit != 0

  # Each row excludes one assignment. The masks of all odd and all even
  # rows define XOR and XNOR respectively.
  -> parity(v, ls, cs, cl) (i64 i64[] i64[] i64[]) bool
    c = @head[v]; mask = 0; a = 0; b = 0
    while c != 0
      return false unless cl[c-1] == 3
      p = cs[c-1]; x = ls[p]; y = ls[p+1]; z = ls[p+2]
      return false unless z.abs == v && x.abs != y.abs
      if a == 0
        a = x.abs; b = y.abs
      return false unless x.abs == a && y.abs == b
      mask |= 1 << ((x < 0 ? 1 : 0) + (y < 0 ? 2 : 0) + (z < 0 ? 4 : 0))
      c = @link[c]
    return false unless mask == 150 || mask == 105
    @kind[v] = mask == 150 ? 2 : -2
    @args[@top] = a; @args[@top+1] = b; @top += 2
    true

  # The long row (y OR !a OR !b ...) and the implications y -> a,
  # y -> b, ... imply y = AND(a,b,...). Signed y also covers OR, and
  # two opposite binary rows give a one-input alias.
  -> gate(v, ls, cs, cl) (i64 i64[] i64[] i64[]) bool
    c = @head[v]; wide = c; n = 0
    while c != 0
      n += 1
      wide = c if cl[c-1] > cl[wide-1]
      c = @link[c]
    return parity(v, ls, cs, cl) if n == 4 && cl[wide-1] == 3
    return false unless n == cl[wide-1]
    p = cs[wide-1]; last = p+n; y = 0
    while p < last
      if ls[p].abs == v
        y = ls[p]
      else
        @args[@top] = 0-ls[p]
        @top += 1
      p += 1
    c = @head[v]
    while c != 0
      if c != wide
        return false unless cl[c-1] == 2
        p = cs[c-1]
        return false unless ls[p] == 0-y || ls[p+1] == 0-y
        x = ls[p] == 0-y ? ls[p+1] : ls[p]
        @mark[@split + x] = v
      c = @link[c]
    p = @pos[v]
    while p < @top
      return false unless @mark[@split+@args[p]] == v
      p += 1
    @kind[v] = y > 0 ? 1 : -1
    true

  -> decode(ls, cs, cl)
    return false unless index(ls, cs, cl)
    v = 1
    while v <= @nv
      if @head[v] == 0
        @primary += 1
        return false if @primary > 512
      else
        @pos[v] = @top
        return false unless gate(v, ls, cs, cl)
        @width[v] = @top-@pos[v]
        p = @pos[v]
        while p < @top
          d = @depth[@args[p].abs]+1
          return false if d > 128
          @depth[v] = d if d > @depth[v]
          p += 1
      v += 1
    @kind[@unit.abs] == (@unit > 0 ? 1 : -1)

  -> support(v, stamp, found)
    return if @seen[v] == stamp
    @seen[v] = stamp
    if @kind[v] == 0
      found.push(v)
      return
    p = @pos[v]; last = p+@width[v]
    while p < last
      support(@args[p].abs, stamp, found)
      p += 1

  -> group
    root = @unit.abs
    return false if @width[root] > 4096
    @seen = i32[@split]; @roots = []; @largest = []
    @pairs = []; by_inputs = {}
    p = @pos[root]; last = p+@width[root]
    while p < last
      return false if clock_ms() >= @work[3]
      x = @args[p]; @roots.push(x)
      found = []
      support(x.abs, p+1, found)
      found = found.sort
      @largest = found if found.size > @largest.size
      key = found.join(",")
      if !by_inputs.has_key?(key)
        row = [found, x]
        @pairs.push(row)
        by_inputs[key] = row
      else
        by_inputs[key].push(x)
      p += 1
    return false if @largest.size == @primary
    i = 0
    while i < @pairs.size
      return true if @pairs[i].size == 3
      i += 1
    false

  # Epochs invalidate every cached gate when we change the input map.
  -> evaluate(x) (i64) i64
    v = x.abs
    if @kind[v] == 0
      r = @value[v]
    elsif @seen[v] == @epoch
      r = @memo[v]
    else
      p = @pos[v]; last = p+@width[v]
      op = @kind[v].abs-1
      r = evaluate(@args[p])
      p += 1
      while p < last && @work[2] == 0
        t = evaluate(@args[p])
        r = wassat_rel_apply(op, r, t, @nodes, @unique, @cache, @work)
        p += 1
      r ^= 1 if @kind[v] < 0
      @memo[v] = r
      @seen[v] = @epoch
    x < 0 ? r ^ 1 : r

  # Outputs must be fresh. In particular no earlier replacement can
  # depend on them. Until all bits pass, keep the old input mapping.
  -> replace(row, dest)
    n = dest.size
    return false if n == 0 || n > 8 || n >= row[0].size
    i = 0
    while i < n
      return false if @used[dest[i]] != 0
      i += 1
    saved = i32[n]; bits = i32[n]
    i = 0
    while i < n
      saved[i] = @value[dest[i]]
      @value[dest[i]] = wassat_rel_mk(@split+i, 0, 1, @nodes, @unique, @work)
      i += 1
    @epoch += 1
    a = evaluate(row[1]); b = evaluate(row[2])
    relation = wassat_rel_apply(0, a, b, @nodes, @unique, @cache, @work)
    i = 0
    while i < n
      @value[dest[i]] = saved[i]
      i += 1
    i = 0
    while i < n
      bit = wassat_rel_project(relation, @split, n, i, @nodes, @unique, @cache, @work)
      return false if bit < 0 || @work[2] != 0
      bits[i] = bit
      i += 1
    i = 0
    while i < n
      @value[dest[i]] = bits[i]
      i += 1
    inputs = row[0]
    i = 0
    while i < inputs.size
      @used[inputs[i]] = 1
      i += 1
    @done[@split+row[1]] = 1
    @done[@split+row[2]] = 1
    @work[4] += 1
    @work[5] += n
    true

  # The widest assertion often compares all result words. First try
  # small relations on other inputs in both directions, then look for
  # definitions of the words consumed by that assertion.
  -> eliminate
    target = i8[@split]
    i = 0
    while i < @largest.size
      target[@largest[i]] = 1
      i += 1
    pass = 0
    while pass < 2
      i = 0
      while i < @pairs.size
        return false if @work[2] != 0 || clock_ms() >= @work[3]
        row = @pairs[i]; i += 1
        next unless row.size == 3
        inputs = row[0]; n = inputs.size
        dest = []
        j = 0
        while j < n
          dest.push(inputs[j]) if target[inputs[j]] != 0
          j += 1
        if pass == 0 && dest.empty? && n <= 16 && (n & 1) == 0
          left = []; right = []
          j = 0
          while j < n/2
            left.push(inputs[j])
            right.push(inputs[n/2+j])
            j += 1
          replace(row, left) unless replace(row, right)
        elsif pass == 1
          replace(row, dest)
      pass += 1
    @work[4] > 0 && @work[2] == 0

  -> solve(f, capacity)
    return false unless decode(f["flat_lits"], f["flat_offs"], f["flat_lens"]) && group
    cap = @primary <= 24 ? 32768 : capacity
    cap = capacity if cap > capacity
    table = 16
    while table < cap+cap/2
      table *= 2
    @nodes = i32[3*cap]; @unique = i32[table]; @cache = i32[table/2]
    @value = i32[@split]; @memo = i32[@split]; @seen = i32[@split]; @epoch = 0
    @used = i8[@split]; @done = i8[2*@split]
    v = 1
    while v <= @nv
      @value[v] = wassat_rel_mk(v, 0, 1, @nodes, @unique, @work) if @kind[v] == 0
      v += 1
    return false unless eliminate
    @epoch += 1
    r = 1; i = 0
    while i < @roots.size && r != 0
      return false if @work[2] != 0 || clock_ms() >= @work[3]
      x = @roots[i]; i += 1
      next if @done[@split+x] != 0
      t = evaluate(x)
      r = wassat_rel_apply(0, r, t, @nodes, @unique, @cache, @work)
    r == 0 && @work[2] == 0 && clock_ms() < @work[3]

-> wassat_functional_circuit(f, deadline, work, capacity = 10000000)
  return false unless f.has_key?("flat_ncl") && work.size >= 6 && f["flat_lits_bits"] != 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return false if nv < 4 || nv > 50000 || nc < 4 || nc > 250000 || nl < nc || nl > 1000000
  return false if capacity < 2 || capacity > 10000000 || clock_ms() >= deadline
  work[0] = 1; work[1] = 0; work[2] = 0; work[3] = deadline; work[4] = 0; work[5] = 0
  worker = WassatFunctionalCircuit.new(f, work)
  worker.solve(f, capacity)

# Recover inequalities between sums of Boolean products from an unordered
# gate network. A final negated conjunction requires some comparison to be
# strict. See product_balance for the exact cancellation check.
use relation_bdd
use product_balance

# Signed ANDs store the literal equal to the conjunction. For parity, the
# sign distinguishes XOR from XNOR. Numbering need not be topological.
+ WassatProductGates
  ro :kind, :args, :root, :primary

  -> new(nv, @deadline)
    @nv = nv; @root = 0; @binary = {}; @parities = {}
    @name = i32[nv+1]; @kind = i8[nv+1]; @args = {}; @primary = []
    @degree = i32[nv+1]; @uses = i32[nv+1]; @pending = []
    v = 1
    while v <= nv
      @name[v] = v
      v += 1

  -> key(a, b) (i64 i64) i64
    if a > b
      return (b+65536)*131072 + a+65536
    (a+65536)*131072 + b+65536

  -> lit(x) (i64) i64
    x < 0 ? 0-@name[0-x] : @name[x]

  -> binary(a, b)
    @binary[key(a, b)] = true
    return true unless @binary.has_key?(key(0-a, 0-b))
    # Use only disjoint alias pairs, each established by both clauses.
    if a.abs < b.abs
      tmp = a; a = b; b = tmp
    return false if @mate[a.abs] != 0 || @mate[b.abs] != 0
    @mate[a.abs] = 1; @mate[b.abs] = 1
    @name[a.abs] = a > 0 ? 0-b : b
    true

  -> triple(a, b, c)
    if a.abs > b.abs
      t = a; a = b; b = t
    if b.abs > c.abs
      t = b; b = c; c = t
    if a.abs > b.abs
      t = a; a = b; b = t
    id = (a.abs * 65536 + b.abs)*65536+c.abs
    mask = @parities.has_key?(id) ? @parities[id] : 0
    i = (a < 0 ? 1 : 0) + (b < 0 ? 2 : 0) + (c < 0 ? 4 : 0)
    prior = mask
    mask |= 1 << i
    @parities[id] = mask
    if prior != mask && (mask == 150 || mask == 105)
      x = lit(a.abs); y = lit(b.abs); z = lit(c.abs)
      return false if x.abs == y.abs || x.abs == z.abs || y.abs == z.abs
      s = mask == 150 ? 2 : -2
      s = 0-s if x < 0
      s = 0-s if y < 0
      s = 0-s if z < 0
      @pending.push([x.abs, y.abs, z.abs, s])
      @degree[x.abs] += 1; @degree[y.abs] += 1; @degree[z.abs] += 1
    true

  # A wide clause only defines y when every reverse implication exists.
  -> star(ls, p, last) (i64[] i64 i64) bool
    j = p
    while j < last
      x = ls[j]
      k = p
      while k < last
        break if j != k && !@binary.has_key?(key(0-x, 0-ls[k]))
        k += 1
      if k == last
        y = lit(x); v = y.abs
        return false if @kind[v] != 0
        @kind[v] = y > 0 ? 1 : -1
        inputs = []; k = p
        while k < last
          if k != j
            u = lit(0-ls[k])
            inputs.push(u)
            @uses[u.abs] += 1
          k += 1
        @args[v] = inputs
        return true
      j += 1
    true

  # An XOR with two known operands can define its third member. In a
  # chain of sums a primary often has one carry use per XOR use. Guess
  # these sources when propagation stalls. Acyclicity and the semantic
  # checks below are required regardless of that choice.
  -> orient
    guess = false; rounds = 0
    while !@pending.empty?
      return false if rounds > 128 || clock_ms() >= @deadline
      rounds += 1
      left = []; i = 0
      while i < @pending.size
        row = @pending[i]; i += 1
        unknown = 0; j = 0; slot = 0
        while j < 3
          v = row[j]
          if @kind[v] == 0 && @degree[v] > 0
            unknown += 1; slot = j
          j += 1
        if unknown == 1
          v = row[slot]
          @kind[v] = row[3]
          @args[v] = [row[(slot+1)%3], row[(slot+2)%3]]
        elsif unknown > 1
          left.push(row)
      if left.size == @pending.size
        return false if guess
        guess = true
        v = 1
        while v <= @nv
          @degree[v] = 0 if @uses[v] == @degree[v] && @kind[v] == 0
          v += 1
      @pending = left
    v = 1
    while v <= @nv
      @primary.push(v) if @kind[v] == 0 && @name[v] == v
      v += 1
    @primary.size <= 1024

  -> decode(ls, cs, cl, nc, nl) (i64[] i64[] i64[] i64 i64) bool
    return false if ls.size < nl || cs.size < nc || cl.size < nc
    @mate = i8[@nv+1]
    mark = i32[@nv+1]
    i = 0; p = 0
    while i < nc
      return false if cs[i] != p || cl[i] < 1 || cl[i] > 1024 || cl[i] > nl-p
      last = p+cl[i]
      while p < last
        x = ls[p]; p += 1
        return false if x == 0 || x > @nv || x < 0-@nv || mark[x.abs] == i+1
        mark[x.abs] = i+1
      if cl[i] == 1
        return false if @root != 0
        @root = ls[p-1]
      elsif cl[i] == 2
        return false unless binary(ls[p-2], ls[p-1])
      i += 1
    return false if p != nl || @root == 0
    @root = lit(@root)
    i = 0
    while i < nc
      return false if (i & 2047) == 0 && clock_ms() >= @deadline
      p = cs[i]
      if cl[i] == 3
        return false unless triple(ls[p], ls[p+1], ls[p+2])
      if cl[i] >= 3
        return false unless star(ls, p, p+cl[i])
      i += 1
    return false unless @kind[@root.abs] == (@root > 0 ? 1 : -1)
    orient

# Check a comparison on independent product bits, a superset of their
# possible assignments. A single true bit suggests which side it belongs
# to. The entire function must equal the proposed threshold.
-> wassat_product_singleton(u, bit, nodes) (i64 i64 i32[]) i64
  while u >= 2
    p = 3*(u >> 1) ## i64
    edge = nodes[p] == bit ? 2 : 1
    u = nodes[p+edge] ^ (u & 1)
  u

-> wassat_product_threshold(signs, n, equal, nodes, unique, work) (i32[] i64 bool i32[] i32[] i64[]) i64
  a = i32[2*n+1]; b = i32[2*n+1]
  i = n ## i64
  while i <= 2*n
    a[i] = 1 if !equal || i == n
    i += 1
  # At level i, a[n+d] represents a comparison with running difference d.
  i = n
  while i > 0
    i -= 1
    d = n-i ## i64
    while d <= n+i
      b[d] = wassat_rel_mk(i, a[d], a[d+signs[i]], nodes, unique, work)
      d += 1
    tmp = a
    a = b
    b = tmp
  a[n]

+ WassatProductCircuit
  -> new(@nv, @deadline, @work)
    @gates = WassatProductGates.new(@nv, @deadline)
    @balance = WassatProductBalance.new(@deadline)
    @seen = i32[@nv+1]; @stamp = 0; @values = i32[@nv+1]
    @direct = {}; @steps = 0

  # Collect a postorder, rejecting cycles. An AND may contain both
  # direct input literals and intermediate gates. Parity never groups
  # operands into products, so a primary parity input is its own term.
  -> collect(v, depth)
    return false if depth > 128 || @seen[v] == 0-@stamp
    return true if @seen[v] == @stamp
    @seen[v] = 0-@stamp
    direct = []
    if @kind[v] == 0
      direct.push(v)
    else
      args = @args[v]
      j = 0
      while j < args.size
        t = args[j]; j += 1
        if @kind[v].abs == 1 && @kind[t.abs] == 0
          direct.push(t) unless direct.include?(t)
        else
          return false unless collect(t.abs, depth+1)
    return false if direct.size > 16
    @direct[v] = direct
    if direct.size > 0 && direct.size <= 4
      k = @balance.product(direct)
      unless @found.has_key?(k)
        @found[k] = true
        @candidates.push(k)
        return false if @candidates.size > 512
    @seen[v] = @stamp
    @order.push(v)
    true

  # A flattened carry can contain several products, possibly sharing
  # inputs. Start with inclusion-minimal products, then verify that each
  # flattened conjunction is covered exactly by the chosen factors.
  -> products
    @atoms = []
    i = 0
    while i < @candidates.size
      k = @candidates[i]; i += 1
      t = @balance.terms[k]
      j = 0
      while j < @candidates.size
        u = @balance.terms[@candidates[j]]
        break if u.size < t.size && wassat_product_subset(u, t)
        j += 1
      @atoms.push(k) if j == @candidates.size
    @atoms.size > 0 && @atoms.size <= 192

  -> apply(op, a, b)
    wassat_rel_apply(op, a, b, @nodes, @unique, @cache, @work)

  -> value(x)
    x > 0 ? @values[x] : (@values[0-x] ^ 1)

  -> evaluate
    i = 0
    while i < @order.size
      v = @order[i]; i += 1
      return false if @work[2] != 0 || ((i & 127) == 0 && clock_ms() >= @deadline)
      if @kind[v].abs == 2
        args = @args[v]
        r = apply(1, value(args[0]), value(args[1]))
      else
        r = 1
        t = @direct[v]
        if !t.empty?
          covered = []
          j = 0
          while j < @atoms.size
            u = @balance.terms[@atoms[j]]
            if wassat_product_subset(u, t)
              r = apply(0, r, wassat_rel_mk(j, 0, 1, @nodes, @unique, @work))
              k = 0
              while k < u.size
                covered.push(u[k]) unless covered.include?(u[k])
                k += 1
            j += 1
          return false unless covered.size == t.size
        if @kind[v] != 0
          args = @args[v]
          j = 0
          while j < args.size
            x = args[j]; j += 1
            r = apply(0, r, value(x)) if @kind[x.abs] != 0
      @values[v] = @kind[v] < 0 ? r ^ 1 : r
    @work[2] == 0

  -> threshold(signs, equal)
    wassat_product_threshold(signs, @atoms.size, equal, @nodes, @unique, @work)

  -> comparison(x)
    @order = []; @candidates = []; @found = {}; @stamp += 1
    return false unless collect(x.abs, 0)
    @steps += @order.size * @candidates.size
    return false if @steps > 100000000 || !products || !evaluate
    r = value(x)
    signs = i32[@atoms.size]; data = []
    j = 0
    while j < @atoms.size
      signs[j] = wassat_product_singleton(r, j, @nodes) == 1 ? 1 : -1
      data.push(signs[j]*@atoms[j])
      j += 1
    return false unless threshold(signs, false) == r && @work[2] == 0

    # The negated conjunction requires at least one flag to be false.
    # Cover every flag by a comparison whose equality implies that flag.
    strict = false; eq = 0; j = 0
    while j < @flags.size
      y = @flags[j]
      if @covered[j] == 0 && @seen[y.abs] == @stamp
        eq = threshold(signs, true) unless strict
        if apply(0, eq, value(y) ^ 1) == 0
          @covered[j] = 1
          strict = true
      j += 1
    return false if @work[2] != 0
    @balance.register(x, data, strict)
    @work[4] += 1
    @work[5] += 1 if strict
    true

  # Emit only the choices needed to replay the proof on the original
  # clauses. Factors are lists of literals, never assigned truth values.
  -> dump
    << "c balance inputs [@gates.primary.join(" ")]"
    i = 0
    while i < @balance.columns.size
      w = @balance.weights[i]
      if w > 0
        col = @balance.columns[i]
        factors = @balance.terms[col[1]]
        << "c balance row [col[0]] [w] [factors.join(" ")]"
      i += 1

  -> solve(f)
    return false unless @gates.decode(f["flat_lits"], f["flat_offs"], f["flat_lens"], f["flat_ncl"], f["flat_nlits"])
    @kind = @gates.kind; @args = @gates.args
    roots = @args[@gates.root.abs]
    strict = 0; width = 0; i = 0
    while i < roots.size
      x = roots[i]
      return false unless @kind[x.abs] == (x < 0 ? 1 : -1)
      if @args[x.abs].size > width
        strict = i; width = @args[x.abs].size
      i += 1
    @flags = @args[roots[strict].abs]
    @covered = i8[width]
    cap = @nv <= 256 ? 8192 : 4194304
    @nodes = i32[3*cap]; @unique = i32[2*cap]; @cache = i32[cap]
    i = 0
    while i < roots.size
      return false if clock_ms() >= @deadline
      return false if i != strict && !comparison(roots[i])
      i += 1
    i = 0
    while i < width
      return false if @covered[i] == 0
      i += 1
    return false unless @work[2] == 0 && @balance.solve && clock_ms() < @deadline
    dump if env("WASSAT_PRODUCT_DUMP") == "1"
    true

# Reuse the diagram counters. Slots 4 and 5 count comparisons and those
# used to cover the strictness condition.
-> wassat_product_circuit(f, deadline, work)
  return false unless f.has_key?("flat_ncl") && work.size >= 6 && f["flat_lits_bits"] != 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return false if nv < 4 || nv > 50000 || nc < 4 || nc > 250000 || nl < nc || nl > 1000000
  return false if clock_ms() >= deadline
  work[0] = 1; work[1] = 0; work[2] = 0; work[3] = deadline; work[4] = 0; work[5] = 0
  worker = WassatProductCircuit.new(nv, deadline, work)
  worker.solve(f)

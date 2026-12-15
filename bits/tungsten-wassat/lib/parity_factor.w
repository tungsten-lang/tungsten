# A complete width-k XOR encoding has 2^(k-1) clauses, one per
# forbidden assignment. Replace the group by ternary equations and
# share pair parities between equations. Fresh variables always follow
# both operands, so every assignment has a unique extension through
# the new definitions. See docs/sc2026-coverage.md.
use cnf

+ WassatParityFactor
  -> new(f, @work)
    @nv = f["nvars"]
    @nc = f["flat_ncl"]
    @group = i32[@nc]
    @index = {}
    @sets = []
    @masks = []
    @rhs = []
    @freq = {}
    @pair_vars = {}
    @out = i64[f["flat_nlits"]]
    @off = i64[@nc+1]
    @len = i64[@nc]
    @count = 0
    @size = 0

  # Group by the sorted support AND the parity of the forbidden word.
  # Counting distinct masks prevents duplicates from filling a missing
  # case. Clauses with repeated variables stay in the residual formula.
  -> register(ls, p, n, c)
    vars = []
    parity = 0
    i = 0
    while i < n
      x = ls[p+i]
      return 0 if vars.include?(x.abs)
      vars.push(x.abs)
      parity ^= 1 if x < 0
      i += 1
    vars = vars.sort
    mask = 0; i = 0
    while i < n
      if ls[p+i] < 0
        j = 0
        while vars[j] != 0-ls[p+i]
          j += 1
        mask |= 1 << j
      i += 1
    key = vars.join(",") + ":" + parity.to_s
    id = @index[key]
    if id == nil
      id = @sets.size
      @index[key] = id
      @sets.push(vars)
      @masks.push({})
      @rhs.push(1-parity)
    @masks[id][mask] = true
    @group[c] = id+1
    0

  -> pair(a, b)
    a < b ? (a << 32) | b : (b << 32) | a

  -> complete(g)
    g >= 0 && @masks[g].size == (1 << (@sets[g].size-1))

  # Count opportunities for sharing only in groups we can replace.
  -> count_pairs(deadline)
    g = 0
    while g < @sets.size
      return false if (g&1023) == 0 && clock_ms() >= deadline
      if complete(g)
        @work[0] += 1
        vars = @sets[g]
        i = 0
        while i < vars.size
          j = i+1
          while j < vars.size
            key = pair(vars[i],vars[j])
            @freq[key] = @freq[key] == nil ? 1 : @freq[key]+1
            j += 1
          i += 1
      g += 1
    true

  # Exclude exactly the four words with the wrong parity. For k >= 4,
  # 4*(k-2) <= 2^(k-1), so neither output buffer can grow past its input.
  -> emit(a, b, z, rhs)
    m = 0
    while m < 4
      @off[@count] = @size
      @len[@count] = 3
      @out[@size] = (m&1) == 0 ? a : 0-a
      @out[@size+1] = (m&2) == 0 ? b : 0-b
      forbidden = (1-rhs) ^ (m&1) ^ (m>>1)
      @out[@size+2] = forbidden == 0 ? z : 0-z
      @size += 3; @count += 1
      m += 1
    0

  # Reuse an exact pair when possible. Otherwise prefer a frequent
  # intersection. This ordering affects size, never equivalence.
  -> factor(vars, rhs)
    while vars.size > 3
      best = -1; x = 0; y = 1; i = 0
      while i < vars.size
        j = i+1
        while j < vars.size
          key = pair(vars[i],vars[j])
          score = @freq[key] == nil ? 0 : @freq[key]
          score = @nc+1 if @pair_vars[key] != nil
          if score > best
            best = score; x = i; y = j
          j += 1
        i += 1
      a = vars[x]; b = vars[y]
      key = pair(a,b)
      z = @pair_vars[key]
      if z == nil
        @nv += 1
        z = @nv
        @pair_vars[key] = z
        emit(a,b,z,0)
        @work[1] += 1
      else
        @work[2] += 1
      rest = []
      i = 0
      while i < vars.size
        rest.push(vars[i]) if i != x && i != y
        i += 1
      rest.push(z)
      vars = rest
    emit(vars[0],vars[1],vars[2],rhs)

  -> rewrite(ls, offs, lens, nv, nl, deadline)
    c = 0; p = 0
    while c < @nc
      return nil if (c&1023) == 0 && clock_ms() >= deadline
      n = lens[c]
      return nil if offs[c] != p || n < 1 || n > nl-p
      i = 0
      while i < n
        x = ls[p+i]
        return nil if x == 0 || x < 0-nv || x > nv
        i += 1
      register(ls,p,n,c) if n >= 4 && n <= 8
      p += n; c += 1
    return nil if p != nl
    return nil unless count_pairs(deadline) && @work[0] > 0
    done = i8[@sets.size]
    c = 0
    while c < @nc
      return nil if (c&1023) == 0 && clock_ms() >= deadline
      g = @group[c]-1
      if complete(g)
        if done[g] == 0
          factor(@sets[g],@rhs[g])
          done[g] = 1
      else
        @off[@count] = @size
        @len[@count] = lens[c]
        j = 0
        while j < lens[c]
          @out[@size] = ls[offs[c]+j]
          @size += 1; j += 1
        @count += 1
      c += 1
    @off[@count] = @size
    return nil if clock_ms() >= deadline
    @work[3] = @count
    wassat_rewritten_cnf(@nv,@out,@off,@len,@count,@size)

-> wassat_parity_factor(f, deadline, work)
  return nil if work.size < 4
  # Complete tables, fresh definitions, shared pairs, output clauses.
  work[0] = 0; work[1] = 0; work[2] = 0; work[3] = 0
  return nil if !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return nil if nc < 8 || nc > 150000 || nv < 4 || nv > 1000000 || nl < nc || nl > 1000000
  return nil if f["flat_lits"].size < nl || f["flat_offs"].size < nc || f["flat_lens"].size < nc
  return nil if clock_ms() >= deadline
  worker = WassatParityFactor.new(f,work)
  worker.rewrite(f["flat_lits"],f["flat_offs"],f["flat_lens"],nv,nl,deadline)

# Proof of an inconsistent sum modulo two or three. A leaf records the
# contribution of one variable so far. Replace its path to the root
# after each occurrence, reusing the untouched half of every subtree.
# When every multiplicity cancels, the final root is identically zero.
use projected_drat
use parity_sum

+ WassatResidueDRAT
  -> new(@formula, @out, @deadline)
    @nv = @formula["nvars"]; @last = @nv

  -> fresh
    @last += 1
    @last

  -> xor_gate(x,y)
    z = fresh
    @out.clause(z,x,-y); @out.clause(z,-x,y)
    @out.clause(-z,x,y); @out.clause(-z,-x,-y)
    z

  # The indicators of each residue form a partition. A binary residue
  # needs only a single XOR gate. For a ternary sum, one product is
  # possible for each value on the left, given the output.
  -> combine(a,b)
    if @mod == 2
      z = xor_gate(a[1],b[1])
      return [0-z,z]
    result = []; k = 0
    while k < @mod
      terms = []; i = 0
      while i < @mod
        x = a[i]; y = b[(@mod+k-i)%@mod]; z = fresh
        @out.clause(-z,x); @out.clause(-z,y); @out.clause(z,-x,-y)
        terms.push(z); i += 1
      v = fresh
      @out.row(terms,0-v)
      terms.each -> (t) @out.clause(v,0-t)
      result.push(v); k += 1
    i = 0
    while i < @mod
      @out.row(result,0-a[i])
      j = 0
      while j < i
        row = [0-result[i],0-result[j]]
        a.each -> (x) @out.row(row,0-x)
        @out.row(row)
        j += 1
      i += 1
    @out.row(result)
    result

  # If x holds, the new sum is the old sum plus one. Otherwise it is
  # unchanged. Split on the old child to expose the sibling's residue.
  -> advance(old,child,cur,x)
    k = 0
    while k < @mod
      a = [0-old[k],x,cur[k]]
      b = [0-old[k],0-x,cur[(k+1)%@mod]]
      child.each -> (y)
        @out.row(a,0-y); @out.row(b,0-y)
      @out.row(a); @out.row(b)
      k += 1

  -> update(x)
    v = x.abs; i = @base+v
    t = (@counts[v]+1)%@mod; @counts[v] = t
    child = @tree[i]
    next_bit = @zero
    if t != 0
      next_bit = [0-x,x]
      if @mod == 3
        next_bit = t == 1 ? [0-x,x,0-@one] : [0-x,0-@one,x]
    @tree[i] = next_bit
    while i > 1
      sibling = @tree[i ^ 1]
      i = i / 2
      old = @tree[i]
      if @mod == 2 && sibling[0] == @one
        cur = next_bit
      else
        cur = @mod == 2 && next_bit[0] == @one ? sibling : combine(next_bit,sibling)
        advance(old,child,cur,x)
      @tree[i] = cur; next_bit = cur; child = old

  # A complete XOR table fixes the last bit once all others are
  # assigned. Resolve a tree of RUP implications up to the new unit.
  -> split(xs,depth,row)
    if depth+1 < xs.size
      split(xs,depth+1,row+[xs[depth]])
      split(xs,depth+1,row+[0-xs[depth]])
    @out.row(row)

  -> accumulate(equations, modulus, exact, limit)
    @mod = modulus; @one = fresh
    @out.clause(@one)
    @zero = @mod == 2 ? [@one,0-@one] : [@one,0-@one,0-@one]
    @base = 1
    while @base <= limit
      @base *= 2
    @counts = i64[@base]; @tree = []
    while @tree.size < 2*@base
      @tree.push(@zero)
    s = 0
    equations.each -> (eq)
      return -1 if clock_ms() >= @deadline
      xs = eq[0]; s = (s+eq[1])%@mod
      xs.each -> (x) update(x)
      result = @tree[1][s]
      if exact
        xs.each -> (x) @out.clause(0-x,result)
        @out.clause(result)
      else
        split(xs,0,[result])
    s

  -> sum(equations, modulus, exact)
    return false if accumulate(equations,modulus,exact,@last) <= 0
    i = 1
    while i < @base
      return false if @counts[i] != 0
      i += 1
    @out.clause
    true

  # Every positive row must be exact-one, and each variable must
  # occur a multiple of d times. Check all the binary exclusions.
  -> partition(clauses)
    uses = i64[@nv+1]; pairs = {}; equations = []
    clauses.each -> (c)
      if c.size == 2 && c[0] < 0 && c[1] < 0
        x = 0-c[0]; y = 0-c[1]
        pairs[x*(@nv+1)+y] = true
        pairs[y*(@nv+1)+x] = true
      else
        positive = c.all? -> (x) x > 0
        if positive && !c.empty?
          return false if c.size > 256
          equations.push([c,1])
          c.each -> (x) uses[x] += 1
    d = 2
    while d <= 3
      if equations.size % d != 0
        i = 1
        while i <= @nv && uses[i]%d == 0
          i += 1
        break if i > @nv
      d += 1
    return false if d > 3
    equations.each -> (eq)
      xs = eq[0]; i = 0
      while i < xs.size
        j = 0
        while j < i
          return false if xs[i] == xs[j] || !pairs[xs[i]*(@nv+1)+xs[j]]
          j += 1
        i += 1
    sum(equations,d,true)

  # Each pair of coordinates may encode a disjunction. Prove a projected
  # clause for every complete block by resolving the negative occurrences
  # one at a time. Partial blocks contribute no equation.
  -> project_pairs(clauses)
    result = []; blocks = {}; x = 1
    while x < @nv
      z = fresh
      @out.clause(z,-x); @out.clause(z,0-x-1); @out.clause(-z,x,x+1)
      x += 2
    clauses.each -> (c)
      next if c.empty? || c.size > 12
      row = []; i = 0; mask = 0; k = 0; ok = true
      while i < c.size && ok
        x = c[i]; i += 1
        if x > 0
          ok = x%2 == 1 && i < c.size && c[i] == x+1
          row.push(@nv+(x+1)/2); i += 1
        else
          row.push(0-@nv-(1-x)/2)
          mask |= (x & 1) << k; k += 1
      next unless ok && row.size <= 6
      key = row.join(",")
      blocks[key] = [row,{}] unless blocks.has_key?(key)
      blocks[key][1][mask] = true
    blocks.values.each -> (entry)
      xs = entry[0]; neg = xs.select -> (v) v < 0
      if entry[1].size == (1 << neg.size)
        pos = xs.select -> (v) v > 0
        resolve_pairs(pos,neg,0)
        result.push(xs)
    result

  -> resolve_pairs(row,neg,i)
    if i < neg.size
      x = 2*(neg[i]+@nv)
      resolve_pairs(row+[x],neg,i+1)
      resolve_pairs(row+[x+1],neg,i+1)
      j = i
      while j < neg.size
        row.push(neg[j]); j += 1
    @out.row(row)

  # The parity of the forbidden sign pattern determines the right hand
  # side. Repeated clauses count once. Opposite charges are separate.
  -> equations(clauses)
    blocks = {}; result = []
    clauses.each -> (c)
      next if c.empty? || c.size > 6
      xs = c.map -> (x) x.abs
      xs = xs.sort
      i = 1
      while i < xs.size && xs[i] != xs[i-1]
        i += 1
      next if i != xs.size
      parity = 1
      c.each -> (x)
        parity ^= 1 if x < 0
      key = (xs+[parity]).join(",")
      blocks[key] = [xs,parity,{}] unless blocks.has_key?(key)
      blocks[key][2][c.sort.join(",")] = true
    blocks.values.each -> (entry)
      result.push(entry) if entry[2].size == (1 << (entry[0].size-1))
    result

  # Work on packed bits with 60 columns per word. Record the prior
  # pivots used by each elimination, then trace only the contradiction
  # backwards. The proof checks the resulting sum independently.
  -> eliminate(eqs)
    width = @last/60+1
    basis = {}; ids = i64[@last+1]; history = []; i = 0
    eqs.each -> (eq)
      return [] if clock_ms() >= @deadline
      bits = i64[width]; deps = []; history.push(deps)
      bits[0] = eq[1]; hi = 0
      eq[0].each -> (x)
        bits[x/60] |= 1 << (x%60)
        hi = x if x > hi
      while hi > 0
        if ((bits[hi/60] >> (hi%60)) & 1) == 0
          hi -= 1
        elsif !basis.has_key?(hi)
          basis[hi] = bits; ids[hi] = i
          break
        else
          other = basis[hi]; j = hi/60
          while j >= 0
            bits[j] ^= other[j]; j -= 1
          deps.push(ids[hi])
          hi -= 1
      if hi == 0 && (bits[0] & 1) != 0
        chosen = i8[i+1]; chosen[i] = 1; result = []
        while i >= 0
          if chosen[i] == 1
            result.push(eqs[i])
            history[i].each -> (k) chosen[k] ^= 1
          i -= 1
        return result
      i += 1
    []

  # For long sums keep only nonempty subtrees. A toggle creates or
  # removes a leaf; the first nonempty sibling supplies its own XOR
  # relation. Higher up we have old = child XOR sibling and the same
  # sibling on the new path. Split once on child in each truth-table
  # row to prove updated = old XOR x by propagation.
  -> toggle(bits, pos, x)
    child = bits[pos]
    updated = child == 0 ? x : 0
    bits[pos] = updated
    while pos > 1
      sibling = bits[pos ^ 1]
      pos = pos / 2
      old = bits[pos]
      if sibling != 0
        if updated == 0
          updated = sibling
        else
          updated = xor_gate(updated,sibling)
          if child != 0
            @out.clause(updated,old,-x,child); @out.clause(updated,old,-x)
            @out.clause(updated,-old,x,child); @out.clause(updated,-old,x)
            @out.clause(-updated,old,x,child); @out.clause(-updated,old,x)
            @out.clause(-updated,-old,-x,child); @out.clause(-updated,-old,-x)
      bits[pos] = updated
      child = old

  # Use the checked complete XOR tables directly, bypassing the dense
  # elimination matrix. Number leaves on first use so neighboring rows
  # reuse nearby paths even after a permutation of the variable names.
  -> component(witness)
    members = witness["members"]; vars = witness["vars"]
    offsets = witness["offsets"]; lengths = witness["lengths"]; rhs = witness["rhs"]
    base = 1
    while base <= @nv
      base *= 2
    bits = i64[2*base]; ids = i64[@nv+1]; last = base
    @one = fresh
    @out.clause(@one)
    s = 0; i = 0
    while i < members.size
      if members[i] != 0
        return false if clock_ms() >= @deadline
        xs = []; j = 0
        while j < lengths[i]
          x = vars[offsets[i]+j]
          if ids[x] == 0
            ids[x] = last; last += 1
          toggle(bits,ids[x],x)
          xs.push(x); j += 1
        s ^= rhs[i]
        root = bits[1]
        root = 0-@one if root == 0
        split(xs,0,[s == 1 ? root : 0-root])
      i += 1
    return false unless bits[1] == 0 && s == 1
    @out.clause
    true

  -> prove(paired)
    return false if @nv < 2
    if !paired
      witness = {}
      z = wassat_parity_sum_unsat(@formula,@deadline,witness,true)
      return component(witness) if z["status"] == -1 && witness.has_key?("members")
    return false if @nv > 8192 || @formula["flat_ncl"] > 300000
    clauses = wassat_formula_clauses(@formula)
    if paired
      return false if @nv%2 != 0
      clauses = project_pairs(clauses)
    elsif partition(clauses)
      return true
    selected = eliminate(equations(clauses))
    !selected.empty? && sum(selected,2,false)

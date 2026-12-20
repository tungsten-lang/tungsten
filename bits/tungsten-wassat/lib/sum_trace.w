# Recover a lower bound on a count from a bounded binary output word.
# Each small group of clauses can replace weighted output bits by a
# weighted sum of its inputs. A carry into a later group can have a
# negative coefficient. Only complete, unit-weight counts are combined.
use cnf

+ WassatSumTrace
  -> new(@n, @nc, @ls, @cs, @cl, @deadline, @work) (i64 i64 i64[] i64[] i64[] i64[] i64 i64[])
    @head = i32[@n+1]
    @link = i32[@nc]
    @pair = i8[@n+1]
    @seen = i8[@n+1]
    @weight = i32[@n+1]
    @touched = i32[32768]
    @prior = i32[32768]
    @old_size = 0
    @old_bound = 0
    @used = 0
    @nonunit = 0
    @vars = i32[11]
    @positive = i32[128]
    @negative = i32[128]
    @rows = 0
    @size = 0
    @matrix = i64[132]
    @row = i64[12]
    @coef = i64[11]

  -> index_rows
    i = 0
    while i < @nc
      return false if (i & 65535) == 0 && clock_ms() >= @deadline
      return false if @cl[i] < 2 || @cl[i] > 11
      p = @cs[i]
      x = @ls[p].abs
      @link[i] = @head[x]
      @head[x] = i+1
      if @cl[i] == 2 && @ls[p] > 0 && @ls[p+1] > 0 && (x-@ls[p+1]).abs == 1
        @pair[x.min(@ls[p+1])] = 1
      i += 1
    true

  # Store each clause as separate masks so repeated or complementary
  # literals cannot change the set of permitted assignments.
  -> add_clause(i) (i64) bool
    return false if @rows >= 128
    pos = 0; neg = 0
    p = @cs[i]
    while p < @cs[i]+@cl[i]
      lit = @ls[p]
      j = 0
      while j < @size && @vars[j] != lit.abs
        j += 1
      return false if j == @size
      if lit > 0
        pos |= 1 << j
      else
        neg |= 1 << j
      p += 1
    @positive[@rows] = pos
    @negative[@rows] = neg
    @rows += 1
    true

  -> allowed(bits) (i64) bool
    i = 0
    while i < @rows
      return false if (bits & @positive[i]) == 0 && ((-1 ^ bits) & @negative[i]) == 0
      i += 1
    true

  # A positive pair at the high end suggests a lower bound. Compute
  # the actual minimum from clauses entirely inside the proposed word.
  -> minimum(base, width) (i64 i64) i64
    @size = width
    @rows = 0
    i = 0
    while i < width
      @vars[i] = base+width-i-1
      i += 1
    i = 0
    while i < width
      c = @head[@vars[i]]-1
      while c >= 0
        add_clause(c)
        c = @link[c]-1
      i += 1
    x = 0
    while x < (1 << width)
      return x if allowed(x)
      x += 1
    0

  # Solve for replacement coefficients using only unit pivots. The
  # final check evaluates the identity directly on every allowed row.
  -> equation(bits) (i64) bool
    i = @size
    while i < 12
      @row[i] = 0
      i += 1
    i = 0
    while i < @size
      w = @weight[@vars[i]]
      x = (bits >> i) & 1
      @row[i] = w == 0 ? x : 0
      @row[11] += w*x
      i += 1
    i = 0
    while i < @size
      f = @row[i]
      if f != 0
        p = 12*i
        j = i
        if @matrix[p+i] == 0
          return false if f.abs != 1
          while j < 12
            @matrix[p+j] = f*@row[j]
            j += 1
          return true
        while j < 12
          @row[j] -= f*@matrix[p+j]
          return false if @row[j].abs > 1048576
          j += 1
      i += 1
    @row[11] == 0

  -> identity
    i = 0
    while i < @size
      @matrix[12*i+i] = 0
      i += 1
    bits = 0
    while bits < (1 << @size)
      return false if allowed(bits) && !equation(bits)
      bits += 1
    i = @size
    while i > 0
      i -= 1
      p = 12*i
      w = @weight[@vars[i]]
      if w == 0
        return false if @matrix[p+i] == 0
        w = @matrix[p+11]
        j = i+1
        while j < @size
          w -= @matrix[p+j]*@coef[j]
          j += 1
        return false if w.abs > 16384
        @coef[i] = w
      else
        @coef[i] = -w
    bits = 0
    while bits < (1 << @size)
      if allowed(bits)
        sum = 0
        i = 0
        while i < @size
          sum += @coef[i] if ((bits >> i) & 1) != 0
          i += 1
        return false if sum != 0
      bits += 1
    true

  -> remember(v) (i64) bool
    if @seen[v] == 0
      return false if @used >= @touched.size
      @seen[v] = 1
      @touched[@used] = v
      @used += 1
    true

  # Try a boundary when the following row introduces another variable.
  # Range clauses on the addends sometimes occur far from the adder.
  -> step(start) (i64) i64
    @size = 0
    @rows = 0
    known = 0
    i = start
    while i < @nc && i-start < 52
      p = @cs[i]
      while p < @cs[i]+@cl[i]
        v = @ls[p].abs
        j = 0
        while j < @size && @vars[j] != v
          j += 1
        if j == @size
          return -1 if @size >= @vars.size || !remember(v)
          @vars[@size] = v
          @size += 1
          known += 1 if @weight[v] != 0
        p += 1
      return -1 unless add_clause(i)
      i += 1
      next if i-start < 2 || known == 0 || known == @size
      if i < @nc
        p = @cs[i]
        while p < @cs[i]+@cl[i] && @seen[@ls[p].abs] != 0
          p += 1
        next if p == @cs[i]+@cl[i]
      count = @rows
      j = 0
      while j < @size
        c = @head[@vars[j]]-1
        while c >= 0
          if @cl[c] == 2 && (c < start || c >= i)
            p = @cs[c]
            add_clause(c) if @ls[p] < 0 && @ls[p+1] < 0
          c = @link[c]-1
        j += 1
      if identity
        @proof.identity(@vars,@size,@weight,@coef) if @proof != nil
        j = 0
        while j < @size
          v = @vars[j]
          w = @weight[v]
          @nonunit -= 1 if w != 0 && w != 1
          w = w == 0 ? @coef[j] : 0
          @weight[v] = w
          @nonunit += 1 if w != 0 && w != 1
          j += 1
        @work[0] += 1
        return i
      @rows = count
    -1

  # Resolve (g or !a or !b) and (!g or !c). At most two of a,b,c
  # can be set. Charge the one-unit saving only when we can consume
  # one occurrence of each term from the combined objective.
  -> combine(bound, scale, other) (i64 i64 i64) bool
    @proof.combine(scale,other) if @proof != nil
    left = i8[@n+1]
    total = @old_size*other
    i = 0
    while i < @old_size
      left[@prior[i]] += other
      i += 1
    i = 0
    while i < @used
      v = @touched[i]
      if @weight[v] == 1
        total += scale
        left[v] += scale
      i += 1
    need = bound*scale+@old_bound*other
    i = 0
    while i < @nc
      return false if (i & 65535) == 0 && clock_ms() >= @deadline
      i += 1
      next if @cl[i-1] != 3
      p = @cs[i-1]
      g = @ls[p]; a = -@ls[p+1]; b = -@ls[p+2]
      next if g <= 0 || a <= 0 || b <= 0 || a == b || left[a] == 0 || left[b] == 0
      c = @head[g]-1
      while c >= 0
        p = @cs[c]
        if @cl[c] == 2 && @ls[p] == -g
          v = -@ls[p+1]
          if v > 0 && v != a && v != b && left[v] > 0
            left[a] -= 1
            left[b] -= 1
            left[v] -= 1
            @proof.charge(a,b,v) if @proof != nil
            total -= 1
            break
        c = @link[c]-1
    @work[1] = need
    @work[2] = total
    total < need

  -> expand(start, base, width, bound) (i64 i64 i64 i64) bool
    i = 0
    while i < @used
      @seen[@touched[i]] = 0
      @weight[@touched[i]] = 0
      i += 1
    @used = 0
    @nonunit = width-1
    i = 0
    while i < width
      return false unless remember(base+i)
      @weight[base+i] = 1 << (width-i-1)
      i += 1
    @proof.start_word(base,width,bound) if @proof != nil
    at = start
    while @nonunit > 0
      return false if clock_ms() >= @deadline
      at = step(at)
      return false if at < 0
    @proof.finish_word if @proof != nil
    if @old_size > 0
      return true if combine(bound,2,1) || combine(bound,1,2)
    @old_bound = bound
    @old_size = 0
    i = 0
    while i < @used
      v = @touched[i]
      if @weight[v] == 1
        @prior[@old_size] = v
        @old_size += 1
      i += 1
    false

  -> refute(@proof = nil)
    return false unless index_rows
    i = 0
    while i < @nc
      return false if (i & 8191) == 0 && clock_ms() >= @deadline
      start = i
      i += 1
      next if @cl[start] < 3
      p = @cs[start]
      end_at = p+@cl[start]
      low = @ls[end_at-1]
      next if low < 2 || @ls[end_at-2] != low-1 || @ls[p] >= -low
      base = (low-10).max(1)
      while base < low
        if @pair[base] != 0
          width = low-base+1
          bound = minimum(base,width)
          return true if bound > 0 && expand(start,base,width,bound)
        base += 1
    false

-> wassat_sum_refute(f, deadline, work, proof = nil)
  n = f["nvars"]; nc = f["flat_ncl"]
  return false if n < 4 || n > 2000000 || nc > 10000000 || f["flat_lits_bits"] == 32
  return false if work.size < 3 || clock_ms() >= deadline
  # Avoid indexing unrelated large inputs. A candidate adder starts
  # with a negative input and two adjacent, positive low output bits.
  ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
  i = 0
  while i < nc.min(256)
    p = cs[i]; last = p+cl[i]-1
    break if cl[i] >= 3 && ls[last] >= 2 && ls[last-1] == ls[last]-1 && ls[p] < -ls[last]
    i += 1
  return false if i == nc.min(256)
  sums = WassatSumTrace.new(n,nc,ls,cs,cl,deadline,work)
  return false unless sums.refute(proof)
  proof == nil || proof.prove

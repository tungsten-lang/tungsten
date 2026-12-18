# Model search for acyclic CNF circuits with up to four operands per
# definition. Try the first literal in each non-unit clause as its output.
# The clauses for that variable must force exactly one value on every row
# of its truth table. Variable numbers need not be topologically ordered.
# Only a candidate checked against the original CNF can produce a verdict.
use solver

# work records free inputs, gate definitions, operations after folding,
# 64-assignment batches evaluated, words per block and output assertions.
WASSAT_TABLE_XOR = -1
WASSAT_TABLE_AND = -2
WASSAT_TABLE_OR = -3

# Each register holds an entire block of independent truth assignments.
# A positive opcode is itself the register selecting between two inputs.
-> wassat_table_eval(values, program, first, limit, words) (i64[] i32[] i64 i64 i64) i64
  s = first ## i64
  while s < limit
    op = program[3*s] ## i64
    a = program[3*s+1]*words ## i64
    b = program[3*s+2]*words ## i64
    dst = s*words ## i64
    j = 0 ## i64
    if op == WASSAT_TABLE_XOR
      while j < words
        values[dst+j] = values[a+j]^values[b+j]
        j += 1
    elsif op == WASSAT_TABLE_AND
      while j < words
        values[dst+j] = values[a+j]&values[b+j]
        j += 1
    elsif op == WASSAT_TABLE_OR
      while j < words
        values[dst+j] = values[a+j]|values[b+j]
        j += 1
    else
      sel = op*words ## i64
      while j < words
        x = values[a+j] ## i64
        values[dst+j] = x ^ (values[sel+j] & (x^values[b+j]))
        j += 1
    s += 1
  0

+ WassatTableCircuit
  -> new(@nv, @deadline, @work)
    n = @nv+1
    @unit = i8[n]; @positive = i32[n]; @negative = i32[n]
    @arity = i32[n]; @args = i32[4*n]; @pending = i32[n]
    @head = i32[n]; @link = i32[4*n]
    @slot = i32[n]; @targets = i32[n]; @nt = 0
    @count = 2; @first = 2
    @program = i32[3*(8*n+32)]
    @masks = i64[6]; i = 0
    while i < 64
      k = 0
      while k < 6
        @masks[k] |= 1<<i if (i & (1<<k)) != 0
        k += 1
      i += 1

  # The low sixteen bits of a mask enumerate all possible rows. A clause
  # forces its leading literal exactly where all its other literals fail.
  -> index(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    return false if cl.size < nc || cs.size < nc
    c = 0; p = 0
    while c < nc
      return false if (c & 4095) == 0 && clock_ms() >= @deadline
      return false if cs[c] != p || cl[c] < 1 || cl[c] > 5 || p+cl[c] > ls.size
      last = p+cl[c]
      y = ls[p]; v = y.abs; p += 1
      return false if v < 1 || v > @nv
      if p == last
        sign = y > 0 ? 1 : -1
        return false if @unit[v] != 0 && @unit[v] != sign
        @unit[v] = sign
      else
        mask = 65535
        while p < last
          x = ls[p]; u = x.abs; p += 1
          return false if u < 1 || u > @nv || u == v
          i = 0
          while i < @arity[v] && @args[4*v+i] != u
            i += 1
          if i == @arity[v]
            return false if i == 4
            edge = 4*v+i
            @args[edge] = u; @arity[v] += 1
            @link[edge] = @head[u]; @head[u] = edge
          mask &= x < 0 ? @masks[i] : (-1 ^ @masks[i])
        if y > 0
          @positive[v] |= mask
        else
          @negative[v] |= mask
      c += 1
    true

  # A multi-output table can be given by forbidding every incorrect
  # input/output pair. Verify a complete block, including uniqueness of
  # the omitted output for each row. The two words have the same width.
  -> word_tables(ls, cs, cl, nc, width, names, tables, gates) (i64[] i64[] i64[] i64 i64 i32[] i32[] i64) bool
    size = 1<<width
    block = size*(size-1)
    seen = i32[size*size]
    counts = i32[size]
    g = 0
    last = @nv-gates*width
    while g < gates
      return false if clock_ms() >= @deadline
      start = g*block
      return false if cl[start] != 2*width
      j = 0
      while j < 2*width
        v = ls[cs[start]+j].abs
        if j < width
          return false if v < 1 || v > last
        else
          return false unless v == last+1+j-width
        names[2*width*g+j] = v
        j += 1
      i = 0
      while i < size
        counts[i] = 0
        i += 1
      i = 0
      while i < block
        c = start+i
        return false if cl[c] != 2*width
        key = 0
        j = 0
        while j < 2*width
          lit = ls[cs[c]+j]
          return false if lit.abs != names[2*width*g+j]
          key = 2*key+(lit < 0 ? 1 : 0)
          j += 1
        return false if seen[key] == g+1
        seen[key] = g+1
        row = key>>width
        counts[row] += 1
        # For width >= 2 the XOR of the complete output alphabet is 0.
        tables[g*size+row] ^= key & (size-1)
        i += 1
      i = 0
      while i < size
        return false if counts[i] != size-1
        i += 1
      last += width
      g += 1
    c = gates*block
    while c < nc
      return false if cl[c] != 1
      lit = ls[cs[c]]
      @unit[lit.abs] = lit > 0 ? 1 : -1
      c += 1
    true

  # Follow the asserted outputs backwards. Free inputs outside these
  # cones can be set arbitrarily. Still evaluate all gates so the
  # resulting assignment covers the original formula.
  -> schedule_words(width, names, tables, gates) (i64 i32[] i32[] i64) bool
    live = i8[@nv+1]
    inputs = @nv-gates*width
    v = inputs+1
    while v <= @nv
      if @unit[v] != 0
        live[v] = 1
        @targets[@nt] = v
        @nt += 1
      v += 1
    return false if @nt == 0
    g = gates
    while g > 0
      g -= 1
      off = g*2*width
      j = 0
      while j < width && live[names[off+width+j]] == 0
        j += 1
      if j < width
        j = 0
        while j < width
          live[names[off+j]] = 1
          j += 1
    v = 1
    while v <= inputs
      if @unit[v] == 1
        @slot[v] = 1
      elsif @unit[v] == 0 && live[v] != 0
        return false if @count >= 42
        @slot[v] = @count
        @count += 1
      v += 1
    @first = @count
    @work[0] = @first-2
    @work[1] = gates
    @work[5] = @nt
    size = 1<<width
    @program = i32[3*(size*gates*width+@first)]
    tmp = i32[size]
    g = 0
    while g < gates
      off = g*2*width
      j = 0
      while j < width
        i = 0
        while i < size
          tmp[i] = (tables[g*size+i]>>(width-1-j)) & 1
          i += 1
        k = width
        while k > 0
          k -= 1
          x = @slot[names[off+k]]
          i = 0
          while i < (1<<k)
            a = tmp[2*i]; b = tmp[2*i+1]
            if a == b || x == 0
              tmp[i] = a
            elsif x == 1
              tmp[i] = b
            elsif a == 0
              tmp[i] = b == 1 ? x : self.append(WASSAT_TABLE_AND,x,b)
            elsif b == 1
              tmp[i] = self.append(WASSAT_TABLE_OR,x,a)
            else
              tmp[i] = self.append(x,a,b)
            i += 1
        @slot[names[off+width+j]] = tmp[0]
        j += 1
      g += 1
    @work[2] = @count-@first
    true

  -> word_circuit(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    width = cl[0] / 2
    return false if width < 2 || width > 7 || cl[0] != 2*width
    size = 1<<width
    gsize = size*(size-1)
    count = nc
    while count > 0 && cl[count-1] == 1
      count -= 1
    gates = count / gsize
    return false if count == nc || count != gates*gsize || gates < 1 || gates*width >= @nv
    names = i32[gates*2*width]
    tables = i32[gates*size]
    return false unless self.word_tables(ls,cs,cl,nc,width,names,tables,gates)
    self.schedule_words(width,names,tables,gates)

  # In an ordered circuit, the first literal defines the highest
  # variable of a clause. Eliminate the last variable using its unit
  # and retain one resulting disjunction as the required assertion.
  # Ignoring the other clauses for this variable is a relaxation.
  -> ordered(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    return false if cl.size < nc || cs.size < nc
    polarity = i8[@nv+1]
    assertion = 0
    c = 0
    while c < nc
      p = cs[c]
      return false if p < 0 || cl[c] < 1 || p+cl[c] > ls.size
      if cl[c] == 1 && ls[p].abs == @nv
        assertion = ls[p]
      c += 1
    return false if assertion == 0
    target = -1
    c = 0
    while c < nc
      p = cs[c]
      last = p+cl[c]
      y = ls[p]; v = y.abs; p += 1
      return false if v < 1 || v > @nv
      if v == @nv
        target = c if y == -assertion && p < last && cl[c] <= 64
      elsif p == last
        @unit[v] = y > 0 ? 1 : -1
      else
        mask = 65535
        while p < last
          x = ls[p]; u = x.abs; p += 1
          return false if u < 1 || u >= v
          polarity[u] |= x > 0 ? 1 : 2
          j = 0
          while j < @arity[v] && @args[4*v+j] != u
            j += 1
          if j == @arity[v]
            return false if j >= 4
            @args[4*v+j] = u
            @arity[v] += 1
          mask &= x < 0 ? @masks[j] : (-1 ^ @masks[j])
        if y > 0
          @positive[v] |= mask
        else
          @negative[v] |= mask
      c += 1
    return false if target < 0
    j = 1
    while j < cl[target]
      x = ls[cs[target]+j]
      return false if x.abs < 1 || x.abs >= @nv
      polarity[x.abs] |= x > 0 ? 1 : 2
      j += 1
    v = 1
    while v < @nv
      if @arity[v] == 0
        if @unit[v] != 0
          @slot[v] = @unit[v] > 0 ? 1 : 0
        else
          return false if @count >= 38
          @slot[v] = @count
          @count += 1
      elsif @unit[v] != 0
        return false
      v += 1
    @first = @count
    @work[0] = @first-2
    @work[1] = @nv-1
    v = 1
    while v < @nv
      if @arity[v] > 0
        # If a row leaves the output free, choose it to satisfy all
        # downstream uses. Transforming a model in topological order
        # this way preserves every remaining clause. Mixed polarity
        # is safe only when every row forces the output.
        pos = @positive[v]
        neg = @negative[v]
        return false if (pos & neg) != 0
        if (pos | neg) != 65535
          return false if polarity[v] == 3
          pos = 65535 ^ neg if polarity[v] == 1
        mask = (1<<(1<<@arity[v]))-1
        @slot[v] = self.expand(v,@arity[v],pos & mask)
        return false if @slot[v] < 0
      else
        @work[1] -= 1
      v += 1
    result = 0
    j = 1
    while j < cl[target]
      x = ls[cs[target]+j]
      bit = @slot[x.abs]
      bit = self.append(WASSAT_TABLE_XOR,1,bit) if x < 0
      return false if bit < 0
      result = self.append(WASSAT_TABLE_OR,result,bit)
      return false if result < 0
      j += 1
    @slot[@nv] = result
    @unit[@nv] = 1
    @targets[0] = @nv
    @nt = 1
    @work[2] = @count-@first
    @work[5] = 1
    true

  -> append(op, a, b) (i64 i64 i64) i64
    return -1 if 3*@count >= @program.size
    @program[3*@count] = op
    @program[3*@count+1] = a; @program[3*@count+2] = b
    @count += 1
    @count-1

  # Shannon expansion with constant propagation. Complementary halves
  # give an XOR and need only one recursive call.
  -> expand(v, width, table) (i64 i64 i64) i64
    return 0 if table == 0
    return 1 if table == (1<<(1<<width))-1
    return -1 if width == 0
    half = 1<<(width-1)
    mask = (1<<half)-1
    lo = table&mask; hi = table>>half
    x = @slot[@args[4*v+width-1]]
    return self.expand(v,width-1,lo) if x == 0 || lo == hi
    return self.expand(v,width-1,hi) if x == 1
    a = self.expand(v,width-1,lo)
    return -1 if a < 0
    if (lo^hi) == mask
      return x if a == 0
      return self.append(WASSAT_TABLE_XOR,x,a)
    b = self.expand(v,width-1,hi)
    return -1 if b < 0
    return a if a == b
    return self.append(WASSAT_TABLE_AND,x,b) if a == 0
    return self.append(WASSAT_TABLE_OR,x,a) if b == 1
    self.append(x,a,b)

  -> schedule
    queue = i32[@nv]; tail = 0
    v = 1
    while v <= @nv
      if @arity[v] == 0
        if @unit[v] == 0
          # Slots 0 and 1 hold constants, followed by up to 32 free inputs.
          return false if @count >= 34
          @slot[v] = @count; @count += 1
        else
          @slot[v] = @unit[v] > 0 ? 1 : 0
        queue[tail] = v; tail += 1
      else
        return false if (@positive[v]^@negative[v]) != 65535
        @pending[v] = @arity[v]
        if @unit[v] != 0
          @targets[@nt] = v; @nt += 1
      v += 1
    @first = @count
    @work[0] = @first-2; @work[1] = @nv-tail; @work[5] = @nt
    return false if @work[1] == 0
    i = 0
    while i < tail
      return false if (i & 4095) == 0 && clock_ms() >= @deadline
      edge = @head[queue[i]]; i += 1
      while edge != 0
        v = edge>>2
        @pending[v] -= 1
        if @pending[v] == 0
          mask = (1<<(1<<@arity[v]))-1
          @slot[v] = self.expand(v,@arity[v],@positive[v]&mask)
          return false if @slot[v] < 0
          queue[tail] = v; tail += 1
        edge = @link[edge]
    @work[2] = @count-@first
    tail == @nv

  -> candidate(values, words) (i64[] i64)
    j = 0
    while j < words
      live = -1 ## i64
      i = 0
      while i < @nt && live != 0
        v = @targets[i]; i += 1
        bits = values[@slot[v]*words+j] ## i64
        live &= @unit[v] > 0 ? bits : (bits ^ -1)
      if live != 0
        # The sign bit can be the only survivor in the last word.
        bit = 1 ## i64
        while (bit & live) == 0
          bit <<= 1
        model = i64[@nv]
        v = 1
        while v <= @nv
          model[v-1] = (values[@slot[v]*words+j]&bit) != 0 ? v : -v
          v += 1
        return model
      j += 1
    nil

  -> search
    total = 1<<(@first-2)
    batches = total > 64 ? total >> 6 : 1
    # Bound the packed register file to 64 MiB.
    words = 1
    while words < 64 && words < batches && 2*words*@count <= 8388608
      words *= 2
    @work[4] = words
    values = i64[words*@count]
    i = 1
    while i < @first && i < 8
      j = 0
      while j < words
        values[i*words+j] = i == 1 ? -1 : @masks[i-2]
        j += 1
      i += 1
    start = 0
    while start < batches
      return nil if clock_ms() >= @deadline
      i = 8
      while i < @first
        j = 0
        while j < words
          values[i*words+j] = (((start+j)>>(i-8))&1) != 0 ? -1 : 0
          j += 1
        i += 1
      wassat_table_eval(values,@program,@first,@count,words)
      start += words; @work[3] = start
      model = self.candidate(values,words)
      return model if model != nil
    nil

-> wassat_table_circuit(f, deadline, work)
  return nil if work.size < 6 || !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  nv = f["nvars"]; nc = f["flat_ncl"]
  return nil if nv < 1 || nv > 200000 || nc < 1 || nc > 4000000
  circuit = WassatTableCircuit.new(nv,deadline,work)
  if f["flat_lens"][0] > 5
    return nil unless circuit.word_circuit(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc)
  else
    return nil unless circuit.index(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc)
    return nil unless circuit.schedule
  candidate = circuit.search
  return nil if candidate == nil || !wassat_model_satisfies?(f,candidate)
  candidate

# All assignments to the unfixed primary inputs must fail the required
# disjunction. A survivor, timeout or incomplete table proves nothing.
-> wassat_table_refute(f, deadline, work)
  return false if work.size < 6 || f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if nv < 2 || nv > 20000 || nc < 2 || nc > 200000
  circuit = WassatTableCircuit.new(nv,deadline,work)
  return false unless circuit.ordered(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc)
  work[3] = 0
  return false if circuit.search != nil
  batches = work[0] > 6 ? 1 << (work[0]-6) : 1
  work[3] == batches

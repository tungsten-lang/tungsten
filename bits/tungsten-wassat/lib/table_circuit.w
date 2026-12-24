# Model search and exhaustive refutation for acyclic CNF circuits with up to
# four operands per definition. Try the first literal in each non-unit clause
# as its output. The clauses for that variable must force exactly one value on
# every row of its truth table. Variable numbers need not be topologically
# ordered. Only a candidate checked against the original CNF can produce SAT.
#
# Uses complemented edges (free NOT), structural hash-consing (CSE), cone-of-
# influence dead-code elimination, and linear-scan liveness register allocation
# so the packed 64-way bit-parallel working set stays L1-cache-resident.
use solver

# work records free inputs, gate definitions, operations after folding,
# 64-assignment batches evaluated, words per block and output assertions.
WASSAT_TABLE_OP_AND = 0
WASSAT_TABLE_OP_ANDN = 1
WASSAT_TABLE_OP_NOR = 2
WASSAT_TABLE_OP_XOR = 3
WASSAT_TABLE_OP_MUX = 4
WASSAT_TABLE_OP_MUX_NB = 5

# Packed 64-way bit-parallel evaluator over liveness-allocated physical
# registers. Each instruction in `exec` occupies 5 i32 slots:
#   [op, dst, a, b, sel]
-> wassat_table_eval_exec(values, exec, n_exec, words) (i64[] i32[] i64 i64) i64
  s = 0 ## i64
  limit = n_exec * 5 ## i64
  while s < limit
    op = exec[s] ## i64
    dst = exec[s + 1] * words ## i64
    a = exec[s + 2] * words ## i64
    b = exec[s + 3] * words ## i64
    j = 0 ## i64
    if op == WASSAT_TABLE_OP_AND
      while j + 4 <= words
        values[dst + j] = values[a + j] & values[b + j]
        values[dst + j + 1] = values[a + j + 1] & values[b + j + 1]
        values[dst + j + 2] = values[a + j + 2] & values[b + j + 2]
        values[dst + j + 3] = values[a + j + 3] & values[b + j + 3]
        j += 4
      while j < words
        values[dst + j] = values[a + j] & values[b + j]
        j += 1
    elsif op == WASSAT_TABLE_OP_ANDN
      while j + 4 <= words
        values[dst + j] = values[a + j] & (-1 ^ values[b + j])
        values[dst + j + 1] = values[a + j + 1] & (-1 ^ values[b + j + 1])
        values[dst + j + 2] = values[a + j + 2] & (-1 ^ values[b + j + 2])
        values[dst + j + 3] = values[a + j + 3] & (-1 ^ values[b + j + 3])
        j += 4
      while j < words
        values[dst + j] = values[a + j] & (-1 ^ values[b + j])
        j += 1
    elsif op == WASSAT_TABLE_OP_NOR
      while j + 4 <= words
        values[dst + j] = -1 ^ (values[a + j] | values[b + j])
        values[dst + j + 1] = -1 ^ (values[a + j + 1] | values[b + j + 1])
        values[dst + j + 2] = -1 ^ (values[a + j + 2] | values[b + j + 2])
        values[dst + j + 3] = -1 ^ (values[a + j + 3] | values[b + j + 3])
        j += 4
      while j < words
        values[dst + j] = -1 ^ (values[a + j] | values[b + j])
        j += 1
    elsif op == WASSAT_TABLE_OP_XOR
      while j + 4 <= words
        values[dst + j] = values[a + j] ^ values[b + j]
        values[dst + j + 1] = values[a + j + 1] ^ values[b + j + 1]
        values[dst + j + 2] = values[a + j + 2] ^ values[b + j + 2]
        values[dst + j + 3] = values[a + j + 3] ^ values[b + j + 3]
        j += 4
      while j < words
        values[dst + j] = values[a + j] ^ values[b + j]
        j += 1
    elsif op == WASSAT_TABLE_OP_MUX
      sel = exec[s + 4] * words ## i64
      while j + 4 <= words
        x0 = values[a + j] ## i64
        values[dst + j] = x0 ^ (values[sel + j] & (x0 ^ values[b + j]))
        x1 = values[a + j + 1] ## i64
        values[dst + j + 1] = x1 ^ (values[sel + j + 1] & (x1 ^ values[b + j + 1]))
        x2 = values[a + j + 2] ## i64
        values[dst + j + 2] = x2 ^ (values[sel + j + 2] & (x2 ^ values[b + j + 2]))
        x3 = values[a + j + 3] ## i64
        values[dst + j + 3] = x3 ^ (values[sel + j + 3] & (x3 ^ values[b + j + 3]))
        j += 4
      while j < words
        x = values[a + j] ## i64
        values[dst + j] = x ^ (values[sel + j] & (x ^ values[b + j]))
        j += 1
    else
      sel = exec[s + 4] * words ## i64
      while j + 4 <= words
        x0 = values[a + j] ## i64
        values[dst + j] = x0 ^ (values[sel + j] & (x0 ^ (-1 ^ values[b + j])))
        x1 = values[a + j + 1] ## i64
        values[dst + j + 1] = x1 ^ (values[sel + j + 1] & (x1 ^ (-1 ^ values[b + j + 1])))
        x2 = values[a + j + 2] ## i64
        values[dst + j + 2] = x2 ^ (values[sel + j + 2] & (x2 ^ (-1 ^ values[b + j + 2])))
        x3 = values[a + j + 3] ## i64
        values[dst + j + 3] = x3 ^ (values[sel + j + 3] & (x3 ^ (-1 ^ values[b + j + 3])))
        j += 4
      while j < words
        x = values[a + j] ## i64
        values[dst + j] = x ^ (values[sel + j] & (x ^ (-1 ^ values[b + j])))
        j += 1
    s += 5
  0

# Evaluate the full un-compacted program on a single assignment (1 word per
# node) to reconstruct all original variable values once a SAT lane hits.
-> wassat_table_eval_one(vals, prog, first, count) (i64[] i32[] i64 i64) i64
  r = first ## i64
  while r < count
    p = r * 4 ## i64
    kind = prog[p] ## i64
    la = prog[p + 1] ## i64
    lb = prog[p + 2] ## i64
    va = vals[la >> 1] ## i64
    if (la & 1) != 0
      va = -1 ^ va
    vb = vals[lb >> 1] ## i64
    if (lb & 1) != 0
      vb = -1 ^ vb
    if kind == 0
      vals[r] = va & vb
    elsif kind == 1
      vals[r] = va ^ vb
    else
      ls = prog[p + 3] ## i64
      vs = vals[ls >> 1] ## i64
      if (ls & 1) != 0
        vs = -1 ^ vs
      vals[r] = va ^ (vs & (va ^ vb))
    r += 1
  0

+ WassatTableCircuit
  -> new(@nv, @deadline, @work)
    n = @nv + 1
    nt_cap = @nv + 65
    @unit = i8[nt_cap]; @positive = i32[n]; @negative = i32[n]
    @arity = i32[n]; @args = i32[4 * n]; @pending = i32[n]
    @head = i32[n]; @link = i32[4 * n]
    @slot = i32[nt_cap]; @targets = i32[nt_cap]; @nt = 0
    @count = 2; @first = 2
    @cap = 8 * n + 64
    @program = i32[4 * @cap]
    @cse = {}
    @exec = i32[0]; @n_exec = 0; @nregs = 2
    @treg = i32[0]; @tinv = i8[0]
    @masks = i64[6]; i = 0
    while i < 64
      k = 0
      while k < 6
        @masks[k] |= 1 << i if (i & (1 << k)) != 0
        k += 1
      i += 1

  # Reset program buffer when schedule_words needs a larger capacity.
  -> reserve_program(cap) (i64)
    if cap > @cap
      @cap = cap
      @program = i32[4 * @cap]
    0

  # Complemented-edge node constructors: literal `2*r` is register `r`,
  # `2*r + 1` is `~r`. Literal 0 is const 0, literal 1 is const 1.
  -> mk_and(a, b) (i64 i64) i64
    return 0 if a == 0 || b == 0 || a == (b ^ 1)
    return b if a == 1
    return a if b == 1
    return a if a == b
    if a > b
      t = a; a = b; b = t
    key = (a << 24) | b
    hit = @cse[key]
    return hit if hit != nil
    return -1 if @count >= @cap
    r = @count
    p = r * 4
    @program[p] = 0; @program[p + 1] = a; @program[p + 2] = b; @program[p + 3] = 0
    @count += 1
    lit = r << 1
    @cse[key] = lit
    lit

  -> mk_or(a, b) (i64 i64) i64
    r = self.mk_and(a ^ 1, b ^ 1)
    r < 0 ? -1 : (r ^ 1)

  -> mk_xor(a, b) (i64 i64) i64
    return b if a == 0
    return a if b == 0
    return b ^ 1 if a == 1
    return a ^ 1 if b == 1
    return 0 if a == b
    return 1 if a == (b ^ 1)
    inv = (a & 1) ^ (b & 1)
    a0 = a & (-2); b0 = b & (-2)
    if a0 > b0
      t = a0; a0 = b0; b0 = t
    key = (1 << 48) | (a0 << 24) | b0
    hit = @cse[key]
    return hit ^ inv if hit != nil
    return -1 if @count >= @cap
    r = @count
    p = r * 4
    @program[p] = 1; @program[p + 1] = a0; @program[p + 2] = b0; @program[p + 3] = 0
    @count += 1
    lit = r << 1
    @cse[key] = lit
    lit ^ inv

  -> mk_mux(s, a, b) (i64 i64 i64) i64
    return a if a == b || s == 0
    return b if s == 1
    if (s & 1) != 0
      s = s ^ 1
      t = a; a = b; b = t
    return self.mk_and(s, b) if a == 0
    return self.mk_or(s ^ 1, b) if a == 1
    return self.mk_and(s ^ 1, a) if b == 0
    return self.mk_or(s, a) if b == 1
    return self.mk_xor(s, a) if a == (b ^ 1)
    inv = a & 1
    a0 = a ^ inv; b0 = b ^ inv
    key = (2 << 48) | ((s >> 1) << 34) | ((a0 >> 1) << 17) | b0
    hit = @cse[key]
    if hit != nil && @program[(hit >> 1) * 4] == 2 && @program[(hit >> 1) * 4 + 1] == a0 && @program[(hit >> 1) * 4 + 2] == b0 && @program[(hit >> 1) * 4 + 3] == s
      return hit ^ inv
    return -1 if @count >= @cap
    r = @count
    p = r * 4
    @program[p] = 2; @program[p + 1] = a0; @program[p + 2] = b0; @program[p + 3] = s
    @count += 1
    lit = r << 1
    @cse[key] = lit
    lit ^ inv

  # Dead-code elimination from @targets and linear-scan liveness register
  # allocation over physical slots >= @first (0..@first-1 stay pinned).
  -> compile_exec
    live = i8[@count]
    i = 0
    while i < @nt
      r = @slot[@targets[i]] >> 1
      live[r] = 1 if r >= @first
      i += 1
    r = @count - 1
    while r >= @first
      if live[r] != 0
        p = r * 4
        ua = @program[p + 1] >> 1
        ub = @program[p + 2] >> 1
        live[ua] = 1 if ua >= @first
        live[ub] = 1 if ub >= @first
        if @program[p] == 2
          us = @program[p + 3] >> 1
          live[us] = 1 if us >= @first
      r -= 1
    n_live = 0
    r = @first
    while r < @count
      n_live += 1 if live[r] != 0
      r += 1
    # Record last use index for each live virtual register; target outputs stay
    # alive until the end of the program (n_live).
    last_use = i32[@count]
    idx = 0
    r = @first
    while r < @count
      if live[r] != 0
        p = r * 4
        ua = @program[p + 1] >> 1
        ub = @program[p + 2] >> 1
        last_use[ua] = idx if ua >= @first
        last_use[ub] = idx if ub >= @first
        if @program[p] == 2
          us = @program[p + 3] >> 1
          last_use[us] = idx if us >= @first
        idx += 1
      r += 1
    i = 0
    while i < @nt
      tr = @slot[@targets[i]] >> 1
      last_use[tr] = n_live if tr >= @first
      i += 1
    reg_map = i32[@count]
    i = 0
    while i < @first
      reg_map[i] = i
      i += 1
    free_stk = i32[n_live + 1]
    free_top = 0
    nregs = @first
    @exec = i32[5 * n_live]
    @n_exec = n_live
    idx = 0
    ep = 0
    r = @first
    while r < @count
      if live[r] != 0
        p = r * 4
        kind = @program[p]
        la = @program[p + 1]
        lb = @program[p + 2]
        ls = @program[p + 3]
        ra = reg_map[la >> 1]
        rb = reg_map[lb >> 1]
        rs = kind == 2 ? reg_map[ls >> 1] : 0
        sa = la & 1
        sb = lb & 1
        # Allocate destination register before freeing current operands so we
        # never alias dst with an operand in the same instruction.
        dst = 0
        if free_top > 0
          free_top -= 1
          dst = free_stk[free_top]
        else
          dst = nregs
          nregs += 1
        reg_map[r] = dst
        if kind == 0
          if sa == 0 && sb == 0
            @exec[ep] = WASSAT_TABLE_OP_AND
            @exec[ep + 1] = dst; @exec[ep + 2] = ra; @exec[ep + 3] = rb; @exec[ep + 4] = 0
          elsif sa == 0 && sb == 1
            @exec[ep] = WASSAT_TABLE_OP_ANDN
            @exec[ep + 1] = dst; @exec[ep + 2] = ra; @exec[ep + 3] = rb; @exec[ep + 4] = 0
          elsif sa == 1 && sb == 0
            @exec[ep] = WASSAT_TABLE_OP_ANDN
            @exec[ep + 1] = dst; @exec[ep + 2] = rb; @exec[ep + 3] = ra; @exec[ep + 4] = 0
          else
            @exec[ep] = WASSAT_TABLE_OP_NOR
            @exec[ep + 1] = dst; @exec[ep + 2] = ra; @exec[ep + 3] = rb; @exec[ep + 4] = 0
        elsif kind == 1
          @exec[ep] = WASSAT_TABLE_OP_XOR
          @exec[ep + 1] = dst; @exec[ep + 2] = ra; @exec[ep + 3] = rb; @exec[ep + 4] = 0
        else
          @exec[ep] = sb == 0 ? WASSAT_TABLE_OP_MUX : WASSAT_TABLE_OP_MUX_NB
          @exec[ep + 1] = dst; @exec[ep + 2] = ra; @exec[ep + 3] = rb; @exec[ep + 4] = rs
        ua = la >> 1
        ub = lb >> 1
        if ua >= @first && last_use[ua] == idx
          free_stk[free_top] = ra; free_top += 1; last_use[ua] = -1
        if ub >= @first && last_use[ub] == idx
          free_stk[free_top] = rb; free_top += 1; last_use[ub] = -1
        if kind == 2
          us = ls >> 1
          if us >= @first && last_use[us] == idx
            free_stk[free_top] = rs; free_top += 1; last_use[us] = -1
        ep += 5
        idx += 1
      r += 1
    @nregs = nregs
    @treg = i32[@nt]
    @tinv = i8[@nt]
    i = 0
    while i < @nt
      v = @targets[i]
      sl = @slot[v]
      @treg[i] = reg_map[sl >> 1]
      want_one = @unit[v] > 0 ? 1 : 0
      # We need (val[treg] ^ (sl & 1)) == want_one, i.e. val[treg] == (want_one ^ (sl & 1)).
      # tinv[i] == 1 means we want val[treg] == 0 (invert bits before ANDing into live).
      @tinv[i] = (want_one ^ (sl & 1)) == 0 ? 1 : 0
      i += 1
    @work[2] = @n_exec
    0

  # The low sixteen bits of a mask enumerate all possible rows. A clause
  # forces its leading literal exactly where all its other literals fail.
  -> index(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    return false if cl.size < nc || cs.size < nc
    c = 0; p = 0
    while c < nc
      return false if (c & 4095) == 0 && clock_ms() >= @deadline
      return false if cs[c] != p || cl[c] < 1 || cl[c] > 5 || p + cl[c] > ls.size
      last = p + cl[c]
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
          while i < @arity[v] && @args[4 * v + i] != u
            i += 1
          if i == @arity[v]
            return false if i == 4
            edge = 4 * v + i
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
  # the omitted output for each row. Input and output widths may differ.
  -> word_tables(ls, cs, cl, nc, in_w, out_w, names, tables, gates) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[] i64) bool
    total_w = in_w + out_w
    in_size = 1 << in_w
    out_size = 1 << out_w
    block = in_size * (out_size - 1)
    seen = i32[in_size * out_size]
    counts = i32[in_size]
    g = 0
    last = @nv - gates * out_w
    while g < gates
      return false if clock_ms() >= @deadline
      start = g * block
      return false if cl[start] != total_w
      j = 0
      while j < total_w
        v = ls[cs[start] + j].abs
        if j < in_w
          return false if v < 1 || v > last
        else
          return false unless v == last + 1 + j - in_w
        names[total_w * g + j] = v
        j += 1
      i = 0
      while i < in_size
        counts[i] = 0
        i += 1
      i = 0
      while i < block
        c = start + i
        return false if cl[c] != total_w
        key = 0
        j = 0
        while j < total_w
          lit = ls[cs[c] + j]
          return false if lit.abs != names[total_w * g + j]
          key = 2 * key + (lit < 0 ? 1 : 0)
          j += 1
        return false if seen[key] == g + 1
        seen[key] = g + 1
        row = key >> out_w
        counts[row] += 1
        # For out_w >= 2 the XOR of the complete output alphabet is 0.
        tables[g * in_size + row] ^= key & (out_size - 1)
        i += 1
      i = 0
      while i < in_size
        return false if counts[i] != out_size - 1
        i += 1
      last += out_w
      g += 1
    c = gates * block
    while c < nc
      return false if cl[c] != 1
      lit = ls[cs[c]]
      @unit[lit.abs] = lit > 0 ? 1 : -1
      c += 1
    true

  # Follow the asserted outputs backwards. Free inputs outside these
  # cones can be set arbitrarily. Still evaluate all gates so the
  # resulting assignment covers the original formula.
  -> schedule_words(in_w, out_w, names, tables, gates) (i64 i64 i32[] i32[] i64) bool
    total_w = in_w + out_w
    live = i8[@nv + 1]
    inputs = @nv - gates * out_w
    v = inputs + 1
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
      off = g * total_w
      j = 0
      while j < out_w && live[names[off + in_w + j]] == 0
        j += 1
      if j < out_w
        j = 0
        while j < in_w
          live[names[off + j]] = 1
          j += 1
    v = 1
    while v <= inputs
      if @unit[v] == 1
        @slot[v] = 1
      elsif @unit[v] == 0 && live[v] != 0
        return false if @count >= 66
        @slot[v] = @count << 1
        @count += 1
      v += 1
    @first = @count
    @work[0] = @first - 2
    @work[1] = gates
    @work[5] = @nt
    in_size = 1 << in_w
    self.reserve_program(in_size * gates * out_w + @first + 64)
    tmp = i32[in_size]
    g = 0
    while g < gates
      off = g * total_w
      j = 0
      while j < out_w
        i = 0
        while i < in_size
          tmp[i] = (tables[g * in_size + i] >> (out_w - 1 - j)) & 1
          i += 1
        k = in_w
        while k > 0
          k -= 1
          x = @slot[names[off + k]]
          i = 0
          while i < (1 << k)
            a = tmp[2 * i]; b = tmp[2 * i + 1]
            res = self.mk_mux(x, a, b)
            return false if res < 0
            tmp[i] = res
            i += 1
        @slot[names[off + in_w + j]] = tmp[0]
        j += 1
      g += 1
    self.compile_exec
    true

  -> word_circuit(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    total_w = cl[0]
    return false if total_w < 4 || total_w > 16
    count = nc
    while count > 0 && cl[count - 1] == 1
      count -= 1
    return false if count == nc || count == 0
    in_w = 0; out_w = 0; gates = 0
    try_w = 0
    while try_w <= 8
      ow = try_w == 0 ? ((total_w & 1) == 0 ? total_w / 2 : 0) : try_w
      iw = total_w - ow
      if ow >= 2 && ow <= 8 && iw >= 2 && iw <= 8
        gsize = (1 << iw) * ((1 << ow) - 1)
        g = count / gsize
        if g >= 1 && g * gsize == count && g * ow < @nv
          last = @nv - g * ow
          if ls[cs[0] + iw].abs == last + 1 && ls[cs[0] + total_w - 1].abs == last + ow
            in_w = iw; out_w = ow; gates = g
            break
      try_w += 1
    return false if gates == 0
    names = i32[gates * total_w]
    tables = i32[gates * (1 << in_w)]
    return false unless self.word_tables(ls, cs, cl, nc, in_w, out_w, names, tables, gates)
    self.schedule_words(in_w, out_w, names, tables, gates)

  # In an ordered circuit, the first literal defines the highest
  # variable of a clause. Either the last variable is fixed by a unit
  # (and its opposite literal guards the assertion disjunction), or
  # there is no unit on @nv and one or more wide (>5-lit) clauses serve
  # directly as required assertion disjunctions.
  -> ordered(ls, cs, cl, nc) (i64[] i64[] i64[] i64) bool
    return false if cl.size < nc || cs.size < nc
    polarity = i8[@nv + 1]
    assertion = 0
    c = 0
    while c < nc
      p = cs[c]
      return false if p < 0 || cl[c] < 1 || p + cl[c] > ls.size
      if cl[c] == 1 && ls[p].abs == @nv
        assertion = ls[p]
      c += 1
    target = -1
    bare = i32[64]
    n_bare = 0
    c = 0
    while c < nc
      p = cs[c]
      w = cl[c]
      last = p + w
      if assertion == 0 && w > 5
        return false if w > 64 || n_bare >= 64
        bare[n_bare] = c
        n_bare += 1
      else
        y = ls[p]; v = y.abs; p += 1
        return false if v < 1 || v > @nv
        if assertion != 0 && v == @nv
          target = c if y == -assertion && p < last && w <= 64
        elsif p == last
          @unit[v] = y > 0 ? 1 : -1
        else
          mask = 65535
          while p < last
            x = ls[p]; u = x.abs; p += 1
            return false if u < 1 || u >= v
            polarity[u] |= x > 0 ? 1 : 2
            j = 0
            while j < @arity[v] && @args[4 * v + j] != u
              j += 1
            if j == @arity[v]
              return false if j >= 4
              @args[4 * v + j] = u
              @arity[v] += 1
            mask &= x < 0 ? @masks[j] : (-1 ^ @masks[j])
          if y > 0
            @positive[v] |= mask
          else
            @negative[v] |= mask
      c += 1
    if assertion != 0
      return false if target < 0
      j = 1
      while j < cl[target]
        x = ls[cs[target] + j]
        return false if x.abs < 1 || x.abs >= @nv
        polarity[x.abs] |= x > 0 ? 1 : 2
        j += 1
    else
      return false if n_bare == 0
      bi = 0
      while bi < n_bare
        tc = bare[bi]
        j = 0
        while j < cl[tc]
          x = ls[cs[tc] + j]
          return false if x.abs < 1 || x.abs > @nv
          polarity[x.abs] |= x > 0 ? 1 : 2
          j += 1
        bi += 1
    v_lim = assertion != 0 ? @nv - 1 : @nv
    v = 1
    while v <= v_lim
      if @arity[v] == 0
        if @unit[v] != 0
          @slot[v] = @unit[v] > 0 ? 1 : 0
        else
          return false if @count >= 38
          @slot[v] = @count << 1
          @count += 1
      elsif @unit[v] != 0
        return false
      v += 1
    @first = @count
    @work[0] = @first - 2
    @work[1] = v_lim
    v = 1
    while v <= v_lim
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
        mask = (1 << (1 << @arity[v])) - 1
        @slot[v] = self.expand(v, @arity[v], pos & mask)
        return false if @slot[v] < 0
      else
        @work[1] -= 1
      v += 1
    if assertion != 0
      result = 0
      j = 1
      while j < cl[target]
        x = ls[cs[target] + j]
        bit = @slot[x.abs]
        bit = bit ^ 1 if x < 0
        result = self.mk_or(result, bit)
        return false if result < 0
        j += 1
      @slot[@nv] = result
      @unit[@nv] = 1
      @targets[0] = @nv
      @nt = 1
      @work[5] = 1
    else
      bi = 0
      while bi < n_bare
        tc = bare[bi]
        result = 0
        j = 0
        while j < cl[tc]
          x = ls[cs[tc] + j]
          bit = @slot[x.abs]
          bit = bit ^ 1 if x < 0
          result = self.mk_or(result, bit)
          return false if result < 0
          j += 1
        tv = @nv + 1 + bi
        @slot[tv] = result
        @unit[tv] = 1
        @targets[bi] = tv
        bi += 1
      @nt = n_bare
      @work[5] = n_bare
    self.compile_exec
    true

  # True when a 4-bit truth table over 2 variables is a constant or single literal.
  -> table2_literal?(t) (i64) bool
    t == 0 || t == 15 || t == 10 || t == 5 || t == 12 || t == 3

  # Extract 0-cofactor (lo) and 1-cofactor (hi) of a 2^width-bit table wrt bit k,
  # packed as (hi << 16) | lo.
  -> cofactor_pair(table, width, k) (i64 i64 i64) i64
    half = 1 << (width - 1)
    step = 1 << k
    lo = 0; hi = 0; p = 0; bit = 0
    while bit < half
      lo |= ((table >> p) & 1) << bit
      hi |= ((table >> (p + step)) & 1) << bit
      bit += 1
      p += 1
      p += step if (p & step) != 0
    (hi << 16) | lo

  # Shannon expansion with constant propagation, cofactor variable selection
  # (prioritizing vacuous, linear/XOR, absorbing AND/OR, and MUX selectors),
  # and complemented-edge folding.
  -> expand_slots(s0, s1, s2, s3, width, table) (i64 i64 i64 i64 i64 i64) i64
    return 0 if table == 0
    return 1 if table == (1 << (1 << width)) - 1
    return -1 if width == 0
    if width == 1
      return table == 2 ? s0 : (s0 ^ 1)
    half = 1 << (width - 1)
    mask = (1 << half) - 1
    best_k = width - 1
    best_pri = 0
    best_lo = 0
    best_hi = 0
    k = 0
    while k < width
      xk = k == 0 ? s0 : (k == 1 ? s1 : (k == 2 ? s2 : s3))
      pair = self.cofactor_pair(table, width, k)
      lo = pair & 65535
      hi = pair >> 16
      pri = 1
      if xk == 0 || xk == 1 || lo == hi
        pri = 5
      elsif (lo ^ hi) == mask
        pri = 4
      elsif lo == 0 || hi == 0 || lo == mask || hi == mask
        pri = 3
      elsif width == 3 && self.table2_literal?(lo) && self.table2_literal?(hi)
        pri = 2
      if pri > best_pri
        best_pri = pri; best_k = k; best_lo = lo; best_hi = hi
        break if pri == 5
      k += 1
    x = best_k == 0 ? s0 : (best_k == 1 ? s1 : (best_k == 2 ? s2 : s3))
    n0 = best_k == 0 ? s1 : s0
    n1 = best_k <= 1 ? s2 : s1
    n2 = best_k <= 2 ? s3 : s2
    return self.expand_slots(n0, n1, n2, 0, width - 1, best_lo) if x == 0 || best_lo == best_hi
    return self.expand_slots(n0, n1, n2, 0, width - 1, best_hi) if x == 1
    a = self.expand_slots(n0, n1, n2, 0, width - 1, best_lo)
    return -1 if a < 0
    if (best_lo ^ best_hi) == mask
      return self.mk_xor(x, a)
    b = self.expand_slots(n0, n1, n2, 0, width - 1, best_hi)
    return -1 if b < 0
    self.mk_mux(x, a, b)

  -> expand(v, width, table) (i64 i64 i64) i64
    s0 = width > 0 ? @slot[@args[4 * v]] : 0
    s1 = width > 1 ? @slot[@args[4 * v + 1]] : 0
    s2 = width > 2 ? @slot[@args[4 * v + 2]] : 0
    s3 = width > 3 ? @slot[@args[4 * v + 3]] : 0
    self.expand_slots(s0, s1, s2, s3, width, table)

  -> schedule
    queue = i32[@nv]; tail = 0
    v = 1
    while v <= @nv
      if @arity[v] == 0
        if @unit[v] == 0
          # Slots 0 and 1 hold constants, followed by up to 32 free inputs.
          return false if @count >= 34
          @slot[v] = @count << 1; @count += 1
        else
          @slot[v] = @unit[v] > 0 ? 1 : 0
        queue[tail] = v; tail += 1
      else
        return false if (@positive[v] ^ @negative[v]) != 65535
        @pending[v] = @arity[v]
        if @unit[v] != 0
          @targets[@nt] = v; @nt += 1
      v += 1
    @first = @count
    @work[0] = @first - 2; @work[1] = @nv - tail; @work[5] = @nt
    return false if @work[1] == 0
    i = 0
    while i < tail
      return false if (i & 4095) == 0 && clock_ms() >= @deadline
      edge = @head[queue[i]]; i += 1
      while edge != 0
        v = edge >> 2
        @pending[v] -= 1
        if @pending[v] == 0
          mask = (1 << (1 << @arity[v])) - 1
          @slot[v] = self.expand(v, @arity[v], @positive[v] & mask)
          return false if @slot[v] < 0
          queue[tail] = v; tail += 1
        edge = @link[edge]
    return false unless tail == @nv
    self.compile_exec
    true

  -> candidate(values, words) (i64[] i64)
    j = 0
    while j < words
      live = -1 ## i64
      i = 0
      while i < @nt && live != 0
        bits = values[@treg[i] * words + j] ## i64
        live &= @tinv[i] == 0 ? bits : (bits ^ -1)
        i += 1
      if live != 0
        # Reconstruct all @nv original variables for this single winning lane.
        bit = 1 ## i64
        while (bit & live) == 0
          bit <<= 1
        one = i64[@count]
        one[1] = -1
        k = 2
        while k < @first
          one[k] = (values[k * words + j] & bit) != 0 ? -1 : 0
          k += 1
        wassat_table_eval_one(one, @program, @first, @count)
        model = i64[@nv]
        v = 1
        while v <= @nv
          sl = @slot[v]
          val = one[sl >> 1]
          val = -1 ^ val if (sl & 1) != 0
          model[v - 1] = val != 0 ? v : -v
          v += 1
        return model
      j += 1
    nil

  -> search(mix = false)
    n_in = @first - 2
    batches = n_in <= 6 ? 1 : (n_in <= 40 ? (1 << (n_in - 6)) : (1 << 34))
    # Bound the packed register file to 64 MiB (with register allocation,
    # @nregs is typically ~100-200 so 64 words fits comfortably inside L1).
    words = 1
    while words < 64 && words < batches && 2 * words * @nregs <= 8388608
      words *= 2
    @work[4] = words
    values = i64[words * @nregs]
    i = 1
    while i < @first && i < 8
      j = 0
      while j < words
        values[i * words + j] = i == 1 ? -1 : @masks[i - 2]
        j += 1
      i += 1
    # For SAT search: <=26 inputs run purely sequentially; 27..32 inputs
    # interleave sequential and bijective mixed probes; >32 inputs use
    # SplitMix64 so upper primary inputs are not frozen at 0.
    use_splitmix = mix && n_in > 32
    use_interleave = mix && n_in > 26 && n_in <= 32
    bmask = batches - 1
    start = 0
    while start < batches
      return nil if clock_ms() >= @deadline
      if use_splitmix
        j = 0
        while j < words
          z = (start + j + 1) * 7046029254386353131 ## i64
          z = (z ^ ((z >> 30) & 17179869183)) * -4658895280553007687
          z = (z ^ ((z >> 27) & 137438953471)) * -7723592293110705685
          z = z ^ ((z >> 31) & 8589934591)
          i = 8
          while i < @first
            values[i * words + j] = ((z >> (i - 8)) & 1) != 0 ? -1 : 0
            i += 1
          j += 1
      elsif use_interleave
        j = 0
        while j < words
          if (j & 1) == 0
            seq = (start + j) >> 1
            i = 8
            while i < @first
              values[i * words + j] = ((seq >> (i - 8)) & 1) != 0 ? -1 : 0
              i += 1
          else
            idx = (((start + j) >> 1) * 7046029254386353131) & bmask ## i64
            idx = (idx ^ (idx >> 17)) & bmask
            i = 8
            while i < @first
              values[i * words + j] = ((idx >> (i - 8)) & 1) != 0 ? -1 : 0
              i += 1
          j += 1
      else
        i = 8
        while i < @first
          j = 0
          while j < words
            values[i * words + j] = (((start + j) >> (i - 8)) & 1) != 0 ? -1 : 0
            j += 1
          i += 1
      wassat_table_eval_exec(values, @exec, @n_exec, words)
      start += words; @work[3] = start
      model = self.candidate(values, words)
      return model if model != nil
    nil

-> wassat_table_circuit(f, deadline, work)
  return nil if work.size < 6 || !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  nv = f["nvars"]; nc = f["flat_ncl"]
  return nil if nv < 1 || nv > 200000 || nc < 1 || nc > 4000000
  circuit = WassatTableCircuit.new(nv, deadline, work)
  if f["flat_lens"][0] > 5
    return nil unless circuit.word_circuit(f["flat_lits"], f["flat_offs"], f["flat_lens"], nc)
  else
    return nil unless circuit.index(f["flat_lits"], f["flat_offs"], f["flat_lens"], nc)
    return nil unless circuit.schedule
  candidate = circuit.search(true)
  return nil if candidate == nil || !wassat_model_satisfies?(f, candidate)
  candidate

# All assignments to the unfixed primary inputs must fail the required
# disjunction. A survivor, timeout or incomplete table proves nothing.
-> wassat_table_refute(f, deadline, work)
  return false if work.size < 6 || f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return false if nv < 2 || nv > 20000 || nc < 2 || nc > 200000
  circuit = WassatTableCircuit.new(nv, deadline, work)
  return false unless circuit.ordered(f["flat_lits"], f["flat_offs"], f["flat_lens"], nc)
  work[3] = 0
  return false if circuit.search(false) != nil
  batches = work[0] > 6 ? 1 << (work[0] - 6) : 1
  work[3] == batches

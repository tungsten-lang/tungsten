# Byte expressions propose equalities. Reprove both implications against
# the original CNF and earlier RUP additions, using only bounded case
# splits. This path needs no trust in the table decoder or its arithmetic.
use ../solver
use ../preprocess

+ Wassat
  # Called on a separate, propagation-only solver. At each decision
  # emit the complement of the failed left path. Under the parent prefix
  # that clause forces the other path. Temporary clauses need not enter
  # the solver's database: ignoring them can only weaken propagation.
  -> byte_rup_tree(row, n, split, pos, budget)
    return true if self.propagate >= 0
    while pos < split.size && self.value(split[pos]) != 0
      pos += 1
    return false if pos == split.size || budget[0] == 0
    budget[0] -= 1
    x = split[pos]
    level = @dlevel
    @trail_lim[level] = @tsize
    @dlevel += 1
    self.enqueue(x, -1)
    row[n] = 0-x
    left = self.byte_rup_tree(row, n+1, split, pos+1, budget)
    self.backjump(level)
    return false unless left
    self.drat_log_buf(row, 0, n+1, 0)
    @trail_lim[level] = @tsize
    @dlevel += 1
    self.enqueue(0-x, -1)
    row[n] = x
    right = self.byte_rup_tree(row, n+1, split, pos+1, budget)
    self.backjump(level)
    right

  # Return -1 on a root conflict, 1 for a proved clause, 0 for a miss.
  -> byte_rup_clause(a, b, split, row, budget)
    return -1 if !@ok || self.propagate >= 0
    return 1 if self.value(a) > 0 || (b != 0 && self.value(b) > 0)
    n = 0
    if self.value(a) == 0
      row[n] = a; n += 1
    if b != 0 && b != a && self.value(b) == 0
      row[n] = b; n += 1
    budget[0] = 4096
    # The last mismatch bit can already be forced true at the root.
    # Refuting that prefix closes the formula itself.
    return self.byte_rup_tree(row, 0, split, 0, budget) ? -1 : 0 if n == 0
    @trail_lim[0] = @tsize
    @dlevel = 1
    self.enqueue(0-row[0], -1)
    self.enqueue(0-row[1], -1) if n == 2
    ok = self.byte_rup_tree(row, n, split, 0, budget)
    self.backjump(0)
    return 0 unless ok
    self.drat_log_buf(row, 0, n, 0)
    ci = self.store_clause(row, n)
    self.enqueue(row[0], ci) if n == 1
    1

  -> byte_rup_finish(conflict)
    return false if !conflict && @ok && self.propagate < 0
    self.drat_log_buf(i64[1], 0, 0, 0)
    self.flush_proof_sinks
    true

  # The local solver only adds RUP clauses. Keeping the learned clauses
  # across the whole trace preserves every subsequent propagation.
  -> byte_rup_lines
    rows = []
    @drat.each -> (line)
      tokens = wassat_tokenize(line)
      if tokens[0] != "d"
        row = []; i = 0
        while i + 1 < tokens.size
          row.push(tokens[i].to_i)
          i += 1
        rows.push(row)
    rows

+ WassatByteDRAT
  -> new(formula, path)
    @nv = formula["nvars"]
    @top = @nv + 1
    @solver = Wassat.from_flat(@nv, wassat_raw_artifact(formula, @nv), 0, WASSAT_PROOF_DRAT)
    @solver.stream_proofs(nil, path)
    @status = 1
    @row = i64[66]; @budget = i64[1]
    @first = {}; @cuts = {}; @deps = {}
    @empty = []; @one = [1]

  -> close
    @solver.close_proof_sinks
    @solver.release_arenas

  # The affine oracle's miter has private variables. Instead prove each
  # parity directly, assuming just the supporting bits and a wrong output.
  # One proof per identical template suffices, with no new variables.
  -> parity_proof(flat, local, images, stop, deadline, m)
    s = Wassat.new(local[0], wassat_byte_region_clauses(flat, local), WASSAT_PROOF_DRAT, 0)
    s.set_stop_cell(stop); s.disable_walk; s.disable_inprocess; s.enable_fixed_caps
    begin
      facts = []; bit = 0
      while bit < 8
        support = []; i = 1
        while i <= 8
          support.push(i) if (((images[i] ^ images[0]) >> bit) & 1) == 1
          i += 1
        mask = 0
        while mask < (1 << support.size)
          return nil if wassat_byte_poll(m, stop, deadline) != 0
          expected = (images[0] >> bit) & 1
          a = []; i = 0
          while i < support.size
            x = (mask >> i) & 1
            expected ^= x
            a.push(x == 1 ? support[i] : 0-support[i]); i += 1
          out = local[3+bit]
          a.push(expected == 1 ? 0-out : out)
          r = s.solve_assuming_budget(a, 20000)
          return nil unless r["status"] == -1 && !r["core"].empty?
          fact = a.map -> (x) 0-x
          s.reset_query
          s.log_clause(fact); s.add_input_clause(fact)
          facts.push(fact)
          mask += 1
        bit += 1
      { "rows": s.byte_rup_lines, "facts": facts, "size": local[0] }
    ensure
      s.release_arenas

  -> region(proof, mapped)
    buf = i64[proof["size"]+1]
    proof["rows"].each -> (row)
      i = 0
      while i < row.size
        x = row[i]
        buf[i] = x > 0 ? mapped[x] : 0-mapped[0-x]; i += 1
      @solver.drat_log_buf(buf, 0, i, 0)
    proof["facts"].each -> (row)
      fact = row.map -> (x) x > 0 ? mapped[x] : 0-mapped[0-x]
      @solver.add_input_clause(fact)

  -> replay_units
    @solver.reset_query

  -> implication(a, b, split)
    return if @status != 1 || a == b || a == 0-@top || b == @top
    if a == @top
      @status = @solver.byte_rup_clause(b, 0, split, @row, @budget)
    else
      @status = @solver.byte_rup_clause(0-a, b == 0-@top ? 0 : b, split, @row, @budget)
    wassat_prof_note("byte_rup miss a=[a] b=[b] split=[split.join(",")]") if @status == 0

  -> merge(a, b, split)
    self.implication(a, b, split)
    self.implication(b, a, split)
    @status != 0

  -> congruence(m)
    i = 64
    while i < 64+3*m[8] && @status == 1
      @one[0] = m[i+2]
      self.merge(m[i], m[i+1], @one[0] == 0 ? @empty : @one)
      i += 3
    @status != 0

  -> cut(k, groups, p)
    return if @cuts.has_key?(k)
    xs = []; j = 0
    while j < groups[p+2]
      xs.push(groups[p+70+j])
      j += 1
    @cuts[k] = xs

  # In a parity cone prefer shallow wires from both sides. For a
  # function on one byte split on the wires of the common byte cut.
  -> signal(v, e, terms, parents)
    return true if @status < 0
    @deps[v] = parents
    signed = (e & 1) == 0 ? v : 0-v
    id = e / 2
    if id == 0
      other = 0-@top
    elsif @first.has_key?(id)
      other = @first[id]
    else
      @first[id] = signed
      return true
    xs = []
    if terms.size == 5 && @cuts.has_key?(terms[0])
      xs = @cuts[terms[0]]
    else
      seen = {}
      todo = [v, other.abs]; i = 0
      while i < todo.size && xs.size < 32
        x = todo[i]; i += 1
        if @deps.has_key?(x)
          @deps[x].each -> (y)
            if xs.size < 32 && !seen.has_key?(y.abs) && y.abs != @top
              seen[y.abs] = true
              xs.push(y.abs); todo.push(y.abs)
    self.merge(signed, other, xs)

  -> finish
    @status != 0 && @solver.byte_rup_finish(@status < 0)

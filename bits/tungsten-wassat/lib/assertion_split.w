# A wide assertion near the outputs of a circuit often collects failures
# of separate checks. Split the OR into cases, flatten each case's AND,
# and refute just the clauses feeding those literals. Dropping constraints
# weakens a case. A satisfiable projection says nothing about the input.
use circuit_sweep
use gate_closure
use solver
use preprocess
use projected_drat

+ WassatAssertionSplit
  -> new(f, @deadline, @work)
    @nv = f["nvars"]; @nc = f["flat_ncl"]; @nl = f["flat_nlits"]
    top = @nv+1
    @head = i32[top]; @link = i32[@nc+1]
    @output = i32[top]; @wide = i32[top]; @alias = i32[top]
    @block = i32[top]; @units = i32[top]; @next_unit = i32[top]
    @count = i32[top]; @visited = i32[top]; @round = 0; @extra = {}
    @seen = i32[top]; @queue = i32[top]; @size = 0
    @root = 0; @steps = 0

  # Bucket by largest variable, preserving clause order within a bucket.
  # Only the gates expanded in the cover require a known truth function.
  -> index(ls, cs, cl) (i64[] i64[] i64[]) bool
    return false if ls.size < @nl || cs.size < @nc || cl.size < @nc
    c = @nc; p = @nl
    while c > 0
      n = cl[c-1]
      return false if n < 1 || n > p || cs[c-1] != p-n
      start = p-n; v = 0; duplicate = false
      while p > start
        p -= 1; x = wassat_cs_abs(ls[p])
        return false if x < 1 || x > @nv
        if x > v
          v = x; duplicate = false
        elsif x == v
          duplicate = true
      return false if duplicate
      @link[c] = @head[v]; @head[v] = c
      c -= 1
    p == 0

  # A block starts with a fresh run of primary inputs. Include its
  # local unit constraints when there are many (e.g. arithmetic witnesses).
  # Also follow an input used in a unit-constrained parity definition,
  # which may tie a selector to a comparison in another block. These are
  # selection heuristics only. Every added row comes from the input.
  -> side_conditions(v, block, n, ls, cs, cl)
    @next_unit[v] = @units[block]; @units[block] = v
    @count[block] += 1
    c = @head[v]-1
    if n == 5 && cl[c] == 3
      p = cs[c]
      while p < cs[c]+3
        u = ls[p].abs
        if @head[u] == 0
          @extra[u] = [] unless @extra.has_key?(u)
          @extra[u].push(v)
        p += 1
    0

  # (y | !a | !b | ...) and each (!y | a), (!y | b), ... prove
  # y = AND(a,b,...). Signed y handles OR. Opposite binary pairs
  # prove a signed alias. Every substitution strictly decreases the
  # variable number, even if other clauses constrain the same output.
  -> decode(ls, cs, cl) (i64[] i64[] i64[]) bool
    return false unless index(ls, cs, cl)
    mark = i32[2*@nv+1]
    block = 0; v = 1
    while v <= @nv
      return false if (v & 8191) == 0 && clock_ms() >= @deadline
      c = @head[v]; n = 0; unit = false
      if c == 0
        block = v if v == 1 || @head[v-1] != 0
        @block[v] = block
      while c != 0
        n += 1
        if cl[c-1] == 1
          unit = true
        elsif cl[c-1] == 2
          p = cs[c-1]; x = ls[p]; y = ls[p+1]
          if wassat_cs_abs(x) == v
            y = x; x = ls[p+1]
          if mark[@nv-x] == 0-y
            @alias[v] = y < 0 ? x : 0-x
          mark[@nv+x] = y
        c = @link[c]
      side_conditions(v, block, n, ls, cs, cl) if unit
      c = @head[v]
      while c != 0
        if cl[c-1] > 2
          p = cs[c-1]; last = p+cl[c-1]; y = 0; negative = true
          while p < last
            x = ls[p]; p += 1
            y = x if wassat_cs_abs(x) == v
            negative = false if x > 0
          ok = true; p = cs[c-1]
          while p < last
            x = ls[p]; p += 1
            ok = false if x != y && mark[@nv-x] != 0-y
          if ok
            @wide[v] = c; @output[v] = y
          elsif negative && cl[c-1] >= 4 && v*4 >= 3*@nv && c > @root
            @root = c
        c = @link[c]
      v += 1
    @root != 0

  # sign=1 collects conjuncts, sign=-1 collects disjuncts via De Morgan.
  # Abort the entire attempt on overflow. A truncated OR is unsound.
  -> expand(x, sign, out, depth, ls, cs, cl)
    v = x.abs
    while @alias[v] != 0
      x = x < 0 ? 0-@alias[v] : @alias[v]
      v = x.abs
      @steps += 1
      return false if @steps > 1000000
    if depth >= 48 || @wide[v] == 0 || @output[v] != sign*x
      out.push(x)
      return out.size <= 128
    c = @wide[v]-1; p = cs[c]; last = p+cl[c]
    while p < last
      y = ls[p]; p += 1
      if y.abs != v
        return false unless expand(0-sign*y, sign, out, depth+1, ls, cs, cl)
    true

  -> cover(ls, cs, cl)
    return nil unless decode(ls, cs, cl)
    cases = []; c = @root-1
    p = cs[c]; last = p+cl[c]
    while p < last
      return nil unless expand(ls[p], -1, cases, 0, ls, cs, cl)
      p += 1
    cases

  -> enqueue(v) (i64) i64
    if @seen[v] == 0
      @seen[v] = 1
      @queue[@size] = v; @size += 1
    0

  -> inputs(v)
    if @extra.has_key?(v)
      @extra[v].each -> (t)
        enqueue(t)
    b = @block[v]
    if @count[b] >= 10 && @visited[b] != @round
      @visited[b] = @round
      u = @units[b]
      while u != 0
        enqueue(u)
        u = @next_unit[u]
    0

  -> collect(ls, cs, cl, totals) (i64[] i64[] i64[] i64[]) bool
    i = 0; nc = 0; nl = 0
    while i < @size
      v = @queue[i]; i += 1
      c = @head[v]
      inputs(v) if c == 0
      while c != 0
        nc += 1; nl += cl[c-1]
        p = cs[c-1]; last = p+cl[c-1]
        while p < last
          enqueue(wassat_cs_abs(ls[p])); p += 1
        c = @link[c]
      return false if @size > 200000 || nc > 900000 || nl > 3000000
    totals[0] = nc; totals[1] = nl
    true

  # Dense, injective renaming in input order. Copy whole clauses,
  # including each definition of an opaque or multiply defined node.
  -> copy_rows(ls, cs, cl, data, offs, lens) (i64[] i64[] i64[] i64[] i64[] i64[]) i64
    v = 1; id = 0; dst = 0; pos = 0
    while v <= @nv
      if @seen[v] != 0
        id += 1; @seen[v] = id
        c = @head[v]
        while c != 0
          offs[dst] = pos; lens[dst] = cl[c-1]; dst += 1
          p = cs[c-1]; last = p+cl[c-1]
          while p < last
            x = ls[p]; p += 1
            data[pos] = x < 0 ? 0-@seen[0-x] : @seen[x]
            pos += 1
          c = @link[c]
      v += 1
    id

  -> project(x, ls, cs, cl)
    @round += 1
    terms = []
    return nil unless expand(x, 1, terms, 0, ls, cs, cl)
    while @size > 0
      @size -= 1; @seen[@queue[@size]] = 0
    terms.each -> (y)
      enqueue(y.abs)
    totals = i64[2]
    return nil unless collect(ls, cs, cl, totals)
    nc = totals[0]; nl = totals[1]
    data = i64[nl+terms.size]; offs = i64[nc+terms.size+1]; lens = i64[nc+terms.size]
    return nil unless copy_rows(ls, cs, cl, data, offs, lens) == @size
    terms.each -> (y)
      data[nl] = y < 0 ? 0-@seen[0-y] : @seen[y]
      offs[nc] = nl; lens[nc] = 1; nc += 1; nl += 1
    offs[nc] = nl
    wassat_rewritten_cnf(@size, data, offs, lens, nc, nl)

  # Search just one rendering at a time. Keep both preprocessing and
  # CDCL bounded even on a candidate with an unrelated output clause.
  -> refute(g)
    return false if clock_ms() >= @deadline
    if env("WASSAT_GATE_CLOSURE") != "0"
      gc = wassat_gate_closure_lift(g, @deadline)
      g = gc["formula"] if gc != nil
    pre = WassatPreprocess.new(g["nvars"], [], WASSAT_PROOF_NONE, g)
    art = pre.run_light_flat(g, false)
    art = pre.run_heavy if art != nil && art["status"] == 0
    if art == nil || art["status"] != 0 || clock_ms() >= @deadline
      pre.release_arenas
      return art != nil && art["status"] == -1
    n = art["nvars"]
    kissat = (art["config"].kissat_search_pre_mask & 2) != 0
    s = kissat ? Wassat.from_flat_kissat(n, art) : Wassat.from_flat(n, art, 0)
    s.enable_chrono
    s.enable_shrink
    s.enable_target_stable_only
    s.enable_fixed_caps
    pre.release_arenas
    # A short slice returning UNKNOWN can mean the fixed arena retired.
    # Resume only after using the entire slice.
    limit = 20000
    r = s.solve_budget(limit)
    while r["status"] == 0 && r["conflicts"] == limit && limit < 2000000 && clock_ms() < @deadline
      limit += 20000
      r = s.solve_budget(20000)
    s.release_arenas
    @work[3] += r["conflicts"]; @work[4] += r["decisions"]; @work[5] += r["props"]
    r["status"] == -1

  # Retain the original rows. Each extra unit follows by propagation
  # from the branch literal. Keep the entire elimination derivation
  # so the checker can replay the lifted clauses on the original CNF.
  -> prove_case(g, x, proof)
    proof.start_case(x)
    pre = WassatPreprocess.new(g["nvars"], [], WASSAT_PROOF_DRAT, g)
    pre.enable_flat_proof_output
    art = pre.run_light_flat(g, false)
    art = pre.run_heavy if art != nil && art["status"] == 0
    if art == nil
      pre.release_arenas
      return false
    if art["drat_bpos"] > 0
      raise "cannot write projection prefix" unless wassat_append_bytes_n(proof.segment, art["drat_bytes"], art["drat_bpos"])
      z = ccall("w_value_free_w", art["drat_bytes"])
      art["drat_bytes"] = nil
      art["drat_bpos"] = 0
    status = art["status"]
    if status == 0
      s = Wassat.new(art["nvars"], [], WASSAT_PROOF_DRAT, 0, true)
      s.want_kissat_search if (art["config"].kissat_search_pre_mask & 2) != 0
      s.load_flat(art)
      s.enable_chrono
      s.enable_shrink
      s.enable_target_stable_only
      s.stream_proofs(nil, proof.segment)
      pre.release_arenas
      begin
        r = s.solve_budget(2000000)
        status = r["status"]
        @work[3] += r["conflicts"]; @work[4] += r["decisions"]; @work[5] += r["props"]
        s.flush_proof_sinks
      ensure
        s.close_proof_sinks
        s.release_arenas
    else
      pre.release_arenas
    return false unless status == -1
    proof.lift(@seen, @size)
    true

  -> solve(ls, cs, cl, automatic, proof = nil)
    cases = cover(ls, cs, cl)
    return false if cases == nil || cases.size == 0
    @work[0] = cases.size
    return false if automatic && cases.size <= cl[@root-1]
    i = 0
    while i < cases.size
      return false if clock_ms() >= @deadline
      g = project(cases[i], ls, cs, cl)
      return false if g == nil || (automatic && 2*g["nvars"] > @nv)
      @work[2] = g["nvars"] if @work[2] < g["nvars"]
      closed = proof == nil ? refute(g) : prove_case(g, cases[i], proof)
      wassat_prof_note("assertion_split case=[i] vars=[g["nvars"]] closed=[closed] total_conflicts=[@work[3]]")
      return false unless closed
      i += 1; @work[1] = i
    proof.clause if proof != nil
    true

# Work records cases, refutations, peak variables and the CDCL counters.
-> wassat_assertion_split(f, deadline, work, automatic = false, proof = nil)
  return false unless f.has_key?("flat_ncl") && work.size >= 6 && f["flat_lits_bits"] != 32
  nv = f["nvars"]; nc = f["flat_ncl"]; nl = f["flat_nlits"]
  return false if nv < 4 || nv > 1000000 || nc < 4 || nc > 4500000
  return false if nl < nc || nl > 15000000 || clock_ms() >= deadline
  worker = WassatAssertionSplit.new(f, deadline, work)
  worker.solve(f["flat_lits"], f["flat_offs"], f["flat_lens"], automatic, proof)

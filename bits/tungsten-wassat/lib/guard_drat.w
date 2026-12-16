# Prove each congruence merge in the original variables under the
# current control literals. The residual clauses and CDCL additions
# carry exactly the same prefix. Resolve it away on return from both
# children of each split.
use guard_closure
use projected_drat

+ WassatGuardClosure
  -> literal(code)
    (code & 1) == 0 ? code >> 1 : 0-(code >> 1)

  -> assumptions(depth)
    row = []; i = 0
    while i < depth
      row.push(0-literal(@trail[i])); i += 1
    row

  -> implication(a,b,pivot)
    return if a == @one+1 || b == @one
    row = @prefix
    row = row+[0-literal(a)] if a != @one
    row = row+[literal(b)] if b != @one+1
    @writer.row(row+[literal(pivot)]) if pivot > 1 && pivot < @one
    @writer.row(row)

  -> trace
    i = 0
    while i < @used
      a = @history[i]; b = @history[i+1]; pivot = @history[i+2]
      implication(a,b,pivot)
      implication(b,a,pivot)
      i += 3

  -> search_branch(info)
    @offs[info[0]] = info[1]
    core = {"nvars": @nv, "flat_lits": @data, "flat_offs": @offs, "flat_lens": @lens,
            "flat_ncl": info[0], "flat_nlits": info[1], "clauses": [], "boxed": false}
    # A collapsed clause may have two unassigned original wires that
    # now denote one literal. Emit every reduced clause before search.
    i = 0
    while i < info[0]
      p = @offs[i]; row = []
      while p < @offs[i+1]
        row.push(@data[p]); p += 1
      @writer.row(@prefix+row)
      i += 1
    @writer.start_case(0)
    solver = Wassat.new(@nv,[],WASSAT_PROOF_DRAT,0,true)
    solver.want_kissat_search
    solver.load_flat(wassat_raw_artifact(core,@nv))
    solver.disable_walk; solver.disable_inprocess
    solver.stream_proofs(nil,@writer.segment)
    begin
      r = solver.solve_budget(20000)
      return false unless r["status"] == -1
      solver.flush_proof_sinks
    ensure
      solver.close_proof_sinks
      solver.release_arenas
    @writer.lift(@identity,@nv,nil,nil,nil,0,@prefix)
    true

  -> certify_branch(f,depth)
    @prefix = assumptions(depth)
    trace
    if @st[1] == 0
      return false if clock_ms() >= @deadline || @st[0]*8 < @nv
      info = i64[5]
      rc = wassat_gc_rewrite_core(
        f["flat_lits"],f["flat_offs"],f["flat_lens"],@nc,@nv,@rep,
        @data,@offs,@lens,@mark,@stamp,@new_units,info,@st,@deadline)
      i = 0
      while i < @st[22]
        v = @new_units[i]
        @writer.row(@prefix+[(@rep[v] == @one ? v : 0-v)])
        i += 1
      if rc >= 0
        return false unless search_branch(info)
      elsif @st[1] == 0
        return false
    @writer.row(@prefix)
    @work[2] += 1
    true

  -> drat(f,writer)
    return false if @nv < 4 || @nv > 900000 || @nc < 4 || @nc > 3000000 || @nl < @nc || @nl > 9000000
    @writer = writer; @history = i32[3*@top]; @identity = i64[@top]; @record = 1
    i = 1
    while i <= @nv
      @identity[i] = i; i += 1
    solve(f)

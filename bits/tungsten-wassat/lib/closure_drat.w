# Replay the gate congruence closure before preprocessing the quotient.
use gate_closure
use projected_drat
use preprocess

+ WassatClosureDRAT
  -> new(@out,@nv,@deadline)
    @one = 2*(@nv+1)

  -> lit(c)
    (c & 1) == 0 ? c >> 1 : 0-(c >> 1)

  # Negative offsets encode the single pivot of a complementary
  # binary pair. Other supports contain the original gate inputs.
  -> inputs(st,p,xs)
    if p < 0
      xs.push(0-p)
    elsif p > 0
      j = 0
      while j < 4 && st[p+j] != 0
        x = st[p+j]
        xs.push(x) unless xs.include?(x)
        j += 1

  -> implication(a,b,xs)
    return if a == @one+1 || b == @one
    x = a == @one ? 0 : 0-lit(a)
    y = b == @one+1 ? 0 : lit(b)
    if xs.empty?
      if x == 0
        @out.clause(y)
      else
        @out.clause(x,y)
    else
      row = []
      row.push(x) if x != 0
      row.push(y) if y != 0
      @out.exclude_all(xs,0,row)

  # The representative of a literal at the time of a merge is
  # justified by earlier equivalences. Resolve on the two original
  # supports, then derive any units found during clause rewriting.
  -> replay(st,units,rep)
    p = WASSAT_GC_TRACE_START
    while p < st[25]
      xs = []
      inputs(st,st[p+2],xs)
      inputs(st,st[p+3],xs)
      implication(st[p],st[p+1],xs)
      implication(st[p+1],st[p],xs)
      p += 4
    st[25] = WASSAT_GC_TRACE_START
    i = 0
    while i < st[22]
      v = units[i]; i += 1
      @out.clause(rep[v] == @one ? v : 0-v)

  -> prove(f)
    # Large sparse gate networks benefit from the same bounded
    # elimination as the staged decision run. Prove the gate merges
    # first so that elimination can start from the smaller quotient.
    staged = wassat_long_elimination?(@nv,f["flat_ncl"],f["flat_nlits"])
    return false if !staged && f["flat_ncl"] > 6000000
    reduced = wassat_gate_closure_reduce(f,@deadline,false,false,false,self)
    return false if reduced == nil || reduced["rewritten"] != true || reduced["refuted"]
    core = reduced["formula"]
    ls = core["flat_lits"]; os = core["flat_offs"]; ns = core["flat_lens"]
    i = 0
    # Clauses can shrink when multiple wires get the same name.
    # Materialize the exact search premises in original numbering.
    while i < core["flat_ncl"]
      return false if (i & 8191) == 0 && clock_ms() >= @deadline
      p = os[i]; stop = p+ns[i]; i += 1
      row = []
      while p < stop
        row.push(ls[p]); p += 1
      @out.row(row)
    @out.flush
    work = reduced["work"]
    # Outside staged elimination, keep one arena for large quotients. Smaller
    # parity and multiplexer circuits benefit from elimination first.
    large = core["flat_ncl"] > 2000000
    heavy = !large && work[9]+work[10] > 0
    names = nil; size = @nv
    if staged || heavy
      pre = WassatPreprocess.new(@nv,[],WASSAT_PROOF_DRAT,core)
      pre.enable_flat_proof_output
      pre.force_full_pipeline
      if staged
        pre.forbid_elimination_growth
      else
        pre.set_budget(wassat_pre_light_ticks)
        pre.set_heavy_budget(wassat_pre_heavy_ticks,0)
      art = pre.run_light_flat(core)
      art = pre.run_heavy if art["status"] == 0
      if art["drat_bpos"] > 0
        @out.append(art["drat_bytes"],art["drat_bpos"])
      if art["status"] != 0
        pre.release_arenas
        return art["status"] == -1 && art["drat_bpos"] > 0
      if staged && art["fla_bits"] == 32 && art["fsynth"] != true && art["fncl"] > 0
        names = i32[@nv+1]
        size = wassat_pack_search(art,@nv,names)
      solver = Wassat.new(size,[],WASSAT_PROOF_DRAT,0,true)
      solver.want_kissat_search if staged || (art["config"].kissat_search_pre_mask & 2) != 0
      solver.load_flat(art)
      if names != nil
        stride = wassat_shift_stride(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],@nv)
        solver.enable_shifted_clauses(names,stride)
      unless staged
        solver.enable_shrink; solver.enable_target_stable_only
      pre.release_arenas
    else
      solver = Wassat.from_flat(@nv,wassat_raw_artifact(core,@nv),0,WASSAT_PROOF_DRAT)
    solver.enable_fixed_caps unless large || staged
    translate = names != nil || @out.compressed
    solver.stream_proofs(nil,translate ? @out.segment : @out.path)
    begin
      # Use the initial conflict budget of the raw scout before
      # switching to chronological backtracking on large inputs.
      probe = large && !staged
      while clock_ms() < @deadline
        solver.enable_chrono unless probe
        r = solver.solve_budget(probe ? 512 : (translate ? 20000 : 100000))
        probe = false
        if translate
          solver.flush_proof_sinks
          solver.close_proof_sinks
          @out.translate_segment(names,size,0,true)
          return @out.closed if r["status"] == -1
          return false if @out.closed
          raise "cannot reset search segment" unless write_file(@out.segment,"")
        if r["status"] == -1
          solver.flush_proof_sinks
          return true
        return false if r["status"] != 0
      false
    ensure
      solver.close_proof_sinks
      solver.release_arenas

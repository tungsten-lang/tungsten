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
      while j < 4 && st[p+j] > 0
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
  -> merges(st)
    p = WASSAT_GC_TRACE_START
    while p < st[25]
      xs = []
      inputs(st,st[p+2],xs)
      inputs(st,st[p+3],xs)
      implication(st[p],st[p+1],xs)
      implication(st[p+1],st[p],xs)
      p += 4
    st[25] = WASSAT_GC_TRACE_START
    st[27] = 0; st[28] = 0

  -> replay(st,units,rep,conflict)
    merges(st)
    i = 0
    while i < st[22]
      v = units[i]; i += 1
      @out.clause(rep[v] == @one ? v : 0-v)
    # A clause emptied under these equivalences and units. Close it
    # here, before the reducer replaces the formula with a dummy clash.
    @out.clause if conflict

  # Each odd assignment falsifies one clause of the even parity
  # relation over the signed output and the remaining inputs.
  -> parity(xs,i,row,odd,support)
    if i < xs.size
      parity(xs,i+1,row+[xs[i]],odd,support)
      parity(xs,i+1,row+[0-xs[i]],!odd,support)
    elsif odd
      @out.exclude_all(support,0,row)

  # Sweeping propagates through normalized gates. Equivalences alone
  # do not recover this propagation when two free XOR pins cancel.
  # Resolve on the original inputs of shortened XORs and the selector
  # of converted multiplexers. Ordinary ANDs only need a shorter row.
  -> prepare_sweep(st,ga,ng)
    merges(st)
    g = 0
    while g < ng
      ty = ga[0][g]; p = st[26]+4*g; n = ga[3][g]
      if (ty == 1 && st[p] != 0) || (ty == 2 && (st[p+1] == 0 || (n < 4 && st[p+n] != 0)))
        support = []
        inputs(st,p,support)
        y = lit(ga[1][g])
        row = [y]
        j = 0
        while j < n
          x = lit(ga[4][ga[2][g]+j])
          if ty == 1
            @out.exclude_all(support,0,[0-y,x]) unless support.empty?
            row.push(0-x)
          else
            row.push(x)
          j += 1
        if ty == 1
          @out.exclude_all(support,0,row)
        else
          parity(row,0,[],false,support)
      g += 1

  # Each nonzero entry branches on a literal of the gate cone. Emit
  # the refutation of the first child before using its forced opposite.
  -> branch(state,pos,path)
    c = state[pos]; pos += 1
    if c != 0
      path.push(0-lit(c))
      pos = branch(state,pos,path)
      @out.row(path)
      path.pop
      pos = branch(state,pos,path)
    pos

  -> swept(a,b,state)
    pos = 3
    2.times -> (sign)
      x = a ^ sign; y = b ^ sign
      if y == @one
        pos += 1
      else
        path = [0-lit(x)]
        path.push(lit(y)) unless y == @one+1
        pos = branch(state,pos,path)
        @out.row(path)
    raise "incomplete gate sweep" unless pos == state[2]

  # The probes only see the quotient. Prove those clauses first,
  # including short clauses produced by collapsing equivalent pins.
  -> probe(core,links)
    premises(core)
    solver = Wassat.from_flat(@nv,wassat_raw_artifact(core,@nv),0,WASSAT_PROOF_DRAT)
    solver.stream_proofs(nil,@out.segment)
    begin
      ok = solver.probe_root_links(links,@deadline)
      solver.flush_proof_sinks
    ensure
      solver.close_proof_sinks
      solver.release_arenas
    @out.translate_segment(nil,@nv,0,false)
    raise "cannot reset probe segment" unless write_file(@out.segment,"")
    ok

  -> prove(f)
    # Large sparse gate networks benefit from the same bounded
    # elimination as the staged decision run. Prove the gate merges
    # first so that elimination can start from the smaller quotient.
    staged = wassat_long_elimination?(@nv,f["flat_ncl"],f["flat_nlits"])
    return false if !staged && f["flat_ncl"] > 6000000
    sweep = env("WASSAT_GATE_SWEEP") == "1"
    probe = env("WASSAT_GATE_PROBE") == "1"
    reduced = wassat_gate_closure_reduce(f,@deadline,probe,sweep,staged,self)
    return false if reduced == nil || reduced["rewritten"] != true
    return @out.closed if reduced["refuted"]
    core = reduced["formula"]
    premises(core)
    return false if clock_ms() >= @deadline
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
        wassat_prof_note("closure packed vars=[size] clauses=[art["fncl"]] stride=[stride]") if env("WASSAT_PROFILE") == "1"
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

  -> premises(core)
    ls = core["flat_lits"]; os = core["flat_offs"]; ns = core["flat_lens"]
    i = 0
    # Clauses can shrink when multiple wires get the same name.
    # Materialize the exact search premises in original numbering.
    while i < core["flat_ncl"]
      return if (i & 8191) == 0 && clock_ms() >= @deadline
      p = os[i]; stop = p+ns[i]; i += 1
      row = []
      while p < stop
        row.push(ls[p]); p += 1
      @out.row(row)
    @out.flush

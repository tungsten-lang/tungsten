# Keep only proved consequences over the selected wires for the final
# CDCL pass. All definitions and intermediate clauses stay in the proof.
use projected_drat

+ WassatProjection
  -> new(@writer, limit)
    @renumber = i64[limit+1]; @size = 0; @rows = []

  -> wire(x)
    v = x.abs
    if @renumber[v] == 0
      @size += 1; @renumber[v] = @size
    x < 0 ? 0-@renumber[v] : @renumber[v]

  -> add(row, guard = 0)
    @writer.row(row,guard)
    @rows.push(row.map -> (x) wire(x))

  -> probe
    s = Wassat.new(@size,@rows,0,0)
    s.disable_walk; s.disable_inprocess
    begin
      r = s.solve_budget(50000)
      @model = r["model"]
      r["status"]
    ensure
      s.release_arenas

  -> positive(x)
    @model[@renumber[x]-1] > 0

  -> solve(deadline, cap, assumption = 0)
    return false if @rows.empty? || clock_ms() >= deadline
    wassat_prof_note("projection wires=[@size] clauses=[@rows.size]") if env("WASSAT_PROFILE") == "1"
    @writer.flush
    @writer.start_case(0)
    # A private assumption guards every addition including the empty
    # clause. Keep it out of the caller's projection and proof stream.
    rows = assumption == 0 ? @rows : @rows + [[wire(assumption)]]
    s = Wassat.new(@size, rows, WASSAT_PROOF_DRAT, 0)
    s.disable_walk; s.disable_inprocess
    s.stream_proofs(nil, @writer.segment)
    closed = false
    begin
      conflicts = 0
      while conflicts < cap && clock_ms() < deadline
        r = s.solve_budget(10000)
        closed = r["status"] == -1
        break if r["status"] != 0 || r["conflicts"] <= conflicts
        conflicts = r["conflicts"]
        wassat_prof_note("projection conflicts=[conflicts]") if env("WASSAT_PROFILE") == "1"
      s.flush_proof_sinks if closed
    ensure
      s.close_proof_sinks
      s.release_arenas
    if closed
      prefix = assumption == 0 ? nil : [0-assumption]
      @writer.lift(@renumber,@size,nil,nil,nil,0,prefix)
    closed

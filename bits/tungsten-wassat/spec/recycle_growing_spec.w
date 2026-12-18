# spec: compiled -- exercises a 65k-slot native reduction database
use spec
use ../lib/solver

+ GrowingRecycleFixture < Wassat
  ro :ncl, :ccap, :rhist, :vivify_cursor, :subsume_cursor, :reason, :dlevel

  -> scatter(count, enabled, sentinel = false, prefix = 0)
    @recycle_growing = enabled
    oldcm = @cmeta; oldal = @alive; oldlb = @clbd; oldcu = @cused
    oldn = @ncl
    @ccap = count + 2; @ncl = count
    @cmeta = i32[2 * @ccap]; @alive = i8[@ccap]
    @clbd = i32[@ccap]; @cused = i32[@ccap]; @gid = sentinel ? i64[1] : i64[@ccap]
    ci = 0
    while ci < oldn
      dst = ci == oldn-1 ? count-1 : ci * (count / oldn)
      dst = ci if ci < prefix
      @cmeta[2*dst] = oldcm[2*ci]; @cmeta[2*dst+1] = oldcm[2*ci+1]
      @alive[dst] = oldal[ci]; @clbd[dst] = oldlb[ci]; @cused[dst] = oldcu[ci]
      wassat_hdr_put(@arena, oldcm[2*ci]-2, dst, oldcm[2*ci+1])
      v = 1
      while v <= @nvars
        # Re-encode only reasons still naming the original compact index.
        @reason[v] = -dst-2 if @reason[v] == ci
        v += 1
      ci += 1
    v = 1
    while v <= @nvars
      @reason[v] = - @reason[v]-2 if @reason[v] <= -2
      v += 1
    @vivify_cursor = 1
    @subsume_cursor = count
    self.rebuild_binaries
    self.rebuild_watches

  -> sparse_suffix(enabled)
    self.enable_kissat_search
    @recycle_suffix = enabled
    @learned_window = 1000
    @learned_keep_size = 3
    @conflicts = 2000
    @clbd[2] = 2
    @clbd[3] = 4
    self.refresh_irred_prefix
    self.scatter(65538, true, false, 2)
    @gid = i64[0]
    @subsume_cursor = 3
    self.start_trail

  -> start_trail
    @trail_lim[0] = @tsize
    @dlevel = 1
    self.enqueue(1, -1)
    self.propagate

  -> sparse_long_clause
    self.enable_kissat_search
    @recycle_suffix = true
    @clbd[1] = 2
    self.refresh_irred_prefix
    self.scatter(65537, true, true, 1)
    @arena[@cmeta[2 * 65536] - 1] = 2147483648 | (7 << 15) | 9

  -> position_word(ci)
    @arena[@cmeta[2 * ci] - 1] & 4294967295

  -> append_duplicates(n)
    c = [3, 4]
    i = 0
    while i < n
      self.store_clause(c, 2)
      i += 1

-> growing_recycle_fixture(count, enabled, sentinel = false, proof = WASSAT_PROOF_NONE)
  clauses = [[1], [-1, 2], [-2, 3, 4], [-3, -4], [5, 6], [-5, -6]]
  s = GrowingRecycleFixture.new(6, clauses, proof, 0)
  s.scatter(count, enabled, sentinel)
  s

describe "Growing clause table recycling" ->
  it "remaps learned reasons above root and keeps their watches after a backjump" ->
    clauses = [[5, 6], [-1, 2], [-2, 3], [-1, -2, -3, 4]]
    s = GrowingRecycleFixture.new(6, clauses, WASSAT_PROOF_NONE, 0)
    expect(s.sparse_suffix(true)).to eq(-1)
    expect(s.reason[4]).to eq(65537)
    s.reduce_db
    expect(s.dlevel).to eq(1)
    expect(s.ncl).to eq(4)
    expect(s.rhist[76]).to eq(65534)
    expect(s.vivify_cursor).to eq(1)
    expect(s.subsume_cursor).to eq(2)
    expect(s.reason[2]).to eq(1)
    expect(s.reason[3]).to eq(2)
    expect(s.reason[4]).to eq(3)
    s.backjump(0)
    expect(s.start_trail).to eq(-1)
    expect(s.reason[3]).to eq(2)
    expect(s.reason[4]).to eq(3)
    s.backjump(0)
    expect(s.solve_assuming([1, -4])["status"]).to eq(-1)
    expect(s.solve_assuming([1, 4])["status"]).to eq(1)

  it "retains indices on a non-root trail when suffix recycling is disabled" ->
    s = GrowingRecycleFixture.new(6, [[5, 6], [-1, 2], [-2, 3], [-1, -2, -3, 4]], WASSAT_PROOF_NONE, 0)
    expect(s.sparse_suffix(false)).to eq(-1)
    s.reduce_db
    expect(s.ncl).to eq(65538)
    expect(s.reason[4]).to eq(65537)

  it "preserves the saved long-clause scan position without a full ID map" ->
    s = GrowingRecycleFixture.new(9, [[1, 2], [1, 2, 3, 4, 5, 6, 7, 8, 9]], WASSAT_PROOF_NONE, 0)
    s.sparse_long_clause
    s.reduce_db
    expect(s.ncl).to eq(2)
    expect(s.position_word(1)).to eq(2147483648 | (7 << 15) | 9)

  it "reclaims dead slots and preserves root reasons and future queries" ->
    s = growing_recycle_fixture(65536, true)
    s.reduce_db
    expect(s.ncl).to eq(6)
    expect(s.ccap).to eq(65538)
    expect(s.rhist[75]).to eq(1)
    expect(s.rhist[76]).to eq(65530)
    expect(s.vivify_cursor).to eq(1)
    expect(s.subsume_cursor).to eq(6)
    expect(s.solve_assuming([-3])["status"]).to eq(1)
    expect(s.solve_assuming([-3, -4])["status"]).to eq(-1)
    expect(s.solve_assuming([-4])["status"]).to eq(1)
    s.install_pruning_clause([-5], false, true)
    r = s.solve
    expect(r["status"]).to eq(1)
    expect(r["model"].include?(6)).to eq(true)
    expect(r["model"].include?(-5)).to eq(true)
    expect(s.install_pruning_clause([-6], false, true)).to eq(-1)
    expect(s.solve["status"]).to eq(-1)

  it "retains the disabled control" ->
    s = growing_recycle_fixture(65536, false)
    s.reduce_db
    expect(s.ncl).to eq(65536)
    expect(s.rhist[75]).to eq(0)
    expect(s.solve["status"]).to eq(1)

  it "keeps small tables and unavailable index maps on the existing path" ->
    s = growing_recycle_fixture(32, true)
    s.reduce_db
    expect(s.ncl).to eq(32)
    expect(s.rhist[75]).to eq(0)
    t = growing_recycle_fixture(65536, true, true)
    t.reduce_db
    expect(t.ncl).to eq(65536)
    expect(t.rhist[75]).to eq(0)
    expect(t.solve["status"]).to eq(1)

  it "retains mostly-live large tables" ->
    s = growing_recycle_fixture(65536, true)
    s.append_duplicates(65531)
    before = s.ncl
    s.reduce_db
    expect(s.ncl).to eq(before)
    expect(s.rhist[75]).to eq(0)

  it "never recycles WRAT clause indices" ->
    s = growing_recycle_fixture(65536, true, false, WASSAT_PROOF_WRAT)
    s.reduce_db
    expect(s.ncl).to eq(65536)
    expect(s.rhist[75]).to eq(0)

  it "allows DRAT recycling after emitting deletions by literal" ->
    s = growing_recycle_fixture(65536, true, false, WASSAT_PROOF_DRAT)
    s.reduce_db
    expect(s.ncl).to eq(6)
    expect(s.rhist[75]).to eq(1)
    expect(s.solve["status"]).to eq(1)

spec_summary

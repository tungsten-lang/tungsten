use spec
use ../lib/solver

+ ShiftFixture < Wassat
  ro :shift_trials, :shift_added, :drat

  -> queue_implication
    names = i32[7]
    i = 1
    while i <= 6
      names[i] = i
      i += 1
    self.enable_shifted_clauses(names,3)
    @shift_queue[0] = 2
    @shift_queue[1] = -1
    @shift_queue[2] = 3
    @shift_used = 3
    self.check_shifted_clauses

describe "Checked translations of learned clauses" ->
  it "detects the spacing of repeated signed gates" ->
    lits = i64[192]
    offs = i64[64]
    lens = i64[64]
    i = 0
    while i < 64
      offs[i] = 3*i
      lens[i] = 3
      lits[3*i] = 24*i+1
      lits[3*i+1] = 0-(24*i+5)
      lits[3*i+2] = 24*i+9
      i += 1
    expect(wassat_shift_stride(lits,offs,lens,64,1536)).to eq(24)
    expect(wassat_shift_stride(lits,offs,lens,8,1536)).to eq(0)

  it "translates through the packing permutation and skips eliminated variables" ->
    names = i32[10]
    names[1] = 5
    names[2] = 1
    names[3] = 6
    names[4] = 2
    step = wassat_shift_map(names,4,4)
    src = i32[2]
    src[0] = -2
    src[1] = 4
    dest = i64[2]
    expect(wassat_shift_translate(src,0,2,step,1,dest)).to eq(true)
    expect(dest[0]).to eq(-1)
    expect(dest[1]).to eq(3)
    expect(wassat_shift_translate(src,0,2,step,0,dest)).to eq(false)
    src[0] = 1
    expect(wassat_shift_translate(src,0,2,step,1,dest)).to eq(false)

  it "adds a shifted implication proved by local propagation" ->
    s = ShiftFixture.new(6,[[-1,2],[-2,3],[-4,5],[-5,6]],WASSAT_PROOF_NONE)
    expect(s.queue_implication).to eq(1)
    expect(s.shift_trials).to eq(1)
    expect(s.shift_added).to eq(1)
    expect(s.solve_assuming_budget([4,-6],100)["status"]).to eq(-1)
    expect(s.solve_assuming_budget([4,6],100)["status"]).to eq(1)

  it "logs only the neighboring implications that passed propagation" ->
    proved = ShiftFixture.new(6,[[-1,2],[-2,3],[-4,5],[-5,6]],WASSAT_PROOF_DRAT)
    expect(proved.queue_implication).to eq(1)
    expect(proved.drat).to eq(["-4 6 0"])
    open = ShiftFixture.new(6,[[-1,2],[-2,3],[-4,5],[-5,-6]],WASSAT_PROOF_DRAT)
    expect(open.queue_implication).to eq(0)
    expect(open.drat).to eq([])

  it "keeps a countermodel when the neighboring circuit differs" ->
    s = ShiftFixture.new(6,[[-1,2],[-2,3],[-4,5],[-5,-6]],WASSAT_PROOF_NONE)
    expect(s.queue_implication).to eq(0)
    expect(s.shift_trials).to eq(1)
    expect(s.shift_added).to eq(0)
    expect(s.solve_assuming_budget([4,-6],100)["status"]).to eq(1)

spec_summary

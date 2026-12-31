use spec
use ../lib/preprocess

-> repair_preprocessor(text, mode = WASSAT_PROOF_DRAT)
  f = wassat_parse_cnf_test_stub(text)
  pre = WassatPreprocess.new(f["nvars"], [], mode, f)
  pre.enable_flat_proof_output
  pre.init_budget
  pre.intake_flat(f)
  pre

# Both signs of 1 admit models. Either commitment forces 2, which
# must be logged after the repair and retained through the root sweep.
REPAIR_PAIR = "p cnf 2 2\n1 2 0\n-1 2 0\n"

describe "DRAT model repair" ->
  it "checks against the current root and keeps the repair and its consequence" ->
    p = repair_preprocessor(REPAIR_PAIR)
    expect(p.run_model_repair).to eq(1)
    expect([p.value(1), p.value(2)]).to eq([1, 1])
    expect(p.run_model_repair).to eq(0)
    p.sweep_satisfied
    art = p.artifact
    live = []
    i = 0
    while i < art["fncl"]
      live.push(p.lits_of(i)) if art["falive"][i] == 1
      i += 1
    expect(live).to eq([[1], [2]])

  it "propagates the negated tail even when the opposite alone forces nothing in it" ->
    p = repair_preprocessor("p cnf 4 4\n1 4 0\n-1 2 0\n2 3 0\n2 -3 0\n")
    expect(p.repairable(1, 1000)).to eq(true)
    expect([p.value(1), p.value(2), p.value(3), p.value(4)]).to eq([0, 0, 0, 0])

  it "rejects a single unprotected clause after a successful check and restores the trail" ->
    p = repair_preprocessor("p cnf 6 6\n6 0\n1 4 0\n-1 2 0\n-1 3 0\n3 5 0\n3 -5 0\n")
    expect(p.repairable(1, 1000)).to eq(false)
    expect([p.value(1), p.value(2), p.value(3), p.value(4), p.value(5), p.value(6)]).to eq([0, 0, 0, 0, 0, 1])
    expect(p.artifact["drat_bpos"]).to eq(0)

  it "leaves failed literals for ordinary probing and never commits an incomplete test" ->
    p = repair_preprocessor("p cnf 3 3\n1 2 0\n1 -2 0\n-1 3 0\n")
    expect(p.repairable(1, 1000)).to eq(false)
    q = repair_preprocessor(REPAIR_PAIR)
    expect(q.repairable(1, 3)).to eq(false)
    expect([q.value(1), q.value(2)]).to eq([0, 0])
    q.set_budget(1)
    expect(q.run_model_repair).to eq(0)
    expect([q.value(1), q.value(2), q.artifact["drat_bpos"]]).to eq([0, 0, 0])

  it "ignores pure variables, tautologies and clauses already satisfied at the root" ->
    p = repair_preprocessor("p cnf 4 4\n4 0\n1 2 0\n-1 4 0\n-2 3 -3 0\n")
    expect(p.run_model_repair).to eq(0)

  it "declines a pivot when a live tautology contains the opposite literal" ->
    p = repair_preprocessor("p cnf 2 3\n1 2 0\n-1 2 0\n1 -1 0\n")
    expect(p.run_model_repair).to eq(0)
    expect(p.artifact["drat_bpos"]).to eq(0)
    q = repair_preprocessor("p cnf 3 3\n1 2 0\n-1 2 0\n-1 3 -3 0\n")
    expect(q.repairable(1, 1000)).to eq(false)
    expect(q.repairable(-1, 1000)).to eq(true)

  it "skips frozen inputs and proof modes without RAT support" ->
    p = repair_preprocessor(REPAIR_PAIR)
    p.freeze(2)
    expect(p.run_model_repair).to eq(0)
    expect(repair_preprocessor(REPAIR_PAIR, WASSAT_PROOF_WRAT).run_model_repair).to eq(0)
    expect(repair_preprocessor(REPAIR_PAIR, WASSAT_PROOF_NONE).run_model_repair).to eq(0)
    q = repair_preprocessor(REPAIR_PAIR, WASSAT_PROOF_WRAT)
    q.enable_dual_emission
    expect(q.run_model_repair).to eq(0)

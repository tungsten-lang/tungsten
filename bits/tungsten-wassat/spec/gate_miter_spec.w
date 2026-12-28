# spec: compiled -- uses the native flat DIMACS parser and proof-mode CDCL
use spec
use ../lib/wassat

-> gm_fixture(assertion, complete = true, shared = false)
  # Two independently numbered copies of (p AND q) AND r.
  next_gate = shared ? 4 : 5
  rows = ["-1 -2 -3", "-1 2 3", "1 -2 3", "1 2 -3",
    "2 -4 -8", "-2 4", "-2 8",
    "3 [0-next_gate] -8", "-3 [next_gate]", "-3 8",
    "4 -6 -7", "-4 6", "-4 7"]
  unless shared
    rows.push("5 -7 -6"); rows.push("-5 7")
    rows.push("-5 6") if complete
  rows.push("[assertion]")
  wassat_parse_cnf_native("p cnf 8 [rows.size]\n" + rows.join(" 0\n") + " 0\n")

describe "native gate-miter sweep" ->
  it "evaluates every four-input combination and both halves of the word" ->
    tables = [0, 1, 6, 9, 27030, 32768, 42429, 65535]
    tables.each -> (t)
      word = wassat_gm_four(t,43690,52428,61680,65280)
      expect(word & 65535).to eq(t)
      expect(word >> 16).to eq((t & 1) == 1 ? -1 : 0)

  it "proposes an internal pair across the comparator cones" ->
    f = gm_fixture(1)
    plan = wassat_gm_schedule(f)
    expect(plan["assertion"]).to eq(1)
    expect(plan["pairs"]).to eq([5, 4])
    r = wassat_gm_solve(f, plan, WASSAT_PROOF_NONE, nil)
    expect(r["status"]).to eq(-1)
    r = wassat_gm_solve(f, plan, WASSAT_PROOF_NONE, nil, true)
    expect(r["status"]).to eq(-1)

  it "declines an agreement query, incomplete gate and shared-only cone" ->
    expect(wassat_gm_schedule(gm_fixture(-1))).to eq(nil)
    expect(wassat_gm_schedule(gm_fixture(-1), true)).to eq(nil)
    expect(wassat_gm_schedule(gm_fixture(1, false))).to eq(nil)
    expect(wassat_gm_schedule(gm_fixture(1, true, true))).to eq(nil)

  it "checks the shared two-pin function before its three-pin consumers" ->
    f = gm_fixture(1)
    plan = wassat_gm_schedule(f, true)
    expect(plan["ranked"]).to eq(true)
    expect(plan["pairs"]).to eq([4,5,2,3])
    r = wassat_gm_solve(f, plan, WASSAT_PROOF_DRAT, nil, true)
    expect(r["status"]).to eq(-1)

  it "checks simulated constants and equalities even with one-way gates" ->
    # 5 compares two identical AND gates. Omitting the reverse
    # implication of 4 lets it be false when both inputs are true.
    rows = ["-3 1", "-3 2", "3 -1 -2", "-4 2", "-4 1",
      "-5 3", "-5 -4", "5 -3 4", "-6 5", "-6 1", "6 -5 -1", "6"]
    open_case = wassat_parse_cnf_native("p cnf 6 12\n"+rows.join(" 0\n")+" 0\n")
    complete = rows.join(" 0\n").replace("-5 3", "4 -1 -2 0\n-5 3")
    closed = wassat_parse_cnf_native("p cnf 6 13\n"+complete+" 0\n")
    plan = wassat_gm_partial(open_case)
    expect(plan["pairs"]).to eq([4,3,5,0])
    r = wassat_gm_solve(open_case,plan,WASSAT_PROOF_NONE,nil,true)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(open_case,r["model"])).to eq(true)
    r = wassat_gm_solve(closed,wassat_gm_partial(closed),WASSAT_PROOF_DRAT,nil,true)
    expect(r["status"]).to eq(-1)

  it "checks a disjunction of one-way failures against all input clauses" ->
    rows = []
    8.times -> (i)
      rows.push("-[2+i] 1")
      rows.push("-[2+i] -1")
    rows.push("10 2 3")
    6.times -> (i) rows.push("[11+i] -[10+i] [4+i]")
    rows.push("-16")
    text = "p cnf 16 [rows.size]\n"+rows.join(" 0\n")+" 0\n"
    f = wassat_parse_cnf_native(text)
    goals = wassat_gm_cases(f)
    expect(goals).to eq([2,3,4,5,6,7,8,9])
    r = wassat_case_loop(f,goals,WASSAT_PROOF_DRAT,nil)
    expect(r["status"]).to eq(-1)
    # Leave the last branch open. Replacing a duplicate premise
    # must not turn a failed assumption into an unconditional result.
    g = wassat_parse_cnf_native(text.replace("-9 -1 0","-9 1 0"))
    r = wassat_case_loop(g,wassat_gm_cases(g),WASSAT_PROOF_NONE,nil)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(g,r["model"])).to eq(true)

  it "leaves a model intact when a speculative match has the wrong polarity" ->
    f = gm_fixture(-1)
    plan = { "assertion": -1, "ranked": true, "pairs": [4,-5,2,-3] }
    r = wassat_gm_solve(f, plan, WASSAT_PROOF_NONE, nil, true)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "only closes a cut at free inputs after their equivalence is established" ->
    f = gm_fixture(1)
    first = i64[9]
    first[2] = 5
    first[3] = 8
    ids = i64[9]
    matched = i64[9]
    work = i64[3]
    expect(wassat_gm_local(f,first,ids,matched,2,3,5,WASSAT_PROOF_DRAT,work)).to eq(nil)
    matched[4] = 5
    matched[5] = 4
    proof = wassat_gm_local(f,first,ids,matched,2,3,5,WASSAT_PROOF_DRAT,work)
    expect(proof.empty?).to eq(false)
    expect(wassat_gm_local(f,first,ids,matched,2,-3,5,WASSAT_PROOF_NONE,work)).to eq(nil)
    expect(work[2]).to eq(1)
    expect(ids[4]).to eq(0)

  it "expands both definitions across a matched frontier and clears local ids" ->
    f = gm_fixture(1)
    inputs = wassat_gm_schedule(f,true)["inputs"]
    first = i64[9]
    first[2] = 5
    first[3] = 8
    first[4] = 11
    first[5] = 14
    ids = i64[9]
    matched = i64[9]
    matched[4] = 5
    matched[5] = 4
    work = i64[3]
    proof = wassat_gm_local(f,first,ids,matched,2,3,0,WASSAT_PROOF_DRAT,work,inputs)
    expect(proof == nil).to eq(false)
    expect(wassat_gm_local(f,first,ids,matched,2,-3,0,WASSAT_PROOF_NONE,work,inputs)).to eq(nil)
    9.times -> (i) expect(ids[i]).to eq(0)

spec_summary

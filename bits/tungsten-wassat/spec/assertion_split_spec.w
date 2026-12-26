use spec
use ../lib/wassat

-> assertion_example(fault = false)
  # 3 = !1 and 4 = !2. Four impossible conjunctions, with the
  # first two collected under one signed OR at 9.
  rows = ["1 3", "-3 -1", "2 4", "-2 -4"]
  v = 5
  while v <= 8
    a = (v & 1)+1
    b = fault && v == 8 ? 2 : a+2
    rows.push("[v] [a]")
    rows.push("[b] [v]")
    rows.push("[0-a] [0-v] [0-b]")
    v += 1
  rows.push("5 -9")
  rows.push("-9 6")
  rows.push("-5 9 -6")
  rows.push("-9 -7 -8 -10")
  rows.push("10")
  wassat_parse_cnf_native("p cnf 10 [rows.size]\n" + rows.join(" 0\n") + " 0\n")

describe "Projection of disjunctive assertions" ->
  it "refutes every disjunct, including the nested OR" ->
    work = i64[6]
    expect(wassat_assertion_split(assertion_example(), clock_ms()+20000, work)).to eq(true)
    expect(work[0]).to eq(5)
    expect(work[1]).to eq(5)

  it "declines a single satisfiable alternative" ->
    expect(wassat_assertion_split(assertion_example(true), clock_ms()+20000, i64[6])).to eq(false)

  it "requires the implication behind each assumed conjunct" ->
    f = assertion_example()
    f["flat_lits"][f["flat_offs"][4]+1] = -2
    expect(wassat_assertion_split(f, clock_ms()+20000, i64[6])).to eq(false)

  it "declines duplicate pivots and expired searches" ->
    f = assertion_example()
    expect(wassat_assertion_split(f, clock_ms()-1, i64[6])).to eq(false)
    f["flat_lits"][f["flat_offs"][4]+1] = 5
    expect(wassat_assertion_split(f, clock_ms()+20000, i64[6])).to eq(false)

spec_summary

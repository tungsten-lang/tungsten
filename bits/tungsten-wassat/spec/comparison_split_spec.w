use spec
use ../lib/wassat

-> cmp_and(lines, v, a, b)
  lines.push("[a] [0-v] 0")
  lines.push("[b] [0-v] 0")
  lines.push("[0-a] [0-b] [v] 0")

# Compare (a AND b) AND c with a AND (b AND c) under input 1.
# Either side can omit a factor. A second output can independently
# assert a disagreement on one value of the enable signal.
-> cmp_fixture(left, right, other, complete = true, first = 2)
  lines = []
  cmp_and(lines, 5, first, 3)
  cmp_and(lines, 6, 5, left)
  cmp_and(lines, 7, 3, 4)
  cmp_and(lines, 8, right, 7)
  lines.push("-6 -8 -9 0")
  lines.push("6 8 -9 0")
  lines.push("6 -8 9 0")
  lines.push("-6 8 9 0") if complete
  cmp_and(lines, 10, 1, 9)
  cmp_and(lines, 11, 2, other)
  lines.push("-10 12 0")
  lines.push("-11 12 0")
  lines.push("10 11 -12 0")
  lines.push("12 0")
  wassat_parse_cnf_native("p cnf 12 [lines.size]\n" + lines.join("\n") + "\n")

-> cmp_closed(f)
  wassat_comparison_split(f, clock_ms()+20000, i64[6], 2)

# Gate 4 is p & q. Gate 5 normally negates it. Under the enable
# condition, the nested output claims these two gates agree.
-> cmp_nested(guard, opposite, right_input, sibling)
  lines = []
  cmp_and(lines, 4, 1, 2)
  lines.push("[0-right_input] 5 0")
  lines.push("2 5 0")
  lines.push("[right_input] -2 -5 0")
  lines.push("[guard] -6 0")
  lines.push("4 -6 0")
  lines.push("5 -6 0")
  lines.push("[0-guard] -4 -5 6 0")
  lines.push("[0-opposite] 7 0")
  lines.push("-4 7 0")
  lines.push("-5 7 0")
  lines.push("[opposite] 4 5 -7 0")
  lines.push("-6 -7 -8 0")
  lines.push("6 7 -8 0")
  lines.push("6 -7 8 0")
  lines.push("-6 7 8 0")
  cmp_and(lines, 9, 1, sibling)
  lines.push("8 10 0")
  lines.push("-9 10 0")
  lines.push("-8 9 -10 0")
  cmp_and(lines, 11, 2, -2)
  lines.push("-10 12 0")
  lines.push("-11 12 0")
  lines.push("10 11 -12 0")
  lines.push("12 0")
  wassat_parse_cnf_native("p cnf 12 [lines.size]\n" + lines.join("\n") + "\n")

describe "Guarded circuit comparisons" ->
  it "checks a nested equality with complementary guards and keeps its siblings" ->
    expect(cmp_closed(cmp_nested(3,-3,-1,-1))).to eq(true)
    expect(cmp_closed(cmp_nested(-3,3,-1,-1))).to eq(true)
    expect(cmp_closed(cmp_nested(3,3,-1,-1))).to eq(false)
    expect(cmp_closed(cmp_nested(3,-3,1,-1))).to eq(false)
    expect(cmp_closed(cmp_nested(3,-3,-1,-3))).to eq(false)

  it "checks both implications without changing the input" ->
    f = cmp_fixture(4, 2, -2)
    work = i64[6]
    expect(wassat_comparison_split(f, clock_ms()+20000, work, 2)).to eq(true)
    expect(work[0] > 0).to eq(true)
    expect(work[1] > 0).to eq(true)
    expect(work[2]).to eq(work[1])
    expect(cmp_closed(f)).to eq(true)

  it "keeps a model in either direction of the XOR" ->
    expect(cmp_closed(cmp_fixture(2, 2, -2))).to eq(false)
    expect(cmp_closed(cmp_fixture(4, 3, -2))).to eq(false)

  it "keeps a model outside the comparison in either cofactor" ->
    expect(cmp_closed(cmp_fixture(4, 2, -1))).to eq(false)
    expect(cmp_closed(cmp_fixture(4, 2, 1))).to eq(false)

  it "handles repeated operands and both sides folding to false" ->
    expect(cmp_closed(cmp_fixture(4, 7, -2, true, 4))).to eq(true)
    expect(cmp_closed(cmp_fixture(-3, -4, -2))).to eq(true)

  it "declines a missing parity clause and an expired budget" ->
    expect(cmp_closed(cmp_fixture(4, 2, -2, false))).to eq(false)
    expect(wassat_comparison_split(cmp_fixture(4, 2, -2), clock_ms()-1, i64[6], 2)).to eq(false)

  it "retains an opaque input and a signed representative" ->
    f = cmp_fixture(4, 2, -2)
    node = i64[42]
    args = i64[f["flat_nlits"]]
    deadline = clock_ms()+20000
    expect(wassat_cs_decode(f["flat_lits"], f["flat_offs"], f["flat_lens"], f["flat_ncl"]-1, 12, node, args, deadline)).to eq(true)
    rep = i64[14]
    n = wassat_cs_sweep(node, args, 12, -1, rep, deadline)
    expect(n > 0).to eq(true)
    expect(rep[1]).to eq(-13)
    expect(rep[2]).to eq(2)
    expect(rep[6]).to eq(rep[8])
    expect(rep[10]).to eq(-13)

spec_summary

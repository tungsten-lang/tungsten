use spec
use ../lib/wassat

-> guard_test_and(rows, v, x, y)
  rows.push("[0-x] [0-y] [v] 0")
  rows.push("[0-v] [x] 0")
  rows.push("[0-v] [y] 0")

-> guard_test_mux(rows, v, g, x, y)
  rows.push("[0-v] [g] [y] 0")
  rows.push("[0-v] [0-g] [x] 0")
  rows.push("[v] [0-g] [0-x] 0")
  rows.push("[v] [g] [0-y] 0")

-> guard_test_imply(rows, v, g, x)
  guard_test_and(rows, v, g, 0-x)
  rows.push("[0-v] 0")

# Wire 6 is selected by a mux. Wire 7 is defined by two conditional
# equalities. The final assertion requires the wires to disagree.
-> guard_test_formula(t = 4, e = 5)
  rows = []
  guard_test_mux(rows, 9, 2, 3, -3)
  guard_test_imply(rows, 10, 9, 8)
  guard_test_imply(rows, 11, -9, -8)
  guard_test_and(rows, 12, 3, -4)
  guard_test_and(rows, 13, -3, -5)
  guard_test_and(rows, 14, -12, -13)
  guard_test_imply(rows, 15, 1, 14)
  guard_test_mux(rows, 16, 7, t, 0-t)
  guard_test_mux(rows, 17, 7, e, 0-e)
  guard_test_imply(rows, 18, 1, 16)
  guard_test_imply(rows, 19, -1, 17)
  guard_test_imply(rows, 20, -1, 14)
  guard_test_mux(rows, 21, 1, 4, 5)
  guard_test_mux(rows, 22, 6, 21, -21)
  rows.push("22 0")
  guard_test_mux(rows, 23, 6, 7, -7)
  rows.push("-23 0")
  wassat_parse_cnf_native("p cnf 23 [rows.size]\n" + rows.join("\n") + "\n")

-> guard_test_closed(f)
  wassat_guard_closure(f, clock_ms()+20000, i64[6])

describe "Congruence under alternative guards" ->
  it "covers both values of two controls and the active nested conditional" ->
    f = guard_test_formula()
    work = i64[6]
    expect(wassat_guard_candidate?(WassatConfig.from_formula(f))).to eq(true)
    expect(wassat_guard_closure(f, clock_ms()+20000, work)).to eq(true)
    expect(work[1]).to eq(6)
    expect(work[2]).to eq(6)
    expect(guard_test_closed(f)).to eq(true)

  it "keeps a satisfying branch on either side of the selector" ->
    expect(guard_test_closed(guard_test_formula(5, 5))).to eq(false)
    expect(guard_test_closed(guard_test_formula(4, 4))).to eq(false)
    expect(guard_test_closed(guard_test_formula(-4, -5))).to eq(false)

  it "does not infer a parity or mux from an incomplete gate" ->
    f = guard_test_formula()
    f["flat_lits"][f["flat_offs"][3]+2] = -3
    expect(guard_test_closed(f)).to eq(false)
    f = guard_test_formula()
    f["flat_lits"][f["flat_offs"][2]] = -9
    expect(guard_test_closed(f)).to eq(false)

  it "declines invalid ranges and expired budgets" ->
    f = guard_test_formula()
    expect(wassat_guard_closure(f, clock_ms()-1, i64[6])).to eq(false)
    expect(wassat_guard_closure(f, clock_ms()+20000, i64[5])).to eq(false)
    f["flat_nlits"] -= 1
    expect(guard_test_closed(f)).to eq(false)

spec_summary

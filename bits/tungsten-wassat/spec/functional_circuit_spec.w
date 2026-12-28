use spec
use ../lib/wassat

-> functional_and(rows, v, args)
  long = "[v]"
  args.each -> (x)
    long += " [0-x]"
    rows.push("[0-v] [x] 0")
  rows.push(long + " 0")

-> functional_xor(rows, v, x, y)
  rows.push("[x] [y] [0-v] 0")
  rows.push("[0-x] [0-y] [0-v] 0")
  rows.push("[x] [0-y] [v] 0")
  rows.push("[0-x] [y] [v] 0")

# A pair of assertions forbids two mismatches and demands even parity,
# hence copies a two-bit word. The second copy depends on the first.
-> functional_formula(sign = 1, ambiguous = false)
  rows = []
  functional_xor(rows, 10, 1, 3)
  functional_xor(rows, 11, 2, 4)
  functional_and(rows, 12, [10, ambiguous ? -11 : 11])
  functional_xor(rows, 13, 10, 11)
  functional_xor(rows, 14, 3, 5)
  functional_xor(rows, 15, 4, 6)
  functional_and(rows, 16, [14, 15])
  functional_xor(rows, 17, 14, 15)
  functional_and(rows, 18, [-5, -6, 7, 8, 9])
  functional_and(rows, 19, [sign, 2*sign, -12, -13, -16, -17, 18])
  rows.push("19 0")
  wassat_parse_cnf_native("p cnf 19 [rows.size]\n" + rows.join("\n") + "\n")

describe "Functional circuit elimination" ->
  it "uses both copies in order and checks the remaining assertions" ->
    w = i64[6]
    expect(wassat_functional_circuit(functional_formula(), clock_ms()+10000, w)).to eq(true)
    expect(w[4]).to eq(2)
    expect(w[5]).to eq(4)
    expect(wassat_functional_circuit(functional_formula(-1), clock_ms()+10000, w)).to eq(false)

  it "keeps both possible outputs of a nonfunctional relation" ->
    w = i64[6]
    expect(wassat_functional_circuit(functional_formula(1, true), clock_ms()+10000, w)).to eq(false)
    expect(w[4]).to eq(1)

  it "rejects missing parity rows and broken implications" ->
    f = functional_formula()
    f["flat_lits"][0] = -1
    expect(wassat_functional_circuit(f, clock_ms()+10000, i64[6])).to eq(false)
    f = functional_formula()
    f["flat_lits"][f["flat_offs"][8]+1] = 11
    expect(wassat_functional_circuit(f, clock_ms()+10000, i64[6])).to eq(false)

  it "declines expired deadlines, malformed bounds and node exhaustion" ->
    f = functional_formula()
    w = i64[6]
    expect(wassat_functional_circuit(f, clock_ms()-1, w)).to eq(false)
    expect(wassat_functional_circuit(f, clock_ms()+10000, w, 16)).to eq(false)
    expect(w[2]).to eq(1)
    f["flat_nlits"] -= 1
    expect(wassat_functional_circuit(f, clock_ms()+10000, w)).to eq(false)

spec_summary

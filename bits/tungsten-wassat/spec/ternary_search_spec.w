use spec
use ../lib/wassat

# Forbid one complete row of the three-variable truth table at a time.
-> tri_cube(skip)
  clauses = []
  i = 0
  while i < 8
    if i != skip
      row = []
      j = 0
      while j < 3
        row.push((i & (1 << j)) == 0 ? j + 1 : 0 - j - 1)
        j += 1
      clauses.push(row.join(" ") + " 0")
    i += 1
  wassat_parse_cnf_native("p cnf 3 [clauses.size]\n" + clauses.join("\n") + "\n")

describe "Exact search over ternary clause pairs" ->
  it "refutes all eight clauses after exploring both polarities" ->
    r = wassat_ternary_search(tri_cube(-1), 0)
    expect(r["status"]).to eq(-1)
    expect(r["work"][4]).to eq(4)
    expect(r["work"][0]).to eq(0)

  it "recovers each unique model after undoing failed branches" ->
    i = 0
    while i < 8
      formula = tri_cube(i)
      r = wassat_ternary_search(formula, 0)
      expect(r["status"]).to eq(1)
      expect(wassat_model_satisfies?(formula, r["model"])).to eq(true)
      i += 1

  it "checks all clauses even after a satisfiable prefix" ->
    f = wassat_parse_cnf_native("p cnf 5 3\n1 3 5 0\n-3 -1 4 0\n-5 -3 -4 0\n")
    r = wassat_ternary_search(f, 0)
    expect(r["status"]).to eq(1)
    expect(r["model"].size).to eq(5)
    expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "declines malformed scopes and unsupported clause lengths" ->
    ["1 -1 2", "1 2 1", "1 2", "1 2 3 4"].each -> (row)
      f = wassat_parse_cnf_native("p cnf 4 1\n[row] 0\n")
      expect(wassat_ternary_search(f, 0)["status"]).to eq(0)
    f = tri_cube(-1)
    f["flat_offs"][7] = f["flat_nlits"] - 2
    expect(wassat_ternary_search(f, 0)["status"]).to eq(0)
    f = tri_cube(-1)
    f["flat_lits"][1] = 4
    expect(wassat_ternary_search(f, 0)["status"]).to eq(0)
    f = tri_cube(-1)
    f["flat_lits_bits"] = 32
    expect(wassat_ternary_search(f, 0)["status"]).to eq(0)

  it "returns unknown when search expires" ->
    r = wassat_ternary_search(tri_cube(-1), clock_ms() - 1)
    expect(r["status"]).to eq(0)
    expect(r["work"][6]).to eq(1)
    expect(r["work"][1]).to eq(0)

spec_summary

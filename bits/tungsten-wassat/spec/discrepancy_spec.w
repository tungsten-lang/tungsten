use spec
use ../lib/wassat

# Six signs, one saved pair. A modified final clause still matches the
# layout and dimensions, but rejects the proposed counter assignment.
-> discrepancy_fixture(changed = false)
  lines = ["1 2 3 4 0", "-1 -2 -3 -4 0",
    "1 2 3 -7 0", "1 2 4 -7 0", "1 3 4 -7 0", "2 3 4 -7 0",
    "-1 -2 -3 8 0", "-1 -2 -4 8 0", "-1 -3 -4 8 0", "-2 -3 -4 8 0",
    "7 -8 0", "7 5 6 0", "-8 -5 -6 0"]
  lines[12] = "8 5 -6 0" if changed
  wassat_parse_cnf_native("p cnf 8 [lines.size]\n" + lines.join("\n") + "\n")

describe "Completely multiplicative discrepancy search" ->
  it "infers the sign count and reconstructs the auxiliary counters" ->
    f = discrepancy_fixture()
    expect(wassat_edp_length(f)).to eq(6)
    model = wassat_discrepancy(f, clock_ms() + 10000, i64[7])
    expect(model != nil).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)

  it "checks the original clauses and respects the work limit" ->
    expect(wassat_discrepancy(discrepancy_fixture(true), clock_ms() + 10000, i64[7])).to eq(nil)
    f = discrepancy_fixture()
    expect(wassat_discrepancy(f, clock_ms(), i64[7])).to eq(nil)
    f["nvars"] = 9
    expect(wassat_edp_length(f)).to eq(0)

  it "respects a constant upper threshold on the last possible step" ->
    work = i64[7]
    steps = i64[2]
    lo = i64[2]
    hi = i64[2]
    steps[1] = 1
    flips = wassat_edp_search(steps, 1, lo, hi, 1, work, clock_ms() + 10000)
    expect(flips[1]).to eq(0)
    steps[1] = -1
    lo[1] = -1
    hi[1] = -1
    flips = wassat_edp_search(steps, 1, lo, hi, 1, work, clock_ms() + 10000)
    expect(flips[1]).to eq(1)

  it "repairs a failing character and keeps every stride in bounds" ->
    n = 1650
    work = i64[7]
    signs = wassat_edp_sequence(n, work, clock_ms() + 30000)
    expect(signs != nil).to eq(true)
    expect(work[3] > 0).to eq(true)
    valid = true
    d = 1
    while d <= n
      balance = 0
      i = d
      while i <= n
        balance += signs[i]
        valid = false if signs[i].abs != 1 || signs[i] != signs[d] * signs[i / d] || balance.abs > 3
        i += d
      d += 1
    expect(valid).to eq(true)

spec_summary

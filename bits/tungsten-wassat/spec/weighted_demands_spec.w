use spec
use ../lib/wassat

# Two labels, each with two distinct charged leaves. Wires 11 and 12
# are the root quotient and remainder modulo two. Their exclusion caps
# the cost at two. Both labels conflict with all their own options.
-> weighted_demand_fixture
  rows = [[1, 7], [2, 8], [1, 9], [2, 10],
    [-16, 12, 17], [-14, 12, 17], [-16, -14, 17],
    [-17, 11], [-15, 11], [-17, -15], [-13, 11], [-17, -13],
    [-15, -13], [-17, -15, -13],
    [-10, 16, 18], [-9, 16, 18], [-10, -9, 18], [-18, 15],
    [-8, 14, 19], [-7, 14, 19], [-8, -7, 19], [-19, 13], [-11, -12],
    [-1, -3], [-1, -4], [-1, -5], [-1, -6],
    [-2, -3], [-2, -4], [-2, -5], [-2, -6],
    [-1, 3, 4, 5, 6], [-2, 3, 4, 5, 6]]
  lines = []
  rows.each -> (row)
    lines.push(row.join(" ") + " 0")
  wassat_parse_cnf_native("p cnf 19 [lines.size]\n" + lines.join("\n") + "\n")

describe "Weighted conditional demands" ->
  it "checks each counter merge before charging rejected labels" ->
    f = weighted_demand_fixture
    m = i64[16]
    expect(wassat_demand_refute(f, clock_ms() + 10000, m)).to eq(-1)
    expect(m[4]).to eq(2)
    expect(m[5]).to eq(4)
    expect(m[6]).to eq(3)
    expect(m[7]).to eq(2)
    expect(m[8]).to eq(2)

  it "ignores clause and literal order" ->
    f = weighted_demand_fixture
    i = 0
    while i < f["flat_ncl"]
      a = f["flat_offs"][i]
      b = a + f["flat_lens"][i] - 1
      x = f["flat_lits"][a]
      f["flat_lits"][a] = f["flat_lits"][b]
      f["flat_lits"][b] = x
      i += 1
    x = f["flat_offs"][0]
    f["flat_offs"][0] = f["flat_offs"][22]
    f["flat_offs"][22] = x
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(-1)

  it "rejects missing links, carries and digits" ->
    f = weighted_demand_fixture
    # Leave the first counter input unlinked.
    f["flat_lits"][1] = 6
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(0)
    [4, 6, 7, 8, 11, 13, 16, 19].each -> (ci)
      f = weighted_demand_fixture
      p = f["flat_offs"][ci]
      f["flat_lits"][p] = 6
      expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(0)

  it "uses the full remainder range without a final digit exclusion" ->
    f = weighted_demand_fixture
    # Remove (-11 | -12). A single high bit and a single low bit now
    # admit a cost of three. Four required charges still cannot fit.
    f["flat_lits"][f["flat_offs"][22]] = 6
    m = i64[16]
    expect(wassat_demand_refute(f,clock_ms()+10000,m)).to eq(-1)
    expect(m[4]).to eq(3)
    expect(m[6]).to eq(3)
    f["flat_lits"][0] = 6
    expect(wassat_demand_refute(f,clock_ms()+10000,i64[16])).to eq(0)

  it "counts remaining charges after one leaf changes labels" ->
    f = weighted_demand_fixture
    f["flat_lits"][0] = 6
    # Rejecting the first two labels still costs one plus two.
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(-1)

  it "permits a surviving option at the budget limit" ->
    f = weighted_demand_fixture
    # Duplicating a binary frees option 3 of the first label.
    f["flat_lits"][f["flat_offs"][23] + 1] = -4
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(0)

  it "falls through on expiry, unsupported storage and bad offsets" ->
    f = weighted_demand_fixture
    expect(wassat_demand_refute(f, clock_ms() - 1, i64[16])).to eq(0)
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[2])).to eq(0)
    f["flat_offs"][23] = f["flat_nlits"]
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(0)
    f = weighted_demand_fixture
    f["flat_lits_bits"] = 32
    expect(wassat_demand_refute(f, clock_ms() + 10000, i64[16])).to eq(0)

spec_summary

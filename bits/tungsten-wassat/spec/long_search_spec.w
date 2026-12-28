# spec: compiled -- races two native CDCL workers; the interpreter runs threads inline
use spec
use ../lib/wassat

-> long_pair_fixture(f)
  nv = f["nvars"]
  art = wassat_raw_artifact(f, nv)
  recent = Wassat.from_flat_kissat(nv, art)
  recent.enable_chrono
  recent.enable_stable_only
  recent.enable_recent_learning
  other = Wassat.from_flat_kissat(nv, art)
  other.enable_chrono
  other.enable_stable_only
  other.enable_shrink
  other.enable_target_stable_only
  other.enable_fixed_caps
  wassat_staged_pair(recent, other)

describe "Long search admission" ->
  it "distinguishes mixed-width coloring from dense tables with implications" ->
    colors = WassatConfig.new(6, [[1,2,3,4], [-1,-2,-3,-4,-5,-6]])
    expect(colors.long_coloring_walk?).to eq(true)
    expect(colors.long_table_search?).to eq(false)
    clauses = [[1]]
    i = 1
    while i <= 6
      clauses.push([-i, i % 6 + 1])
      i += 1
    i = 0
    while i < 32
      clauses.push([1,2,3,4,5,6])
      i += 1
    table = WassatConfig.new(6, clauses)
    expect(table.long_coloring_walk?).to eq(false)
    expect(table.long_table_search?).to eq(true)
    small = WassatConfig.new(6, [[1], [-1,2], [2,3,4]])
    expect(small.long_coloring_walk?).to eq(false)
    expect(small.long_table_search?).to eq(false)

  it "keeps dense or oversized inputs out of wide elimination" ->
    expect(wassat_long_elimination?(500000, 15000000, 39000000)).to eq(false)
    expect(wassat_long_elimination?(15000000, 50000000, 125000000)).to eq(false)
    expect(wassat_long_elimination?(10000, 35000, 88000)).to eq(false)

  it "admits sparse circuits on either side of the compact clause threshold" ->
    fits = System.physical_memory_bytes >= 34359738368
    expect(wassat_long_elimination?(1500000, 4000000, 11000000)).to eq(fits)
    expect(wassat_long_elimination?(3200000, 8000000, 19000000)).to eq(fits)
    expect(wassat_long_elimination?(3200001, 8000000, 19000000)).to eq(false)
    expect(wassat_long_elimination?(1500000, 4000000, 12000001)).to eq(false)

  it "returns a checkable model from two workers sharing one rendering" ->
    f = wassat_parse_cnf_native("p cnf 3 3\n1 2 0\n-1 3 0\n-2 -3 0\n")
    result = long_pair_fixture(f)
    expect(result["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, result["model"])).to eq(true)

  it "refutes an inconsistent rendering" ->
    f = wassat_parse_cnf_native("p cnf 2 4\n1 2 0\n-1 2 0\n1 -2 0\n-1 -2 0\n")
    expect(long_pair_fixture(f)["status"]).to eq(-1)

spec_summary

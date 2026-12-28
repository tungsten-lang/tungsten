use spec
use ../lib/policy

# Exercise the shape policy without constructing large search arenas.
-> adaptive_histogram(nv, nc, width, units, binary, ternary)
  config = WassatConfig.new(nv, [])
  nlits = units + 2*binary + 3*ternary + width*(nc-units-binary-ternary)
  config.adopt_counts(nc, [nlits, width, units, binary, ternary, 0])
  config

describe "Adaptive sequential search" ->
  it "leaves empty formulas and ordinary short clauses alone" ->
    expect(WassatConfig.new(0, []).adaptive_search.size).to eq(0)
    expect(WassatConfig.new(2, [[1], [-1,2], []]).adaptive_search.size).to eq(0)
    expect(adaptive_histogram(100, 400, 3, 0, 20, 380).adaptive_search.size).to eq(0)

  it "reserves probing for networks with enough implications and pins" ->
    plan = adaptive_histogram(400000, 1200000, 12, 10000, 900000, 250000).adaptive_search
    expect(plan["GATE_SWEEP"]).to eq("1")
    expect(plan["RECYCLE_SUFFIX"]).to eq("1")
    expect(adaptive_histogram(400000, 1200000, 12, 0, 900000, 250000).adaptive_search.size).to eq(0)

  it "distinguishes compact truth tables from short pinned gates" ->
    gates = adaptive_histogram(800, 2400, 3, 80, 800, 1520).adaptive_search
    expect(gates["STABLE_ONLY"]).to eq("1")
    expect(gates["GATE_PROBE"]).to eq("1")
    tables = adaptive_histogram(800, 2400, 7, 80, 800, 100).adaptive_search
    expect(tables["LEARNED_WINDOW"]).to eq("8192")
    expect(tables.has_key?("GATE_PROBE")).to eq(false)

  it "gives large ternary databases more time after elimination" ->
    plan = adaptive_histogram(500000, 1200000, 3, 2, 250000, 949998).adaptive_search
    expect(plan["SEQ_HEAVY_WEIGHT"]).to eq("12")

  it "limits the extra walk to small unpinned constraints" ->
    plan = adaptive_histogram(256, 1200, 5, 0, 1000, 0)
    expect(plan.adaptive_walk[1]).to eq(2)
    expect(plan.adaptive_search["PRE_ARMS"]).to eq("0")
    expect(adaptive_histogram(256, 1200, 5, 1, 1000, 0).adaptive_walk).to eq(nil)
    expect(adaptive_histogram(256, 12000, 20, 0, 20, 11000).adaptive_walk[1]).to eq(11)
    expect(adaptive_histogram(8192, 12000, 20, 0, 20, 11000).adaptive_walk).to eq(nil)

spec_summary

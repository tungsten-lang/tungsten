use spec
use ../lib/wassat

# Assign pigeons to three holes. Include a fixed and an unused variable,
# and a redundant exclusion that disappears under binary subsumption.
-> row_pigeons(count, guarded = false)
  lines = ["14 0", "-14 -1 -4 -2 0"]
  if guarded
    lines.push("13 15 0")
    lines.push("-13 -15 0")
  prefix = guarded ? "-13 " : ""
  i = 0
  while i < count
    lines.push(prefix + "[3*i+1] [3*i+2] [3*i+3] 0")
    j = 0
    while j < i
      k = 1
      while k <= 3
        lines.push("-[3*j+k] -[3*i+k] 0")
        k += 1
      j += 1
    i += 1
  nv = guarded ? 15 : 14
  wassat_parse_cnf_native("p cnf [nv] [lines.size]\n" + lines.join("\n") + "\n")

describe "Positive row case splitting" ->
  it "requires every case to close before reporting UNSAT" ->
    f = row_pigeons(4)
    work = i64[10]
    result = wassat_row_split(f, clock_ms() + 20000, work, 1, 1)
    expect(result["status"]).to eq(-1)
    expect(work[0]).to eq(3)
    expect(work[2]).to eq(3)
    expect(work[6]).to eq(12)
    expect(work[7]).to eq(22)

  it "extends a model through both reductions and checks the input" ->
    f = row_pigeons(3)
    result = wassat_row_split(f, clock_ms() + 20000, i64[10], 1, 2)
    expect(result["status"]).to eq(1)
    expect(result["model"].size).to eq(14)
    expect(result["model"][13]).to eq(14)
    expect(wassat_model_satisfies?(f, result["model"])).to eq(true)

  it "keeps a satisfiable sibling when one case is impossible" ->
    f = row_pigeons(4, true)
    work = i64[10]
    result = wassat_row_split(f, clock_ms() + 20000, work, 2, 1)
    expect(work[0]).to eq(2)
    expect(result["status"]).to eq(1)
    expect(result["model"][12]).to eq(-13)
    expect(result["model"][14]).to eq(15)
    expect(wassat_model_satisfies?(f, result["model"])).to eq(true)

  it "declines expired or incomplete partitions" ->
    f = row_pigeons(3)
    expect(wassat_row_split(f, clock_ms(), i64[10], 1, 1)["status"]).to eq(0)
    expect(wassat_row_split(f, clock_ms() + 20000, i64[10], 1, 4)["status"]).to eq(0)
    f["flat_lits_bits"] = 32
    expect(wassat_row_split(f, clock_ms() + 20000, i64[10], 1, 1)["status"]).to eq(0)

spec_summary

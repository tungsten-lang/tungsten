use spec
use ../lib/wassat

# Two jobs each choose one of three modes and must start in slot zero.
# The interaction clauses forbid pairs of occupied slots. The two
# negative units are roots for the (optional) project budget constraints.
-> project_fixture(exclude, missing = false, budgets = false)
  lines = ["1 0", "2 0", "3 4 5 0", "6 7 8 0", "-15 0", "-16 0"]
  i = 0
  while i < 6
    mode = 3 + i
    other = i % 3 == 2 ? mode - 2 : mode + 1
    lines.push("-[mode] -[other] 0")
    lines.push("-[mode] [9 + i] 0") unless missing && i == 5
    i += 1
  i = 0
  while i < 3
    j = 0
    while j < 3
      lines.push("-[9 + i] -[12 + j] 0") if exclude
      lines.push("-[3 + i] -[6 + j] 15 0") if budgets
      j += 1
    i += 1
  wassat_parse_cnf_native("p cnf 16 [lines.size]\n" + lines.join("\n") + "\n")

-> project_text(cap, budget = 2, successor = 0, cost = 1)
  modes = "1 1 0 1 0 1 1 0 1 0 1 1 0 1 0"
  "2 1 [cap] 1 [budget] 1 3 15 16 1\n1 1 0 9 1 [successor] [modes]\n2 2 0 12 1 0 [modes]\n1 1 0 0 0\n[cost] [cost] [cost] [cost] [cost] [cost]"

-> project_decide(f, text, work)
  wassat_project_refute(f, text, work, clock_ms() + 30000, 1)

describe "Checked project schedule projection" ->
  it "derives a slot price ceiling from the CNF" ->
    w = i64[27]
    expect(project_decide(project_fixture(true), project_text(1), w)).to eq(true)
    expect(w[13]).to eq(1)
    expect(w[14]).to eq(5)

  it "also exhausts the event tree without useful prices" ->
    w = i64[27]
    expect(project_decide(project_fixture(true), project_text(1, 2, 0, 0), w)).to eq(true)
    expect(w[11] > 1).to eq(true)
    expect(w[13]).to eq(0)

  it "declines if a schedule fits or the projection invents a restriction" ->
    f = project_fixture(false)
    expect(project_decide(f, project_text(2), i64[27])).to eq(false)
    expect(project_decide(f, project_text(1), i64[27])).to eq(false)
    expect(project_decide(f, project_text(2, 2, 2), i64[27])).to eq(false)
    expect(project_decide(project_fixture(true, true), project_text(1), i64[27])).to eq(false)

  it "needs a Horn implication for every assignment over budget" ->
    expect(project_decide(project_fixture(false), project_text(2, 1), i64[27])).to eq(false)
    expect(project_decide(project_fixture(false, false, true), project_text(2, 1), i64[27])).to eq(true)

  it "checks each proposed projection independently under one deadline" ->
    f = project_fixture(true)
    proposals = project_text(2) + "\n---\n" + project_text(1)
    w = i64[27]
    expect(project_decide(f, proposals, w)).to eq(true)
    expect(w[2]).to eq(1)
    expect(project_decide(project_fixture(false), proposals, w)).to eq(false)
    expect(wassat_project_refute(f, proposals, w, clock_ms() - 1, 1)).to eq(false)
    expect(project_decide(f, ("bad\n---\n" * 16) + project_text(1), w)).to eq(false)

  it "rejects invalid prices, dimensions and expired work" ->
    f = project_fixture(true)
    expect(project_decide(f, project_text(1) + " 1", i64[27])).to eq(false)
    expect(project_decide(f, project_text(1, 2, 0, -1), i64[27])).to eq(false)
    expect(project_decide(f, "31 1 1 1 2 1 3 15 16 1", i64[27])).to eq(false)
    expect(wassat_project_refute(f, project_text(1), i64[27], clock_ms() - 1, 1)).to eq(false)
    expect(wassat_project_refute(f, project_text(1), i64[27], clock_ms() + 10000, 0)).to eq(false)

spec_summary

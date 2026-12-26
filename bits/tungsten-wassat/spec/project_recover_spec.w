use spec
use ../lib/wassat

# Three unit jobs, two slots. Each has a start threshold, three
# alternative modes and a pair of activity variables per mode.
# Slot overflow variables are 32 and 33. The last two roots forbid
# mode 23 of the first job and mode 26 of the second, respectively.
-> inferred_fixture(share = false, incomplete = false, diagram = false)
  lines = ["1 0", "-32 0", "-33 0", "-34 0", "-35 0", "-23 34 0", "-26 35 0"]
  slots = [32, 33]
  nv = 35
  if diagram
    # Both budgets have a child numbered after its positive root.
    lines = ["1 0", "-23 -36 0", "36 -34 0", "34 0", "-26 -37 0", "37 -35 0", "35 0"]
    slots = [-32, -33]
    nv = 37
  i = 0
  while i < 3
    m = 23 + 3*i
    lines.push("[m] [m+1] [m+2] 0")
    k = 0
    while k < 3
      a = 5 + 6*i + 2*k
      lines.push("-[m+k] -[m+(k+1)%3] 0")
      lines.push("[a] -[m+k] -[2+i] 0")
      lines.push("[a+1] -[m+k] [2+i] 0") unless incomplete && i == 2 && k == 2
      j = 0
      while j < 3*i
        b = 5 + 2*j
        lines.push("-[a] -[b] [slots[0]] 0")
        lines.push("-[a+1] -[b+1] [slots[1]] 0") unless share && i == 2 && k == 2 && j == 5
        j += 1
      k += 1
    i += 1
  if diagram
    lines.push("32 0")
    lines.push("33 0")
  wassat_parse_cnf_native("p cnf [nv] [lines.size]\n" + lines.join("\n") + "\n")

describe "Project scheduling from DIMACS" ->
  it "infers the projection and refutes three jobs in two slots" ->
    w = i64[27]
    expect(wassat_project_auto(inferred_fixture(), w, clock_ms()+30000, 1)).to eq(true)
    expect(w[0]).to eq(3)
    expect(w[1]).to eq(2)
    expect(w[14]).to eq(5)
    expect(w[17]).to eq(10)
    expect(w[13]).to eq(1)

  it "recovers positive diagram roots and restores original auxiliary signs" ->
    w = i64[27]
    closed = inferred_fixture(false, false, true)
    expect(wassat_project_auto(closed, w, clock_ms()+30000, 1)).to eq(true)
    expect(w[17]).to eq(10)
    f = inferred_fixture(true, false, true)
    model = i64[37]
    expect(wassat_project_auto(f, w, clock_ms()+30000, 1, nil, model)).to eq(false)
    expect(wassat_model_satisfies?(f,model)).to eq(true)

  it "retains a simultaneous pair permitted in only the second slot" ->
    w = i64[27]
    f = inferred_fixture(true)
    model = i64[35]
    expect(wassat_project_auto(f, w, clock_ms()+30000, 1, nil, model)).to eq(false)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(w[14]).to eq(5)
    expect(w[17]).to eq(11)
    expect(w[11] > 1).to eq(true)

  it "declines incomplete encodings and expired searches" ->
    f = inferred_fixture(false, true)
    w = i64[27]
    expect(wassat_project_auto(f, w, clock_ms()+30000, 1)).to eq(false)
    expect(w[14] < 5).to eq(true)
    model = i64[35]
    expect(wassat_project_auto(f, i64[27], clock_ms()-1, 1, nil, model)).to eq(false)
    expect(model[0]).to eq(0)

  it "requires every immediate subset before using the transition table" ->
    sets = i64[4]
    sets[1] = 1
    sets[2] = 8
    sets[3] = 9
    arcs = i32[24]
    expect(wassat_project_transitions(sets, 4, arcs, 6)).to eq(true)
    expect(arcs[6+4]).to eq(3)
    expect(arcs[12]).to eq(3)
    expect(arcs[6+5]).to eq(0)
    sets[2] = 4
    expect(wassat_project_transitions(sets, 4, i32[24], 6)).to eq(false)

  it "fits a budget that forbids a joint choice but permits either choice alone" ->
    # Test job zero, and only on its first branch test job one's first mode.
    nodes = i64[16]
    nodes[8] = 1
    nodes[9] = 1
    nodes[13] = 2
    w = i64[27]
    w[0] = 2
    w[10] = clock_ms()+30000
    w[19] = 4
    jobs = i64[48]
    expect(wassat_project_budget_fit(nodes, 3, jobs, w, 0)).to eq(true)
    i = 0
    while i < 9
      cost = jobs[12+5*(i/3)] + jobs[36+5*(i%3)]
      expect(cost > w[4]).to eq(i == 0)
      i += 1

  it "reverses precedence, modes and prices together, dropping transitive edges" ->
    w = i64[27]
    w[0] = 3
    w[17] = 2
    jobs = i64[72]
    jobs[5] = 6
    jobs[29] = 4
    jobs[9] = 7
    wassat_project_ancestors(jobs, 3)
    patterns = i64[2]
    patterns[1] = 2
    prices = i64[11]
    prices[1] = 13
    prices[9] = 17
    rev = i64[72]
    wassat_project_reverse(jobs, w, patterns, prices, rev)
    expect(rev[5]).to eq(2)
    expect(rev[29]).to eq(4)
    expect(rev[55]).to eq(3)
    expect(rev[57]).to eq(7)
    expect(patterns[1]).to eq(32)
    expect(prices[7]).to eq(13)
    expect(prices[9]).to eq(17)

spec_summary

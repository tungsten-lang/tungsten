# spec: compiled -- exercises both native DIMACS storage layouts
use spec
use cyclic_bound_support

# A triangle on an eight-position circle. Each vertex owns one row, each
# column lists all vertices. Multiplication by 17 renumbers the 65 variables.
-> cycle_number(v)
  1 + (17*v) % 65

-> cycle_proposal_fixture(compact, broken)
  n = 8
  text = ""
  col = 0
  while col < n
    row = 0
    while row < n
      text += "[cycle_number(n*row+col)] "
      row += 1
    text += "0\n"
    col += 1
  u = 0
  while u < 3
    v = (u+1)%3
    a = 0
    while a < n
      b = 0
      while b < n
        if wassat_cycle_cost(a,b,2,n) > 0
          text += "-[cycle_number(u*n+a)] -[cycle_number(v*n+b)] 0\n"
        b += 1
      a += 1
    u += 1
  text += "-[cycle_number(4)] 0\n-[cycle_number(0)] [cycle_number(64)] 0\n"
  text += "-[cycle_number(64)] 0\n" if broken
  count = broken ? 83 : 82
  f = wassat_parse_cnf_native("p cnf 65 [count]\n[text]")
  cycle_proposal_layout(f,compact)

-> cycle_proposal_layout(f,compact)
  if compact
    count = f["flat_ncl"]
    lits = i32[f["flat_nlits"]]
    offs = i32[count+1]
    i = 0
    while i < lits.size
      lits[i] = f["flat_lits"][i]
      i += 1
    i = 0
    while i < count
      offs[i] = f["flat_offs"][i]
      i += 1
    offs[count] = lits.size
    f["flat_lits"] = lits
    f["flat_offs"] = offs
    f["flat_lens"] = i32[0]
    f["offs_sentinel"] = true
    f["flat_lits_bits"] = 32
  f

describe "Circular matrix proposals on renumbered variables" ->
  it "checks clique gaps through aliases in both storage layouts" ->
    edges = [[0,1],[1,2],[0,2]]
    [true,false].each -> (compact)
      f = cycle_proposal_layout(cycle_bound_fixture(8,3,edges,"",true),compact)
      answer = wassat_cycle_proposal(f,8,clock_ms()+1000,true,true)
      expect(answer["lane"]).to eq("cyclic_bound")
      expect(answer["meta"][18]).to eq(8)
      expect(answer["meta"][19]).to eq(3)

  it "requires every exclusion and explicit permission to refute" ->
    edges = [[0,1],[1,2],[0,2]]
    f = cycle_bound_fixture(8,3,edges)
    expect(wassat_cycle_proposal(f,8,clock_ms()+50)).to eq(nil)
    ["column","row","edge"].each -> (omit)
      f = cycle_proposal_layout(cycle_bound_fixture(8,3,edges,omit),true)
      expect(wassat_cycle_proposal(f,8,clock_ms()+50,true,true)).to eq(nil)

  it "verifies an overfull even-distance neighborhood in compact storage" ->
    edges = [[0,1],[0,2],[0,3],[0,4]]
    f = cycle_proposal_layout(cycle_bound_fixture(7,3,edges),true)
    answer = wassat_cycle_proposal(f,7,clock_ms()+1000,true,true)
    expect(answer["lane"]).to eq("cyclic_bound")
    expect(answer["meta"][2]).to eq(2)

  it "finds an ordering on a non-bipartite graph and lifts its flags" ->
    f = cycle_proposal_fixture(false,false)
    answer = wassat_cycle_proposal(f,8,clock_ms()+1000)
    expect(answer["meta"][2]).to eq(3)
    expect(answer["meta"][3]).to eq(2)
    expect(wassat_model_satisfies?(f,answer["model"])).to eq(true)

  it "accepts the same clauses with compact sentinel offsets" ->
    f = cycle_proposal_fixture(true,false)
    answer = wassat_cycle_proposal(f,8,clock_ms()+1000)
    expect(wassat_model_satisfies?(f,answer["model"])).to eq(true)

  it "rejects a candidate that cannot satisfy an extra unit" ->
    f = cycle_proposal_fixture(false,true)
    expect(wassat_cycle_proposal(f,8,clock_ms()+1000)).to eq(nil)

  it "honors an expired deadline" ->
    f = cycle_proposal_fixture(false,false)
    expect(wassat_cycle_proposal(f,8,clock_ms()-1)).to eq(nil)

spec_summary

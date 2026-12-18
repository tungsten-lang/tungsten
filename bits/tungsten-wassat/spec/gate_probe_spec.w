use spec
use ../lib/solver

# Each branch of 1 forces an auxiliary choice. Both values of that choice
# imply a literal, but the outer probe alone does not propagate it.
-> gp_choices(other)
  [[-1,7],[1,8],[-1,2,3],[-1,-2,4],[-1,-3,4],
    [1,5,6],[1,-5,other],[1,-6,other]]

describe "Probing the two children of a gate assumption" ->
  it "lifts a common consequence through both levels" ->
    s = Wassat.new(8,gp_choices(4),WASSAT_PROOF_NONE)
    links = i32[9]
    expect(s.probe_root_links(links,0)).to eq(true)
    expect(links[4]).to eq(0)
    t = Wassat.new(8,gp_choices(4),WASSAT_PROOF_NONE)
    expect(t.probe_root_links(links,0,true)).to eq(true)
    expect(links[4]).to eq(9)

  it "keeps opposite outcomes as an equivalence" ->
    s = Wassat.new(8,gp_choices(-4),WASSAT_PROOF_NONE)
    links = i32[9]
    expect(s.probe_root_links(links,0,true)).to eq(true)
    expect(links[4]).to eq(1)
    expect(s.solve_assuming_budget([-1,-4],100)["status"]).to eq(1)
    expect(s.solve_assuming_budget([1,4],100)["status"]).to eq(1)

  it "does not commit a value derived under just one parent" ->
    s = Wassat.new(9,gp_choices(9),WASSAT_PROOF_NONE)
    links = i32[10]
    expect(s.probe_root_links(links,0,true)).to eq(true)
    expect(links[4]).to eq(0)
    expect(links[9]).to eq(0)
    expect(s.solve_assuming_budget([-4],100)["status"]).to eq(1)
    expect(s.solve_assuming_budget([-9],100)["status"]).to eq(1)

  it "reports a conflict when neither child of either parent can hold" ->
    cs = gp_choices(4)
    cs.push([-1,-2,-4])
    cs.push([-1,-3,-4])
    cs.push([1,-5,-4])
    cs.push([1,-6,-4])
    s = Wassat.new(8,cs,WASSAT_PROOF_NONE)
    expect(s.probe_root_links(i32[9],0,true)).to eq(false)

spec_summary

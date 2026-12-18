use spec
use ../lib/strip_coloring

# Two columns of two sites. Only the first palette entry is needed
# to recover each edge. The full formula still has to be checked.
-> strip_example(extra)
  rows = ["1 2 3", "4 5 6", "7 8 9", "10 11 12",
          "-1 -4", "-4 -1", "-1 -4", "-2 -5", "-3 -6",
          "-7 -10", "-8 -11", "-9 -12"]
  rows.push("-1") if extra
  wassat_parse_cnf_native("p cnf 12 [rows.size]\n"+rows.join(" 0\n")+" 0\n")

describe "Periodic coloring of staggered strips" ->
  it "deduplicates both orientations of an edge" ->
    f = strip_example(false)
    adj = i32[4*WASSAT_STRIP_DEGREE]
    degree = i32[4]
    expect(wassat_strip_graph(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],4,3,adj,degree)).to eq(1)
    4.times -> (i) expect(degree[i]).to eq(1)
    expect(wassat_strip_graph(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],4,4,adj,degree)).to eq(0)

  it "reflects odd translations and rotates the colors in the next strip" ->
    f = strip_example(false)
    adj = i32[4*WASSAT_STRIP_DEGREE]
    degree = i32[4]
    wassat_strip_graph(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],4,3,adj,degree)
    xs = i32[4]
    ys = i32[4]
    4.times -> (i)
      xs[i] = i / 2
      ys[i] = i / 2+2*(i%2)
    expect(wassat_strip_orient(4,xs,ys)).to eq(4)
    sites = i32[4]
    shift = i32[4]
    diff = i32[4]
    expect(wassat_strip_fold(4,3,4,1,adj,degree,xs,ys,sites,shift,diff)).to eq(1)
    expect(sites[2]).to eq(1)
    expect(sites[3]).to eq(0)
    expect(shift[3]).to eq(1)
    expect(diff[1]).to eq(1)
    model = wassat_strip_period(f,4,3,4,1,adj,degree,xs,ys)
    expect(model[0]).to eq(1)
    expect(model[10]).to eq(11)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(wassat_strip_period(strip_example(true),4,3,4,1,adj,degree,xs,ys)).to eq(nil)

  it "declines coincident sites and edges folded onto the same color" ->
    xs = i32[2]
    ys = i32[2]
    ys[1] = 1
    expect(wassat_strip_orient(2,xs,ys)).to eq(0)
    xs[1] = 6
    adj = i32[2*WASSAT_STRIP_DEGREE]
    adj[0] = 1
    degree = i32[2]
    degree[0] = 1
    expect(wassat_strip_fold(2,3,2,2,adj,degree,xs,ys,i32[2],i32[2],i32[4])).to eq(0)

spec_summary

use spec
use cyclic_bound_support

-> quarter_fan
  edges = []
  a = 0
  while a < 3
    b = a+1
    while b < 8
      edges.push([a,b])
      b += 1
    a += 1
  edges

# The natural labeling has gap nine. The edges satisfy the interval
# for their actual quarter difference. Two other orders are crowded.
-> quarter_order_test(second, third)
  n = 40
  adj = i8[n*n]
  ne = 0
  a = 0
  while a < n
    b = a+1
    while b < n
      r = b / 10 - a / 10
      if r > 0 && b-a >= 9*r && b-a <= n-9*(4-r)
        adj[a*n+b] = 1
        ne += 1
      b += 1
    a += 1
  left = i32[ne]; right = i32[ne]; heads = i32[n+1]; occ = i32[2*ne]
  wassat_cycle_graph(n,adj,left,right,heads,occ,i32[n])
  color = i32[n]
  order = [0,second,third,6-second-third]
  a = 0
  while a < n
    color[a] = order[a / 10]
    a += 1
  wassat_quarter_crowded(n,1,left,right,heads,occ,color,i32[n],i32[n],i32[n],i32[4*n],i64[24],i64[4],0)

describe "Quarter displacements in circular packing" ->
  it "checks a crowd of overlapping four-cliques and all three orders" ->
    f = cycle_bound_fixture(8,2,quarter_fan(),"",true)
    result = wassat_cycle_proposal(f,8,clock_ms()+1500,true,true)
    expect(result["lane"]).to eq("cyclic_bound")
    proof = result["meta"]
    expect([proof[2],proof[18],proof[19]]).to eq([-2,8,18])
    i = 6
    while i <= 8
      expect(proof[i] > proof[i+3]).to eq(true)
      i += 1

  it "requires the actual matrix, exclusions, and implications" ->
    ["column","row","edge"].each -> (omit)
      f = cycle_bound_fixture(8,2,quarter_fan(),omit,true)
      expect(wassat_cycle_proposal(f,8,clock_ms()+150,true,true)).to eq(nil)

  it "finds two false orders and preserves a feasible order at equality" ->
    expect(quarter_order_test(1,3)).to eq(true)
    expect(quarter_order_test(2,1)).to eq(true)
    expect(quarter_order_test(1,2)).to eq(false)

  it "cannot infer consistency from a long cycle without short chords" ->
    n = 12
    adj = i8[n*n]
    i = 0
    while i < n-1
      adj[i*n+i+1] = 1
      i += 1
    adj[n-1] = 1
    left = i32[n]; right = i32[n]; heads = i32[n+1]; occ = i32[2*n]
    wassat_cycle_graph(n,adj,left,right,heads,occ,i32[n])
    expect(wassat_quarter_consistent(n,11,left,right,heads,occ,adj,i32[n],i32[n],i64[24],i64[4],0)).to eq(false)

  it "declines a triangle even when the two endpoints share a neighbor" ->
    left = i32[3]; right = i32[3]; heads = i32[4]; occ = i32[6]
    adj = i8[9]; adj[1] = 1; adj[2] = 1; adj[5] = 1
    wassat_cycle_graph(3,adj,left,right,heads,occ,i32[3])
    expect(wassat_quarter_cliques(3,left,right,heads,occ,adj,i32[4],i64[24],i64[4],0)).to eq(false)

spec_summary

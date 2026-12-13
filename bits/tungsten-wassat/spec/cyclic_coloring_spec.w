use spec
use ../lib/cyclic_coloring
use ../lib/cyclic_hubs

# One hub and an odd rim. Extra isolated vertices keep the degree of
# each rim vertex below the threshold used to select hubs.
-> hub_test_graph
  heads = i32[129]
  adj = i32[44]
  i = 0
  while i < 11
    heads[i+1] = 11+3*i
    adj[i] = i+1
    adj[11+3*i] = 0
    adj[12+3*i] = 1+(i+1)%11
    adj[13+3*i] = 1+(i+10)%11
    i += 1
  i = 12
  while i <= 128
    heads[i] = 44
    i += 1
  [heads,adj]

-> hub_test_arcs(width, centers, deadline)
  graph = hub_test_graph
  rng = i64[1]
  rng[0] = 1
  wassat_hub_arcs(128,width,graph[0],graph[1],centers,i32[128],rng,i64[2],deadline)

# The five-cycle has a circular coloring with five positions and
# separation two. Joining the endpoints of a two-edge path forbids it.
-> cycle_color_test_model(chord, deadline)
  left = i32[chord ? 6 : 5]
  right = i32[left.size]
  heads = i32[6]
  adj = i32[2*left.size]
  k = 0
  i = 0
  while i < 5
    left[i] = i
    right[i] = (i+1)%5
    adj[k] = (i+1)%5
    adj[k+1] = (i+4)%5
    k += 2
    if chord && (i == 0 || i == 2)
      adj[k] = 2-i
      k += 1
    heads[i+1] = k
    i += 1
  if chord
    left[5] = 0
    right[5] = 2
  wassat_cycle_color_model(5,5,left,right,heads,adj,i64[2],deadline)

describe "Circular labeling starts" ->
  it "reserves three distinct arcs around a hub with an odd rim" ->
    centers = i32[128]
    expect(hub_test_arcs(28,centers,clock_ms()+5000)).to eq(true)
    i = 0
    while i < 11
      v = centers[i+1]
      expect(v != centers[0]).to eq(true)
      expect(v != centers[1+(i+1)%11]).to eq(true)
      i += 1
    expect(hub_test_arcs(40,centers,clock_ms()+5000)).to eq(false)
    expect(hub_test_arcs(28,centers,clock_ms()-1)).to eq(false)

  it "separates neighbors across the wrap and declines infeasible projections" ->
    colors = cycle_color_test_model(false,clock_ms()+5000)
    expect(colors != nil).to eq(true)
    i = 0
    while i < 5
      gap = (5+colors[i]-colors[(i+1)%5])%5
      expect(gap == 2 || gap == 3).to eq(true)
      i += 1
    expect(cycle_color_test_model(true,clock_ms()+5000) == nil).to eq(true)
    expect(cycle_color_test_model(false,clock_ms()-1) == nil).to eq(true)

spec_summary

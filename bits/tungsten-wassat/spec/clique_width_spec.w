use spec
use ../lib/clique_width

-> width_cycle(n)
  adj = i64[n]
  n.times -> (i)
    adj[i] = (1 << ((i+1)%n)) | (1 << ((i+n-1)%n))
  adj

describe "Clique-width component splits" ->
  it "excludes three labels on an eight-cycle but permits four" ->
    graph = width_cycle(8)
    expect(wassat_width_possible(graph,8,3,clock_ms()+10000)).to eq(false)
    expect(wassat_width_possible(graph,8,4,clock_ms()+10000)).to eq(true)

  it "leaves a feasible two-label tree open" ->
    graph = i64[8]
    7.times -> (i)
      graph[i+1] = 1
      graph[0] |= 1 << (i+1)
    expect(wassat_width_possible(graph,8,2,clock_ms()+10000)).to eq(true)

  it "declines an inconclusive subset search on timeout" ->
    expect(wassat_width_possible(width_cycle(13),13,3,clock_ms()-1)).to eq(true)
spec_summary

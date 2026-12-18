use spec
use ../lib/cycle_frontier

# Convert zero-based undirected edges to opposite directed literals.
-> frontier_graph(n, edges, deadline, cuts = false)
  owner = i32[2*edges.size+1]
  arcs = i32[2*edges.size]
  start = i32[n+1]
  i = 0
  edges.each -> (e)
    owner[2*i+1] = e[0]+1
    owner[2*i+2] = e[1]+1
    i += 1
  n.times -> (v)
    start[v+1] = start[v]
    i = 1
    while i < owner.size
      if owner[i] == v+1
        arcs[start[v+1]] = i
        start[v+1] += 1
      i += 1
  order = i32[n]
  rank = i32[n]
  slot = i32[owner.size]
  chosen = i32[n]
  if cuts
    return false unless wassat_tour_cuts(n,start,arcs,owner,chosen,i64[3],deadline)
  else
    return false if wassat_tour_order(n,0,start,arcs,owner,order,rank,slot) == 0
    return false unless wassat_tour_search(n,start,arcs,owner,order,rank,slot,chosen,i64[3],deadline)
  a = i8[owner.size]
  b = i8[owner.size]
  return false unless wassat_tour_orient(n,0,start,arcs,owner,chosen,a)
  return false unless wassat_tour_orient(n,1,start,arcs,owner,chosen,b)
  i = 1
  while i < owner.size
    return false if a[i] != b[1+((i-1)^1)]
    i += 1
  true

describe "Hamiltonian cycles across a narrow cut" ->
  it "rejects a pair of subtours even with a connecting bridge" ->
    edges = [[0,1],[1,2],[2,0],[3,4],[4,5],[5,3]]
    expect(frontier_graph(6,edges,clock_ms()+5000)).to eq(false)
    edges.push([1,3])
    expect(frontier_graph(6,edges,clock_ms()+5000)).to eq(false)
    edges.push([2,4])
    expect(frontier_graph(6,edges,clock_ms()+5000)).to eq(true)
    expect(frontier_graph(6,edges,clock_ms()-1)).to eq(false)

  it "joins paths through the last vertex in either orientation" ->
    edges = [[0,1],[2,3],[0,3],[3,1],[2,1],[2,0]]
    expect(frontier_graph(4,edges,clock_ms()+5000)).to eq(true)

  it "eliminates disconnected cycle covers on a wide graph" ->
    edges = [[0,1],[1,2],[2,0],[3,4],[4,5],[5,3],[1,3]]
    expect(frontier_graph(6,edges,clock_ms()+5000,true)).to eq(false)
    edges.push([2,4])
    expect(frontier_graph(6,edges,clock_ms()+5000,true)).to eq(true)
    expect(frontier_graph(6,edges,clock_ms()-1,true)).to eq(false)

  it "traverses a regular region between its two exits" ->
    # K4 minus one edge, closed through two degree-two vertices.
    edges = [[0,1],[0,2],[1,2],[1,3],[2,3],[3,4],[4,5],[5,0]]
    expect(frontier_graph(6,edges,clock_ms()+5000,true)).to eq(true)

spec_summary

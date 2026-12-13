# Use a small circular coloring as a starting order. With p colors and
# minimum separation two, endpoints cannot use the same or neighboring
# arcs. This relaxes the requirement that every label be distinct. The
# shift and reflection symmetries let us fix a hub and orient one edge.
# Neither failure nor success decides the original formula.
use solver
use label_swaps

-> wassat_cycle_color_model(n, p, left, right, heads, adj, stop, deadline)
  clauses = []
  hub = 0
  u = 0
  while u < n
    hub = u if heads[u+1]-heads[u] > heads[hub+1]-heads[hub]
    row = []
    i = 0
    while i < p
      x = 1+u*p+i
      row.push(x)
      j = i+1
      while j < p
        clauses.push([-x,-(1+u*p+j)])
        j += 1
      i += 1
    clauses.push(row)
    u += 1
  return nil if heads[hub+1] == heads[hub]
  v = adj[heads[hub]]
  j = heads[hub]+1
  while j < heads[hub+1]
    y = adj[j]
    v = y if heads[y+1]-heads[y] > heads[v+1]-heads[v]
    j += 1
  clauses.push([1+hub*p])
  half = []
  i = 2
  while i <= p / 2
    half.push(1+v*p+i)
    i += 1
  clauses.push(half)
  e = 0
  while e < left.size
    if (e & 255) == 0 && (clock_ms() >= deadline || wassat_stop_load(stop) != 0)
      return nil
    a = left[e]*p+1
    b = right[e]*p+1
    i = 0
    while i < p
      clauses.push([-(a+i),-(b+(i+p-1)%p)])
      clauses.push([-(a+i),-(b+i)])
      clauses.push([-(a+i),-(b+(i+1)%p)])
      # Propagate in the other direction too. As soon as the last
      # supporting color disappears, eliminate the endpoint's color.
      support = [-(a+i)]
      other = [-(b+i)]
      t = 2
      while t <= p-2
        support.push(b+(i+t)%p)
        other.push(a+(i+t)%p)
        t += 1
      clauses.push(support)
      clauses.push(other)
      i += 1
    e += 1
  solver = Wassat.new(n*p,clauses,0,0)
  solver.disable_walk
  solver.set_positive_phases
  solver.set_stop_cell(stop)
  solver.set_prop_stop(2000000)
  return nil if clock_ms() >= deadline
  answer = solver.solve_assuming_budget([],6000)
  return nil unless answer["status"] == 1
  colors = i32[n]
  answer["model"].each -> (lit)
    if lit > 0
      colors[(lit-1) / p] = (lit-1)%p
  colors

# Fit an odd number of arcs into twice the circumference. Half of an
# extra color is useful when the requested gap falls between integer
# colorings. Randomize within each arc before refining the label order.
-> wassat_cycle_color_refine(n, width, left, right, heads, adj, perm, cost, at, stop, deadline, m)
  p = (n / width)*2+1
  return false if p < 5 || p > 13 || p*width > 2*n
  return false if n*p > 8000 || p*left.size > 32000
  colors = wassat_cycle_color_model(n,p,left,right,heads,adj,stop,deadline)
  return false if colors == nil || clock_ms() >= deadline
  rng = i64[1]
  rng[0] = 1
  i = 0
  while i < n
    j = wassat_xorshift32(rng)%(i+1)
    perm[i] = perm[j]
    perm[j] = i
    i += 1
  counts = i32[p]
  i = 0
  while i < n
    counts[colors[i]] += 1
    i += 1
  i = 1
  while i < p
    counts[i] += counts[i-1]
    i += 1
  i = n
  while i > 0
    i -= 1
    v = perm[i]
    counts[colors[v]] -= 1
    at[counts[colors[v]]] = v
  wassat_label_refine(n,heads,adj,perm,cost,at,rng,1500000,~2.0,stop,deadline,m) == 0

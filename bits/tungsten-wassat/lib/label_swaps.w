# Linear and circular antibandwidth share a swap kernel. The caller
# supplies the penalty at each absolute distance and a compact adjacency list.
use atomic_stop
use xorshift

# Swapping two labels preserves the distance on the edge joining them.
-> wassat_label_delta(u, x, except, heads, adj, perm, cost) (i64 i64 i64 i32[] i32[] i32[] i32[]) i64
  y = perm[u] ## i64
  sum = 0 ## i64
  i = heads[u] ## i64
  while i < heads[u+1]
    v = adj[i] ## i64
    if v != except
      z = perm[v] ## i64
      sum += cost[x > z ? x-z : z-x] - cost[y > z ? y-z : z-y]
    i += 1
  sum

# Cool both the swap radius and the acceptable increase in total deficit.
# Keep occasional long swaps so a vertex can escape its current neighborhood.
-> wassat_label_swaps(n, heads, adj, perm, cost, at, rng, steps, heat, stop, deadline, m) (i64 i32[] i32[] i32[] i32[] i32[] i64[] i64 f64 i64[] i64 i64[]) i64
  i = 0 ## i64
  while i < n
    j = wassat_xorshift32(rng) % (i+1) ## i64
    at[i] = at[j]
    at[j] = i
    i += 1
  wassat_label_refine(n,heads,adj,perm,cost,at,rng,steps,heat,stop,deadline,m)

# Refine an existing order. at[label] gives its vertex and perm is rebuilt
# here so the random and graph-derived starts use the same swap kernel.
-> wassat_label_refine(n, heads, adj, perm, cost, at, rng, steps, heat, stop, deadline, m) (i64 i32[] i32[] i32[] i32[] i32[] i64[] i64 f64 i64[] i64 i64[]) i64
  i = 0 ## i64
  while i < n
    perm[at[i]] = i
    i += 1
  score = 0 ## i64
  i = 0
  while i < n
    t = heads[i] ## i64
    while t < heads[i+1]
      v = adj[t] ## i64
      if v > i
        diff = perm[i]-perm[v] ## i64
        score += cost[diff < 0 ? -diff : diff]
      t += 1
    i += 1
  step = 0 ## i64
  while score > 0 && step < steps
    return -1 if (step & 2047) == 0 && (wassat_stop_load(stop) != 0 || (deadline > 0 && clock_ms() >= deadline))
    x = wassat_xorshift32(rng) % n ## i64
    f = ~1.0 - step / (steps*~1.0) ## f64
    y = 0 ## i64
    if (wassat_xorshift32(rng) & 7) == 0
      y = wassat_xorshift32(rng) % n
    else
      radius = 2 + ((f*f*n*~0.2) ## i64) ## i64
      d = 1 + wassat_xorshift32(rng) % radius ## i64
      y = (x + ((wassat_xorshift32(rng) & 1) != 0 ? d : n-d)) % n
    if x != y
      a = at[x] ## i64
      b = at[y] ## i64
      delta = wassat_label_delta(a,y,b,heads,adj,perm,cost) ## i64
      delta += wassat_label_delta(b,x,a,heads,adj,perm,cost)
      take = delta <= 0
      unless take
        draw = wassat_xorshift32(rng) / ~4294967296.0 ## f64
        take = draw < Math.exp(-delta / (heat*f*f*f*f+~0.08))
      if take
        at[x] = b
        at[y] = a
        perm[a] = y
        perm[b] = x
        score += delta
    step += 1
  m[7] += step
  score

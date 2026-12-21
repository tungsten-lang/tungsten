use spec
use ../lib/mdd_packing

# Build a layered-MDD multi-bin packing CNF:
# n_bins bins with per-bin capacities caps[0..n_bins-1], n_jobs items with weights[0..n_jobs-1].
# If skip_early is true, a node whose remaining items all fit transitions straight to TRUE,
# exercising skipped-layer soundness in dual ascent and capacity bounds.
-> build_mdd_packing_cnf(caps, weights, skip_early = false)
  m = caps.size
  n_jobs = weights.size
  # Suffix weight sums for early TRUE collapse.
  rem_sum = i64[n_jobs + 1]
  j = n_jobs - 1
  while j >= 0
    rem_sum[j] = rem_sum[j + 1] + weights[j]
    j -= 1

  clauses = []
  # Job variables x_{j, b} = j * m + b + 1 (1-indexed).
  j = 0
  while j < n_jobs
    alo = []
    b = 0
    while b < m
      alo.push(j * m + b + 1)
      b += 1
    clauses.push(alo.join(" "))
    j += 1

  # Allocate internal MDD nodes per bin top-down so x < u < ch, and place
  # TRUE/FALSE terminals at the highest variable numbers.
  next_v = n_jobs * m + 1
  # Represent each bin's MDD as nodes (layer, load) -> var id.
  # First pass: collect reachable internal states per bin, top-down by layer.
  bin_maps = []
  bin_roots = []
  b = 0
  while b < m
    cap = caps[b]
    nmap = {}
    layers = []
    j = 0
    while j < n_jobs
      layers.push([])
      j += 1
    # BFS top-down from (0, 0).
    layers[0].push(0)
    nmap["0:0"] = next_v
    bin_roots.push(next_v)
    next_v += 1
    j = 0
    while j < n_jobs
      w = weights[j]
      li = 0
      while li < layers[j].size
        load = layers[j][li]
        # Explore lo (load) and hi (load + w) if next layer exists.
        if j + 1 < n_jobs
          # lo child
          if !(skip_early && load + rem_sum[j + 1] <= cap)
            klo = "[j + 1]:[load]"
            if !nmap.has_key?(klo)
              nmap[klo] = next_v; next_v += 1
              layers[j + 1].push(load)
          # hi child
          if load + w <= cap && !(skip_early && load + w + rem_sum[j + 1] <= cap)
            khi = "[j + 1]:[load + w]"
            if !nmap.has_key?(khi)
              nmap[khi] = next_v; next_v += 1
              layers[j + 1].push(load + w)
        li += 1
      j += 1
    bin_maps.push([nmap, layers])
    b += 1

  t_true = next_v; next_v += 1
  t_false = next_v; next_v += 1
  clauses.push("[t_true]")
  clauses.push("-[t_false]")

  b = 0
  while b < m
    cap = caps[b]
    nmap = bin_maps[b][0]
    layers = bin_maps[b][1]
    clauses.push("[bin_roots[b]]")
    j = 0
    while j < n_jobs
      w = weights[j]
      x = j * m + b + 1
      li = 0
      while li < layers[j].size
        load = layers[j][li]
        u = nmap["[j]:[load]"]
        lo_v = t_true
        if j + 1 < n_jobs
          klo = "[j + 1]:[load]"
          lo_v = nmap.has_key?(klo) ? nmap[klo] : t_true
        hi_v = t_false
        if load + w <= cap
          if j + 1 == n_jobs
            hi_v = t_true
          else
            khi = "[j + 1]:[load + w]"
            hi_v = nmap.has_key?(khi) ? nmap[khi] : t_true
        clauses.push("-[u] [x] [lo_v]")
        clauses.push("-[u] -[x] [hi_v]")
        li += 1
      j += 1
    b += 1

  nv = next_v - 1
  "p cnf [nv] [clauses.size]\n" + clauses.join(" 0\n") + " 0\n"

describe "Layered-MDD multi-bin packing solver" ->
  it "proves UNSAT via dual-weight ascent on infeasible packing" ->
    # 2 bins of capacity 3 cannot hold three items of weight 2.
    cnf = build_mdd_packing_cnf([3, 3], [2, 2, 2], true)
    f = wassat_parse_cnf_native(cnf)
    work = i64[4]
    res = wassat_mdd_packing_solve(f, clock_ms() + 10000, work)
    expect(res["status"]).to eq(-1)

  it "proves UNSAT via exact branch-and-bound when total weight fits" ->
    # 3 bins of cap 7 (sum 21), items [4,4,4,3,2,2,2] (sum 21): UNSAT because
    # three 4s need separate bins leaving capacities 3,3,3 which cannot pack 3+2+2+2.
    cnf = build_mdd_packing_cnf([7, 7, 7], [4, 4, 4, 3, 2, 2, 2], true)
    f = wassat_parse_cnf_native(cnf)
    work = i64[4]
    res = wassat_mdd_packing_solve(f, clock_ms() + 10000, work)
    expect(res["status"]).to eq(-1)

  it "recovers verified SAT models and handles skipped-layer early TRUE transitions" ->
    # Relaxing one bin capacity from 7 to 8 turns the UNSAT instance above into SAT.
    cnf = build_mdd_packing_cnf([8, 7, 7], [4, 4, 4, 3, 2, 2, 2], true)
    f = wassat_parse_cnf_native(cnf)
    work = i64[4]
    res = wassat_mdd_packing_solve(f, clock_ms() + 10000, work)
    expect(res["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, res["model"])).to eq(true)

    # Exact zero-slack SAT with early-TRUE skipping on remaining small items.
    cnf2 = build_mdd_packing_cnf([7, 7, 7], [5, 4, 4, 3, 3, 2], true)
    f2 = wassat_parse_cnf_native(cnf2)
    res2 = wassat_mdd_packing_solve(f2, clock_ms() + 10000, i64[4])
    expect(res2["status"]).to eq(1)
    expect(wassat_model_satisfies?(f2, res2["model"])).to eq(true)

  it "declines formulas without layered MDD structure" ->
    f = wassat_parse_cnf_native("p cnf 12 10\n1 2 3 0\n-1 -2 0\n4 5 6 0\n-4 -5 0\n7 8 9 0\n-7 -8 0\n10 11 12 0\n-10 -11 0\n1 4 7 0\n2 5 8 0\n")
    res = wassat_mdd_packing_solve(f, clock_ms() + 5000, i64[4])
    expect(res["status"]).to eq(0)

spec_summary

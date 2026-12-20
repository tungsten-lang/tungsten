# For each inconsistent valuation, falsifying all the outer literals
# propagates along the chain to a conflict. Resolve in postorder to
# establish a unit, then omit that variable from subsequent splits.
use chain_tables
use resolution_cover
use projection

+ WassatChainTableDRAT
  -> new(@out)

  -> derive(f,ci,pins,trace,deadline)
    n = f["nvars"]; nc = f["flat_ncl"]
    return false if ci < -1 || ci == nc || trace[0] == 0 || (ci >= 0 && nc-ci > 250000)
    seen = i8[n+1]; p = 1
    while p <= trace[0]
      return false if clock_ms() >= deadline
      count = trace[p]; p += 1; xs = []
      while count > 0
        x = trace[p]; p += 1; count -= 1
        xs.push(x) if seen[x] == 0 && !xs.include?(x)
      if ci == -1 && p > trace[0]
        @out.exclude_all(xs,0,[])
        return true
      while !xs.empty?
        x = xs.pop
        @out.exclude_all(xs,0,[pins[x] > 0 ? x : 0-x])
        seen[x] = 1

    project = WassatProjection.new(@out,n)
    ls = f["flat_lits"]; os = f["flat_offs"]; ns = f["flat_lens"]
    while ci < nc
      return false if (ci & 4095) == 0 && clock_ms() >= deadline
      j = os[ci]; stop = j+ns[ci]; ci += 1
      row = []; satisfied = false
      while j < stop
        x = ls[j]; j += 1
        if pins[x.abs] == 0
          row.push(x)
        elsif (pins[x.abs] > 0) == (x > 0)
          satisfied = true
          break
      unless satisfied
        project.add(row)
        return true if row.empty?
    project.solve(deadline,1000000)

  # Large, nonadjacent resolution chains can share auxiliary wires.
  # A complete cover proves a conflict directly. For all-but-one
  # covers derive the remaining assignment, one coordinate at a time.
  -> resolution(f,deadline)
    trace = i32[20+21*12]
    meta = wassat_resolution_cover_refute(f,i64[2],deadline,trace)
    return false unless meta[0] == -1
    @out.start_prefix
    i = 0
    while i < meta[1]
      return false if clock_ms() >= deadline
      p = 20+21*i; count = trace[p]; xs = []; j = 1
      while j <= count.abs
        xs.push(trace[p+j]); j += 1
      if count < 0
        @out.exclude_all(xs,0,[])
        return true
      while !xs.empty?
        x = xs.pop
        @out.exclude_all(xs,0,[x])
      i += 1
    @out.clause
    true

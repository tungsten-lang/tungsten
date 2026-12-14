# SAT proposals for discrepancy-three sequential counters. For a completely
# multiplicative sign sequence, every sum along d, 2d, ... is the ordinary
# prefix sum times f(d). This lets one small search cover every stride.
# See Konev and Lisitsa, "Computer-Aided Proof of Erdős Discrepancy
# Properties", on searching the multiplicative subfamily. Restricting the
# family can lose models, so failure always returns control to the portfolio.
use solver

# Infer the number of signs from the first threshold. A stride spanning
# exactly two pairs has no counter, three pairs need only one direction
# of its definition, and longer runs use 17 clauses per saved pair.
-> wassat_edp_length(formula)
  return 0 if formula["flat_lits_bits"] == 32 || formula["flat_ncl"] < 13
  lens = formula["flat_lens"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lits = formula["flat_lits"] ## i64[]
  return 0 if lens.size < 3 || offs.size < 3
  i = 0
  while i < 3
    p = offs[i]
    return 0 if lens[i] != 4 || p < 0 || p > lits.size - 4
    j = 0
    while j < 4
      break if i == 2 && j == 3
      return 0 if lits[p + j] != (i == 1 ? -1 - j : j + 1)
      j += 1
    i += 1
  n = -lits[offs[2] + 3] - 1
  return 0 if n < 6 || n > 130000
  nv = n
  nc = 0
  d = 1
  while 4 * d <= n
    pairs = n / (2 * d)
    nv += 2 * (pairs - 2)
    nc += pairs == 2 ? 2 : (pairs == 3 ? 13 : 17 * (pairs - 2))
    d += 1
  nv == formula["nvars"] && nc == formula["flat_ncl"] ? n : 0

# Threshold D_i >= j. The two constant literals are outside the CNF.
# Orient each threshold so the default negative phase prefers D_i = 0.
-> wassat_edp_threshold(i, j, lo, hi, base, top) (i64 i64 i64[] i64[] i64[] i64) i64
  return top if j <= lo[i]
  return -top if j > hi[i]
  v = base[i] + j ## i64
  j > 0 ? v : -v

-> wassat_edp_clause(clauses, top, a, b, x = 0)
  return if a == top || b == top
  row = []
  row.push(x) if x != 0
  row.push(a) if a != -top
  row.push(b) if b != -top
  clauses.push(row)

# A positive step takes D_v = D_u + x, with x the Boolean flip of a
# prime. Reverse the edge for a negative step. At level j, Q_j is true
# iff P_j or (x and P_{j-1}). Include hi[u]+1 even if Q is constant
# there, to prohibit a step through the upper boundary.
-> wassat_edp_search(steps, count, lo, hi, primes, work, deadline)
  i = 1
  while i <= count
    lo[i] = lo[i].max(lo[i - 1] - (steps[i] < 0 ? 1 : 0))
    hi[i] = hi[i].min(hi[i - 1] + (steps[i] > 0 ? 1 : 0))
    i += 1
  i = count
  while i > 0
    lo[i - 1] = lo[i - 1].max(lo[i] - (steps[i] > 0 ? 1 : 0))
    hi[i - 1] = hi[i - 1].min(hi[i] + (steps[i] < 0 ? 1 : 0))
    i -= 1
  nv = primes
  base = i64[count + 1]
  while i <= count
    return nil if lo[i] > hi[i]
    base[i] = nv - lo[i]
    nv += hi[i] - lo[i]
    i += 1
  top = nv + 1
  clauses = []
  i = 1
  while i <= count
    return nil if (i & 1023) == 0 && clock_ms() >= deadline
    u = steps[i] > 0 ? i - 1 : i
    v = steps[i] > 0 ? i : i - 1
    x = steps[i].abs
    j = lo[i] + 2
    while j <= hi[i]
      a = wassat_edp_threshold(i, j, lo, hi, base, top)
      b = wassat_edp_threshold(i, j - 1, lo, hi, base, top)
      clauses.push([-a, b])
      j += 1
    j = lo[u] + 1
    while j <= hi[u] + 1
      p = wassat_edp_threshold(u, j, lo, hi, base, top)
      r = wassat_edp_threshold(u, j - 1, lo, hi, base, top)
      q = wassat_edp_threshold(v, j, lo, hi, base, top)
      wassat_edp_clause(clauses, top, -p, q)
      wassat_edp_clause(clauses, top, -q, r)
      wassat_edp_clause(clauses, top, -q, p, x)
      wassat_edp_clause(clauses, top, -r, q, -x)
      j += 1
    i += 1
  work[2] = nv
  work[3] = clauses.size
  return nil if clock_ms() >= deadline
  solver = Wassat.new(nv, clauses, 0, 0)
  solver.disable_walk
  solver.set_prop_stop(20000000)
  answer = solver.solve_assuming_budget([], 30000)
  work[4] = answer["conflicts"]
  work[5] = answer["decisions"]
  work[6] = answer["props"]
  return nil if answer["status"] != 1 || clock_ms() >= deadline
  flips = i8[primes + 1]
  answer["model"].each -> (x)
    flips[x] = 1 if x > 0 && x <= primes
  flips

# Start with the nonprincipal character mod 3 extended by f(3) = -1.
# Keep its last balanced prefix before the first discrepancy violation.
# Only larger primes can change, and with the cutoff >= floor(sqrt(n))
# each index contains at most one such factor. Relative to the initial
# sequence g, a flip at p changes the prefix sum by -2*g(i) at every
# multiple i of p. Between adjustable terms intersect the bounds on
# D = (sum(g) - sum(f))/2, eliminating all those constant steps.
-> wassat_edp_sequence(n, work, deadline)
  signs = i8[n + 1]
  balance = 0
  cutoff = 0
  failed = false
  i = 1
  while i <= n
    signs[i] = i % 3 == 0 ? -signs[i / 3] : (i % 3 == 1 ? 1 : -1)
    balance += signs[i]
    failed = true if balance.abs > 3
    cutoff = i if !failed && balance == 0
    i += 1
  return signs unless failed
  return nil if (cutoff + 1) * (cutoff + 1) <= n || clock_ms() >= deadline
  factor = i64[n + 1]
  primes = 0
  i = 2
  while i <= n
    if factor[i] == 0
      primes += 1 if i > cutoff
      j = i
      while j <= n
        factor[j] = i > cutoff ? primes : -1
        j += i
    i += 1
  work[1] = primes
  steps = i64[n + 1]
  lo = i64[n + 1]
  hi = i64[n + 1]
  count = 0
  balance = 0
  i = 1
  while i <= n
    balance += signs[i]
    lower = (balance - 3 + (i % 2 == 0 ? 1 : 0)) / 2
    upper = (balance + 3 - (i % 2 == 0 ? 1 : 0)) / 2
    if factor[i] > 0
      count += 1
      steps[count] = signs[i] * factor[i]
      lo[count] = lower
      hi[count] = upper
    else
      lo[count] = lower if lower > lo[count]
      hi[count] = upper if upper < hi[count]
    i += 1
  flips = wassat_edp_search(steps, count, lo, hi, primes, work, deadline)
  return nil if flips == nil
  i = 1
  while i <= n
    signs[i] = -signs[i] if factor[i] > 0 && flips[factor[i]] != 0
    i += 1
  signs

# Each saved pair has two bits for prefix sums >= 0 and >= 2.
# Reconstruct every counter and verify the original, unrestricted CNF.
-> wassat_discrepancy(formula, deadline, work)
  return nil if work.size < 7 || clock_ms() >= deadline
  n = wassat_edp_length(formula)
  return nil if n == 0
  work[0] = n
  signs = wassat_edp_sequence(n, work, deadline)
  return nil if signs == nil
  model = i64[formula["nvars"]]
  i = 1
  while i <= n
    model[i - 1] = signs[i] * i
    i += 1
  at = n
  d = 1
  while d * 6 <= n
    balance = signs[d] + signs[2 * d]
    i = 4 * d
    while i + 2 * d <= n
      balance += signs[i - d] + signs[i]
      model[at] = balance >= 0 ? at + 1 : -1 - at
      model[at + 1] = balance >= 2 ? at + 2 : -2 - at
      at += 2
      i += 2 * d
    d += 1
  return nil if at != model.size || clock_ms() >= deadline || !wassat_model_satisfies?(formula, model)
  model

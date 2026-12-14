# SAT proposals for group ring units over F2. A multiplication table
# partitions a square array of AND gates into parity equations. Search
# for two supports related by a permutation of order dividing four and
# inversion. The symmetry is a hypothesis, never an UNSAT argument.
#
# The rotation in a two-generator basis and twisted inverse relation
# are motivated by G. Gardam, Non-trivial units of complex group rings,
# section 4, https://arxiv.org/abs/2312.05240. No support coefficients
# are supplied. The input gives the products, inverses and search rows.
use model_proposal

# Two support vectors with the identity fixed and a nontriviality clause
# each, followed by the row-major products. The parity circuits must be
# disjoint. Their connected components suffice for a guess at the table.
# Only full original-clause replay can accept any such guess.
-> wassat_unit_table(lits, offs, lens, nv, nc, n, table, inverse, deadline) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64) i64
  first = 2 * n + 1 ## i64
  ci = 0 ## i64
  while ci < nc
    return 0 if (ci & 4095) == 0 && clock_ms() >= deadline
    return 0 if lens[ci] < 1 || offs[ci] < 0 || offs[ci] > lits.size - lens[ci]
    ci += 1
  return 0 unless lits[offs[0]] == 1 && lits[offs[2]] == n + 1
  i = 1 ## i64
  while i < n
    return 0 unless lits[offs[1] + i - 1] == 1 + i && lits[offs[3] + i - 1] == n + 1 + i
    i += 1
  i = 0
  ci = 4
  while i < n * n
    x = first + i ## i64
    a = 1 + i / n ## i64
    b = n + 1 + i % n ## i64
    p = offs[ci] ## i64
    q = offs[ci + 1] ## i64
    r = offs[ci + 2] ## i64
    return 0 unless lens[ci] == 2 && lens[ci + 1] == 2 && lens[ci + 2] == 3
    return 0 unless lits[p] == -x && lits[p + 1] == a && lits[q] == -x && lits[q + 1] == b
    return 0 unless lits[r] == -a && lits[r + 1] == -b && lits[r + 2] == x
    i += 1
    ci += 3
  parent = i64[nv + 1]
  i = first
  while i <= nv
    parent[i] = i
    i += 1
  while ci < nc
    return 0 if (ci & 4095) == 0 && clock_ms() >= deadline
    return 0 if lens[ci] > 4
    j = offs[ci] ## i64
    root = 0 ## i64
    while j < offs[ci] + lens[ci]
      v = lits[j].abs ## i64
      return 0 if v < first || v > nv
      u = wassat_proposal_root(parent, v) ## i64
      root = u if root == 0
      parent[u] = root
      j += 1
    ci += 1
  # The identity row names the elements in the ball. Products outside
  # the ball still have equations but cannot be support positions.
  ids = i64[nv + 1]
  size = 0 ## i64
  i = 0
  while i < n * n
    u = wassat_proposal_root(parent, first + i) ## i64
    if ids[u] == 0
      size += 1
      ids[u] = size
    table[i] = ids[u] - 1
    return 0 if i < n && table[i] != i
    return 0 if i % n == 0 && table[i] != i / n
    i += 1
  i = 0
  while i < n
    j = 0 ## i64
    found = -1 ## i64
    while j < n
      if table[i * n + j] == 0
        return 0 if found >= 0 || table[j * n + i] != 0
        found = j
      j += 1
    return 0 if found < 0
    inverse[i] = found
    i += 1
  size

# Extend a proposed map on generators by left multiplication. First use
# the generator images to find phi. Then use every known phi(i) to
# extend T(j) = phi(j) * offset, even across gaps at the ball boundary.
-> wassat_unit_extend(table, n, images, offset, result) (i64[] i64 i64[] i64 i64[]) bool
  queue = i64[n]
  i = 0 ## i64
  while i < n
    result[i] = -1
    i += 1
  result[0] = offset
  count = 1 ## i64
  at = 0 ## i64
  while at < count
    j = queue[at] ## i64
    at += 1
    i = 1
    while i < n
      if images[i] >= 0
        x = table[i * n + j] ## i64
        y = table[images[i] * n + result[j]] ## i64
        if x < n && y < n
          if result[x] < 0
            result[x] = y
            queue[count] = x
            count += 1
          elsif result[x] != y
            return false
      i += 1
  true

# Choose one bit per opposite pair of a four-cycle. The left support
# is invariant under T^2. The right support is inv(T(left)). Ignore
# elements outside complete cycles. Both supports must contain identity.
-> wassat_unit_cycles(twist, label, n) (i64[] i64[] i64) i64
  i = 0 ## i64
  while i < n
    label[i] = -1
    i += 1
  count = 0 ## i64
  i = 0
  while i < n
    if label[i] < 0 && twist[i] >= 0
      j = twist[twist[i]] ## i64
      if j >= 0 && twist[j] >= 0 && twist[twist[j]] == i
        return 0 if count >= 63
        label[i] = count
        label[j] = count
        count += 1
    i += 1
  label[0] < 0 ? 0 : count

# A monomial is a bit mask with one or two bits, since x*x = x. Group
# them by output element and cancel repeated products modulo two.
-> wassat_unit_polynomials(table, inverse, twist, label, head, terms, ends, n) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64) i64
  links = i64[n * n]
  i = 0 ## i64
  while i < n
    if label[i] >= 0
      j = 0 ## i64
      while j < n
        if label[j] >= 0
          group = table[i * n + inverse[twist[j]]] ## i64
          slot = i * n + j ## i64
          links[slot] = head[group]
          head[group] = slot + 1
        j += 1
    i += 1
  masks = i64[63]
  rows = 0 ## i64
  used = 0 ## i64
  group = 0 ## i64
  while group < head.size
    link = head[group] ## i64
    active = 0 ## i64
    while link > 0
      slot = link - 1 ## i64
      link = links[slot]
      a = label[slot / n] ## i64
      b = label[slot % n] ## i64
      lo = a < b ? a : b ## i64
      hi = a < b ? b : a ## i64
      active |= 1 << lo
      masks[lo] ^= 1 << hi
    before = used ## i64
    while active != 0
      lo = ctz(active) ## i64
      active &= active - 1
      bits = masks[lo] ## i64
      masks[lo] = 0
      while bits != 0
        terms[used] = (1 << lo) | (bits & (0 - bits))
        used += 1
        bits &= bits - 1
    if group == 0 || used != before
      ends[rows] = used
      rows += 1
    group += 1
  rows

# Only the identity equation has odd parity. Substitute the current
# assignment, XOR linear terms together and propagate unit equations
# or an isolated quadratic required to equal one. Branch on a short
# residual equation. A zero result always means "no proposal".
-> wassat_unit_dfs(terms, ends, rows, yes, no, need, work) (i64[] i64[] i64 i64 i64 i64 i64[]) i64
  work[0] += 1
  return 0 if work[0] > work[1]
  pick = 0 ## i64
  while true
    return 0 if clock_ms() >= work[2]
    require_one = 0 ## i64
    require_zero = 0 ## i64
    best = 1000000 ## i64
    pick = 0
    row = 0 ## i64
    at = 0 ## i64
    while row < rows
      parity = row == 0 ? 1 : 0 ## i64
      linear = 0 ## i64
      pairs = 0 ## i64
      count = 0 ## i64
      while at < ends[row]
        term = terms[at] ## i64
        at += 1
        next if (term & no) != 0
        term &= yes ^ -1
        if term == 0
          parity ^= 1
        elsif (term & (term - 1)) == 0
          linear ^= term
        else
          pairs |= term
          count += 1
      if count == 0 && linear == 0
        return 0 if parity != 0
      elsif count == 0 && (linear & (linear - 1)) == 0
        if parity == 1
          require_one |= linear
        else
          require_zero |= linear
      elsif count == 1 && linear == 0 && parity == 1
        require_one |= pairs
      else
        score = 3 * count + popcount(linear) ## i64
        if score < best
          best = score
          pick = linear != 0 ? linear : pairs
      row += 1
    return 0 if (require_zero & require_one) != 0
    break if (require_one | require_zero) == 0
    yes |= require_one
    no |= require_zero
  if pick == 0
    return yes if (yes & need) != 0
    free = need & (no ^ -1) ## i64
    return 0 if free == 0
    return yes | (free & (0 - free))
  bit = pick & (0 - pick) ## i64
  answer = wassat_unit_dfs(terms, ends, rows, yes, no | bit, need, work)
  return answer if answer != 0
  wassat_unit_dfs(terms, ends, rows, yes | bit, no, need, work)

-> wassat_unit_candidate(table, inverse, twist, label, n, groups, work)
  need = 0 ## i64
  i = 1
  while i < n
    need |= 1 << label[i] if label[i] >= 0
    i += 1
  return 0 if need == 0
  head = i64[groups]
  terms = i64[n * n]
  ends = i64[groups]
  rows = wassat_unit_polynomials(table, inverse, twist, label, head, terms, ends, n)
  required = (1 << label[0]) | (1 << label[twist[0]]) ## i64
  wassat_unit_dfs(terms, ends, rows, required, 0, need, work)

-> wassat_unit_orbits(formula, deadline, work)
  return nil if formula["flat_lits_bits"] == 32 || work.size < 7 || clock_ms() >= deadline
  nv = formula["nvars"]; nc = formula["flat_ncl"]
  lens = formula["flat_lens"] ## i64[]
  return nil if nc < 4 || nc > 1500000 || lens.size < nc || lens[0] != 1 || lens[2] != 1
  n = lens[1] + 1
  return nil if n < 5 || n > 384 || lens[3] != n - 1 || nv < n * n + 2 * n || nv > 500000
  return nil if nc <= 4 + 3 * n * n || formula["flat_offs"].size < nc
  table = i64[n * n]
  inverse = i64[n]
  groups = wassat_unit_table(formula["flat_lits"], formula["flat_offs"], lens, nv, nc, n, table, inverse, deadline)
  return nil if groups == 0
  work[1] = 20000
  work[2] = deadline
  work[3] = groups
  # Pick the first two non-self-inverse generator pairs. Try a quarter
  # turn in (a, a*b^-1) and in (a, b), then translate by a generator
  # or the identity. No particular position is assumed for the inverse.
  generators = i64[5]
  found = 0
  i = 1
  while i < n && found < 4
    if i < inverse[i]
      generators[found] = i
      generators[found + 1] = inverse[i]
      found += 2
    i += 1
  return nil if found < 4
  images = i64[n]
  phi = i64[n]
  twist = i64[n]
  label = i64[n]
  i = 0
  while i < n
    images[i] = -1
    i += 1
  basis = 0
  while basis < 4
    a = generators[basis & 2]
    b = generators[(basis & 2) ^ 2]
    direct = (basis & 1) == 1
    y = direct ? b : table[a * n + inverse[b]]
    basis += 1
    next if y >= n
    z = direct ? inverse[a] : table[a * n + y]
    next if z >= n
    images[a] = y
    images[inverse[a]] = inverse[y]
    images[b] = z
    images[inverse[b]] = inverse[z]
    next unless wassat_unit_extend(table, n, images, 0, phi)
    shift = 0
    while shift < 5
      return nil if clock_ms() >= deadline || work[0] >= work[1]
      offset = generators[shift]
      shift += 1
      next unless wassat_unit_extend(table, n, phi, offset, twist)
      count = wassat_unit_cycles(twist, label, n)
      next if count == 0
      work[4] += 1
      bits = wassat_unit_candidate(table, inverse, twist, label, n, groups, work)
      next if bits == 0
      values = i8[nv + 1]
      i = 1
      while i <= 2 * n
        values[i] = -1
        i += 1
      i = 0
      support = 0
      while i < n
        if label[i] >= 0 && (bits & (1 << label[i])) != 0
          values[i + 1] = 1
          values[n + 1 + inverse[twist[i]]] = 1
          support += 1
        i += 1
      model = wassat_proposal_complete(formula, values, deadline)
      if model != nil
        work[5] = count
        work[6] = support
        return model
  nil

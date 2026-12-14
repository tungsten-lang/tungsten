# SAT proposals for 3-by-3 matrix multiplication tensors over F2.
# Decode signed, shuffled ANDs and XORs, then generate decompositions
# by flips from schoolbook multiplication. Look for a change of basis
# and permutation of terms satisfying the forced coefficients. No
# decomposition or change of basis is supplied by the caller.
#
# The orbit and matching strategy follows Palladinos, section 5,
# https://arxiv.org/abs/2607.29291. Only a complete, replayed model
# of the input can succeed. None of these heuristics proves UNSAT.
use model_proposal
use xorshift

# A term has nine variables on each of three axes and 9^3 products.
# In the two-layer AND circuit a pair feeds nine triples, so its binary
# degree is 11. The output of a triple has degree two. Distinguish the
# two kinds of input by their fan-out (nine pairs or 81 triples).
-> wassat_brent_gates(formula, degree, phase, parent, triple, parity, units)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  return 0 if lens.size < nc || offs.size < nc
  ci = 0
  while ci < nc
    n = lens[ci]
    p = offs[ci]
    return 0 if n < 1 || n > 4 || p < 0 || p > lits.size - n
    j = p
    while j < p + n
      x = lits[j]
      v = x.abs
      return 0 if v < 1 || v > nv
      units[v] = x if n == 1
      degree[v] += 1 if n == 2
      j += 1
    ci += 1
  count = 0
  v = 1
  while v <= nv
    parent[v] = v
    d = degree[v]
    return 0 unless d == 0 || d == 2 || d == 9 || d == 11 || d == 81
    count += 1 if d == 2
    v += 1
  rank = count / 729
  return 0 if rank < 23 || rank > 27 || count != rank * 729
  left = i64[nv + 1]
  right = i64[nv + 1]
  ci = 0
  while ci < nc
    n = lens[ci]
    p = offs[ci]
    ci += 1
    if n == 2
      x = lits[p]
      y = lits[p + 1]
      if degree[y.abs] == 2 || degree[x.abs] == 9
        tmp = x
        x = y
        y = tmp
      a = x.abs
      b = y.abs
      if degree[a] == 2
        return 0 unless degree[b] == 11 || degree[b] == 81
      else
        return 0 unless degree[a] == 11 && degree[b] == 9
      return 0 if phase[a] != 0 && phase[a] != -x || phase[b] != 0 && phase[b] != y
      phase[a] = -x
      phase[b] = y
      if left[a] == 0
        left[a] = b
      elsif right[a] == 0
        right[a] = b
      else
        return 0
    elsif n >= 3
      # XOR clauses have a helper with no binary occurrences. Each
      # odd XOR has exactly one all-positive clause. XORing these
      # parities cancels all internal wires of a tree.
      helper = false
      positive = true
      j = p
      while j < p + n
        helper = true if degree[lits[j].abs] == 0
        positive = false if lits[j] < 0
        j += 1
      next unless helper
      root = wassat_proposal_root(parent, lits[p].abs)
      parity[lits[p].abs] ^= 1 if positive
      j = p + 1
      while j < p + n
        v = lits[j].abs
        return 0 unless degree[v] == 0 || degree[v] == 2
        parent[wassat_proposal_root(parent, v)] = root
        j += 1
  v = 1
  while v <= nv
    if degree[v] == 2
      pair = degree[left[v]] == 11 ? left[v] : right[v]
      c = left[v] + right[v] - pair
      return 0 unless degree[pair] == 11 && degree[c] == 81 && left[pair] != 0 && right[pair] != 0
      triple[3 * v] = left[pair]
      triple[3 * v + 1] = right[pair]
      triple[3 * v + 2] = c
      parity[v] ^= 1 if phase[v] < 0
      root = wassat_proposal_root(parent, c)
      parent[wassat_proposal_root(parent, left[pair])] = root
      parent[wassat_proposal_root(parent, right[pair])] = root
    v += 1
  rank

# For tr(ABC), each A_ij occurs with all B_jk and all C_ki. Thus
# non-neighbors in the full tensor identify an axis, and equal sets
# of predecessors in the target tensor identify a matrix row. The
# column is the row of any successor.
-> wassat_brent_coordinates(full, target, coord) (i64[] i64[] i64[]) bool
  axes = i64[3]
  unseen = (1 << 27) - 1 ## i64
  a = 0 ## i64
  while a < 3
    return false if unseen == 0
    i = ctz(unseen) ## i64
    axes[a] = ((1 << 27) - 1) ^ (full[i] ^ (1 << i))
    return false unless popcount(axes[a]) == 9 && (axes[a] & unseen) == axes[a]
    unseen ^= axes[a]
    a += 1
  row = i64[27]
  a = 0
  while a < 3
    classes = i64[3]
    bits = axes[a] ## i64
    while bits != 0
      i = ctz(bits)
      bits &= bits - 1
      prev = target[i] & axes[(a + 2) % 3] ## i64
      return false if popcount(prev) != 3
      j = 0 ## i64
      while j < 3 && classes[j] != 0 && classes[j] != prev
        j += 1
      return false if j == 3
      classes[j] = prev
      row[i] = j
    a += 1
  a = 0
  while a < 3
    bits = axes[a]
    while bits != 0
      i = ctz(bits)
      bits &= bits - 1
      succ = target[i] & axes[(a + 1) % 3] ## i64
      return false if popcount(succ) != 3
      coord[i] = 9 * a + 3 * row[i] + row[ctz(succ)]
    a += 1
  true

# A product component identifies a term. A parity component identifies
# a tensor entry across terms. Align each input with the unique bit of
# term zero present in every one of its 81 entries.
-> wassat_brent_decode(formula, slots, forced)
  nv = formula["nvars"]
  size = nv + 1
  degree = i64[size]
  phase = i64[size]
  parent = i64[size]
  triple = i64[3 * size]
  parity = i64[size]
  units = i64[size]
  rank = wassat_brent_gates(formula, degree, phase, parent, triple, parity, units)
  return 0 if rank == 0
  term = i64[size]
  reference = i64[size]
  rhs = i64[size]
  label = i64[size]
  count = 0
  first = 0
  v = 1
  while v <= nv
    root = wassat_proposal_root(parent, v)
    rhs[root] ^= parity[v]
    if degree[v] == 9 || degree[v] == 81
      if term[root] == 0
        count += 1
        term[root] = count
      term[v] = term[root]
      if term[v] == 1
        return 0 if first == 27
        label[v] = 1 << first
        first += 1
      else
        label[v] = (1 << 27) - 1
    v += 1
  return 0 if first != 27 || count != rank
  v = 1
  while v <= nv
    if degree[v] == 2 && term[triple[3 * v]] == 1
      root = wassat_proposal_root(parent, v)
      return 0 if reference[root] != 0
      reference[root] = label[triple[3 * v]] | label[triple[3 * v + 1]] | label[triple[3 * v + 2]]
    v += 1
  full = i64[27]
  target = i64[27]
  coord = i64[27]
  ones = 0
  v = 1
  while v <= nv
    if degree[v] == 2
      mask = reference[wassat_proposal_root(parent, v)]
      j = 3 * v
      while j < 3 * v + 3
        label[triple[j]] &= mask
        j += 1
    if reference[v] != 0
      bits = reference[v]
      ones += rhs[v]
      while bits != 0
        i = ctz(bits)
        bits &= bits - 1
        full[i] |= reference[v]
        target[i] |= reference[v] if rhs[v] != 0
    v += 1
  return 0 unless ones == 27 && wassat_brent_coordinates(full, target, coord)
  placed = 0
  v = 1
  while v <= nv
    if term[v] != 0
      return 0 if popcount(label[v]) != 1 || phase[v] == 0
      pos = 27 * (term[v] - 1) + coord[ctz(label[v])]
      return 0 if slots[pos] != 0
      slots[pos] = phase[v]
      placed += 1
      if units[v] != 0
        return 0 if units[v] != phase[v]
        forced[pos / 9] |= 1 << (pos % 9)
    v += 1
  placed == 27 * rank ? rank : 0

# The current terms are numbered densely from 0. In each axis index
# equal factors by a bit set of terms. Repeated factors permit flips.
-> wassat_brent_set(terms, members, repeats, t, a, value) (i64[] i64[] i64[] i64 i64 i64)
  at = 3 * t + a ## i64
  bit = 1 << t ## i64
  old = 512 * a + terms[at] ## i64
  if terms[at] != 0
    members[old] ^= bit
    rest = members[old] ## i64
    repeats[a] &= bit ^ -1
    repeats[a] &= rest ^ -1 if (rest & (rest - 1)) == 0
  terms[at] = value
  if value != 0
    key = 512 * a + value ## i64
    mask = members[key] ## i64
    repeats[a] |= mask | bit if mask != 0
    members[key] = mask | bit
  0

-> wassat_brent_delete(terms, members, repeats, n, t) (i64[] i64[] i64[] i64 i64)
  a = 0 ## i64
  while a < 3
    wassat_brent_set(terms, members, repeats, t, a, terms[3 * (n - 1) + a]) if t < n - 1
    wassat_brent_set(terms, members, repeats, n - 1, a, 0)
    a += 1
  n - 1

# Two equal factors allow the third factors to be added directly.
-> wassat_brent_reduce(terms, members, repeats, n, i) (i64[] i64[] i64[] i64 i64) i64
  a = 0 ## i64
  while a < 3
    b = (a + 1) % 3 ## i64
    c = (a + 2) % 3 ## i64
    matches = members[512 * a + terms[3 * i + a]] & members[512 * b + terms[3 * i + b]] ## i64
    matches ^= 1 << i
    if matches != 0
      j = ctz(matches) ## i64
      x = i > j ? i : j ## i64
      y = i > j ? j : i ## i64
      z = terms[3 * i + c] ^ terms[3 * j + c] ## i64
      n = wassat_brent_delete(terms, members, repeats, n, x)
      return wassat_brent_delete(terms, members, repeats, n, y) if z == 0
      wassat_brent_set(terms, members, repeats, y, c, z)
      return n
    a += 1
  n

-> wassat_brent_pick(mask, rng) (i64 i64[]) i64
  count = popcount(mask) ## i64
  if count > 1
    skip = (count * wassat_xorshift32(rng)) >> 32 ## i64
    while skip > 0
      mask &= mask - 1
      skip -= 1
  ctz(mask)

# Begin with the 27 terms A_ij B_jk C_ki. With one factor in common,
# replace axu + ayv by a(x+y)u + ay(v+u), preserving the sum over F2.
-> wassat_brent_walk(terms, rank, rng, deadline) (i64[] i64 i64[] i64) bool
  members = i64[1536]
  repeats = i64[3]
  t = 0 ## i64
  while t < 27
    i = t / 9 ## i64
    j = (t / 3) % 3 ## i64
    k = t % 3 ## i64
    wassat_brent_set(terms, members, repeats, t, 0, 1 << (3 * i + j))
    wassat_brent_set(terms, members, repeats, t, 1, 1 << (3 * j + k))
    wassat_brent_set(terms, members, repeats, t, 2, 1 << (3 * k + i))
    t += 1
  n = 27 ## i64
  steps = 0 ## i64
  while n > rank && steps < 100000
    return false if (steps & 4095) == 0 && clock_ms() >= deadline
    return false if (repeats[0] | repeats[1] | repeats[2]) == 0
    a = wassat_xorshift32(rng) % 3 ## i64
    while repeats[a] == 0
      a = (a + 1) % 3
    i = wassat_brent_pick(repeats[a], rng)
    j = wassat_brent_pick(members[512 * a + terms[3 * i + a]] ^ (1 << i), rng)
    b = (a + 1) % 3 ## i64
    c = (a + 2) % 3 ## i64
    x = terms[3 * i + b] ^ terms[3 * j + b] ## i64
    y = terms[3 * j + c] ^ terms[3 * i + c] ## i64
    if x == 0 || y == 0
      n = wassat_brent_reduce(terms, members, repeats, n, i)
      steps = 0
      next
    wassat_brent_set(terms, members, repeats, i, b, x)
    wassat_brent_set(terms, members, repeats, j, c, y)
    before = n ## i64
    n = wassat_brent_reduce(terms, members, repeats, n, i)
    n = wassat_brent_reduce(terms, members, repeats, n, j) if n == before
    if n != before
      steps = 0
      t = 0
      while t < n
        before = n
        n = wassat_brent_reduce(terms, members, repeats, n, t)
        t = n < before ? 0 : t + 1
    steps += 1
  n == rank

# Nine bits, row-major. GL(3,2) has (8-1)(8-2)(8-4) elements.
WASSAT_BRENT_GL = 168

-> wassat_brent_mul(x, y) (i64 i64) i64
  z = 0 ## i64
  shift = 0 ## i64
  while shift < 9
    row = x >> shift ## i64
    bits = (row & 1) != 0 ? y : 0 ## i64
    bits ^= y >> 3 if (row & 2) != 0
    bits ^= y >> 6 if (row & 4) != 0
    z |= (bits & 7) << shift
    shift += 3
  z

-> wassat_brent_transpose(x) (i64) i64
  y = 0 ## i64
  while x != 0
    i = ctz(x) ## i64
    y |= 1 << (3 * (i % 3) + i / 3)
    x &= x - 1
  y

-> wassat_brent_bases(group, inverse) (i64[] i64[]) i64
  count = 0 ## i64
  x = 1 ## i64
  while x < 512
    y = 1 ## i64
    while y < 512
      if wassat_brent_mul(x, y) == 273
        group[count] = x
        inverse[count] = y
        count += 1
        break
      y += 1
    x += 1
  count

# tr(ABC) = tr((P A Q^-1)(Q B R^-1)(R C P^-1)). For each axis and
# pair of bases, record which terms contain each coefficient. Reuse
# these bit sets for all three rotations and both orientations.
-> wassat_brent_cover(terms, rank, group, inverse, cover) (i64[] i64 i64[] i64[] i64[])
  side = group.size ## i64
  buf = i64[27]
  at = 0 ## i64
  a = 0 ## i64
  while a < 3
    i = 0 ## i64
    while i < side
      t = 0 ## i64
      while t < rank
        buf[t] = wassat_brent_mul(group[i], terms[3 * t + a])
        t += 1
      j = 0 ## i64
      while j < side
        t = 0
        while t < 9
          cover[at + t] = 0
          t += 1
        t = 0
        while t < rank
          bits = wassat_brent_mul(buf[t], inverse[j]) ## i64
          while bits != 0
            cover[at + ctz(bits)] |= 1 << t
            bits &= bits - 1
          t += 1
        at += 9
        j += 1
      i += 1
    a += 1
  0

-> wassat_brent_allowed(cover, at, required, mask) (i64[] i64 i64 i64) i64
  while required != 0 && mask != 0
    mask &= cover[9 * at + ctz(required)]
    required &= required - 1
  mask

-> wassat_brent_augment(edges, owner, seen, slot) (i64[] i64[] i64[] i64) bool
  while true
    options = edges[slot] & (seen[0] ^ -1) ## i64
    return false if options == 0
    t = ctz(options) ## i64
    seen[0] |= 1 << t
    if owner[t] < 0 || wassat_brent_augment(edges, owner, seen, owner[t])
      owner[t] = slot
      return true
  false

# Start with the most constrained slot. Most basis triples fail here
# without building a matching graph. A matching assigns distinct terms
# to all slots, including any slots that have no forced coefficients.
-> wassat_brent_match(cover, first, req, rank, owner, chosen, deadline) (i64[] i64[] i64[] i64 i64[] i64[] i64) bool
  side = WASSAT_BRENT_GL ## i64
  plane = side * side ## i64
  all = (1 << rank) - 1 ## i64
  edges = i64[rank]
  seen = i64[1]
  p = 0 ## i64
  while p < 3 * plane
    first[p] = wassat_brent_allowed(cover, p, req[p / plane], all)
    p += 1
  p = 0
  while p < plane
    x = first[p] ## i64
    i = p / side ## i64
    j = p % side ## i64
    p += 1
    return false if j == 0 && clock_ms() >= deadline
    next if x == 0
    k = 0 ## i64
    while k < side
      q = plane + j * side + k ## i64
      r = 2 * plane + k * side + i ## i64
      k += 1
      edges[0] = x & first[q] & first[r]
      next if edges[0] == 0
      s = 1 ## i64
      while s < rank
        mask = wassat_brent_allowed(cover, p - 1, req[3 * s], all) ## i64
        mask = wassat_brent_allowed(cover, q, req[3 * s + 1], mask)
        mask = wassat_brent_allowed(cover, r, req[3 * s + 2], mask)
        break if mask == 0
        edges[s] = mask
        s += 1
      next if s < rank
      s = 0
      while s < rank
        owner[s] = -1
        s += 1
      s = 0
      while s < rank
        seen[0] = 0
        break unless wassat_brent_augment(edges, owner, seen, s)
        s += 1
      if s == rank
        chosen[0] = i
        chosen[1] = j
        chosen[2] = k - 1
        return true
  false

# Reversing the cycle transposes all three matrices. Transform the
# requirements into the source frame and the result back to the CNF.
-> wassat_brent_fit(terms, rank, group, inverse, cover, first, forced, order, result, deadline)
  req = i64[3 * rank]
  owner = i64[rank]
  chosen = i64[3]
  variant = 0
  while variant < 6
    return false if clock_ms() >= deadline
    reverse = variant >= 3
    s = 0
    while s < rank
      a = 0
      while a < 3
        b = (variant + (reverse ? -a : a)) % 3
        mask = forced[3 * order[s] + b]
        req[3 * s + a] = reverse ? wassat_brent_transpose(mask) : mask
        a += 1
      s += 1
    if wassat_brent_match(cover, first, req, rank, owner, chosen, deadline)
      t = 0
      while t < rank
        a = 0
        while a < 3
          b = (variant + (reverse ? -a : a)) % 3
          left = group[chosen[a]]
          right = inverse[chosen[(a + 1) % 3]]
          mask = wassat_brent_mul(wassat_brent_mul(left, terms[3 * t + a]), right)
          result[3 * order[owner[t]] + b] = reverse ? wassat_brent_transpose(mask) : mask
          a += 1
        t += 1
      return true
    variant += 1
  false

-> wassat_brent_model(formula, deadline, work)
  return nil if formula["flat_lits_bits"] == 32 || work.size < 3 || clock_ms() >= deadline
  nv = formula["nvars"]
  return nil if nv < 23 * (729 + 81 + 27) || nv > 50000 || formula["flat_ncl"] > 200000
  slots = i64[729]
  forced = i64[81]
  rank = wassat_brent_decode(formula, slots, forced)
  return nil if rank == 0 || clock_ms() >= deadline
  work[0] = rank
  group = i64[WASSAT_BRENT_GL]
  inverse = i64[WASSAT_BRENT_GL]
  return nil if wassat_brent_bases(group, inverse) != group.size
  order = i64[rank]
  weight = i64[rank]
  i = 0
  while i < rank
    weight[i] = popcount(forced[3 * i]) + popcount(forced[3 * i + 1]) + popcount(forced[3 * i + 2])
    j = i
    while j > 0 && weight[order[j - 1]] < weight[i]
      order[j] = order[j - 1]
      j -= 1
    order[j] = i
    i += 1
  rng = i64[1]
  rng[0] = 1
  cover = i64[27 * group.size * group.size]
  first = i64[3 * group.size * group.size]
  result = i64[3 * rank]
  while work[1] < 64 && clock_ms() < deadline
    work[1] += 1
    terms = i64[81]
    next unless wassat_brent_walk(terms, rank, rng, deadline)
    work[2] += 1
    wassat_brent_cover(terms, rank, group, inverse, cover)
    if wassat_brent_fit(terms, rank, group, inverse, cover, first, forced, order, result, deadline)
      values = i8[nv + 1]
      i = 0
      while i < 27 * rank
        lit = slots[i]
        lit = -lit if (result[i / 9] & (1 << (i % 9))) == 0
        values[lit.abs] = lit > 0 ? 1 : -1
        i += 1
      return wassat_proposal_complete(formula, values, deadline)
    break if rank == 27
  nil

# Seeded threshold diffusion. Validate a layered network of monotone
# gates, its initial upper bound and final lower bound. Use synchronous
# rounds to propose models and the unbounded closure to refute targets.
use residual_model
use xorshift
#
# Cursor: next clause, next fresh wire, first output of last totalizer,
# seed cap, target, rounds, deadline, timeout, search nodes, dominated
# choices, upper-bound prunes, number of sites.
-> wassat_diff_row(lits, offs, lens, cur, a, b, c) (i64[] i64[] i64[] i64[] i64 i64 i64) bool
  i = cur[0] ## i64
  return false if i >= lens.size
  p = offs[i] ## i64
  if c != 0
    return false if lens[i] != 3 || lits[p + 2] != c
  elsif lens[i] != 2
    return false
  return false if lits[p] != a || lits[p + 1] != b
  cur[0] += 1
  true

# A unary counter of width w has wire j true iff at least j+1 leaves
# are true. For every merge, check all lower and upper implications and
# require disjoint leaf sets. Only the first wire names a counter.
-> wassat_diff_tree(lits, offs, lens, cur, widths, low, high, first, n) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64) bool
  base = cur[1] ## i64
  while cur[0] < lens.size
    ci = cur[0] ## i64
    start = cur[1] ## i64
    off = offs[ci] ## i64
    break if lens[ci] != 2 || lits[off] >= 0 || lits[off + 1] != start
    return false if clock_ms() >= cur[6]
    right = 0 - lits[off] ## i64
    return false unless (right >= first && right < first + n) || (right >= base && right < start)
    b = widths[right] ## i64
    return false if b <= 0 || ci + b >= lens.size
    left = 0 - lits[offs[ci + b]] ## i64
    return false unless (left >= first && left < first + n) || (left >= base && left < start)
    a = widths[left] ## i64
    return false if a <= 0 || start + a + b > widths.size
    return false if (low[left] & low[right]) != 0 || (high[left] & high[right]) != 0
    j = 0 ## i64
    while j < b
      return false unless wassat_diff_row(lits, offs, lens, cur, 0 - right - j, start + j, 0)
      j += 1
    i = 0 ## i64
    while i < a
      return false unless wassat_diff_row(lits, offs, lens, cur, 0 - left - i, start + i, 0)
      i += 1
    i = 0
    while i < a
      j = 0
      while j < b
        return false unless wassat_diff_row(lits, offs, lens, cur, 0 - left - i, 0 - right - j, start + i + j + 1)
        j += 1
      i += 1
    i = 0
    while i <= a
      j = 0
      while j <= b && i + j < a + b
        out = 0 - start - i - j ## i64
        if i == a
          return false unless wassat_diff_row(lits, offs, lens, cur, right + j, out, 0)
        elsif j == b
          return false unless wassat_diff_row(lits, offs, lens, cur, left + i, out, 0)
        else
          return false unless wassat_diff_row(lits, offs, lens, cur, left + i, right + j, out)
        j += 1
      i += 1
    low[start] = low[left] | low[right]
    high[start] = high[left] | high[right]
    widths[start] = a + b
    cur[2] = start
    cur[1] = start + a + b
  cur[1] > base

# Recover the threshold and neighbors for one site. Direct disjunctions
# and conjunctions are the two extreme thresholds.
-> wassat_diff_gate(lits, offs, lens, cur, widths, low, high, first, n, seed, gate) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64[]) bool
  z = first + n + seed - 1 ## i64
  aux = cur[1] ## i64
  i = cur[0] ## i64
  return false if i >= lens.size
  head = lits[offs[i]] ## i64
  if head == z || head == 0 - aux
    direct = head == z
    j = i ## i64
    while j < lens.size && lens[j] == 2 && lits[offs[j]] == head
      j += 1
    return false if j >= lens.size
    count = j - i ## i64
    count -= 1 if direct
    return false if count < 1 || count > n || lens[j] != count + (direct ? 2 : 1)
    gate[0] = 0
    gate[1] = 0
    gate[2] = direct ? 1 : count
    p = offs[j] ## i64
    k = 0 ## i64
    while k < count
      v = lits[p + k] ## i64
      v = 0 - v unless direct
      return false if v < first || v >= first + n
      word = (v - first) / 63 ## i64
      bit = 1 << ((v - first) % 63) ## i64
      return false if (gate[word] & bit) != 0
      gate[word] |= bit
      return false unless wassat_diff_row(lits, offs, lens, cur, head, 0 - lits[p + k], 0)
      k += 1
    cur[0] = j + 1
    if direct
      return lits[offs[j - 1] + 1] == 0 - seed && lits[p + count] == seed && lits[p + count + 1] == 0 - z
    return false if lits[p + count] != aux || aux >= widths.size
    cur[1] += 1
  else
    return false unless wassat_diff_tree(lits, offs, lens, cur, widths, low, high, first, n)
    start = cur[2] ## i64
    return false if cur[0] >= lens.size || lens[cur[0]] != 3
    aux = lits[offs[cur[0]] + 1]
    return false if aux < start || aux >= start + widths[start]
    gate[0] = low[start]
    gate[1] = high[start]
    gate[2] = aux - start + 1
  return false unless wassat_diff_row(lits, offs, lens, cur, 0 - z, aux, seed)
  return false unless wassat_diff_row(lits, offs, lens, cur, z, 0 - aux, 0)
  wassat_diff_row(lits, offs, lens, cur, z, 0 - seed, 0)

-> wassat_diff_decode(lits, offs, lens, nv, nc, nl, cur, adj, threshold) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[]) bool
  return false if nv < 6 || nv > 250000 || nc < 6 || nc > 2000000 || nl < 6
  return false if lits.size < nl || offs.size < nc || lens.size < nc
  return false if lens[0] != 2 || offs[0] != 0 || lits[0] >= -2 || lits[0] < -127
  n = 0 - lits[0] - 1 ## i64
  return false if 2 * n >= nc || lens[2 * n] != 2
  # Trim unused capacity from the parser's tables before any lookahead.
  lengths = i64[nc]
  i = 0 ## i64
  while i < nc
    if (i & 4095) == 0 && clock_ms() >= cur[6]
      return false
    return false if lens[i] < 1 || lens[i] > n + 2 || offs[i] < 0 || offs[i] > nl - lens[i]
    lengths[i] = lens[i]
    i += 1
  i = 1
  while i <= n
    return false unless wassat_diff_row(lits, offs, lengths, cur, 0 - n - i, i, 0)
    return false unless wassat_diff_row(lits, offs, lengths, cur, n + i, 0 - i, 0)
    i += 1
  # Infer the number of replicated layers from the first counter output.
  aux = lits[offs[2 * n] + 1] ## i64
  return false if aux > nv || aux <= 3 * n || (aux - 1) % n != 0
  cur[1] = aux
  cur[5] = (aux - 1) / n - 2
  cur[11] = n
  widths = i64[nv + 1]
  low = i64[nv + 1]
  high = i64[nv + 1]
  i = 1
  while i < aux
    widths[i] = 1
    site = (i - 1) % n ## i64
    if site < 63
      low[i] = 1 << site
    else
      high[i] = 1 << (site - 63)
    i += 1
  gate = i64[3]
  first = n + 1 ## i64
  while first + n < aux
    i = 0
    while i < n
      return false unless wassat_diff_gate(lits, offs, lengths, cur, widths, low, high, first, n, i + 1, gate)
      if first == n + 1
        return false if (gate[i / 63] & (1 << (i % 63))) != 0
        adj[2 * i] = gate[0]
        adj[2 * i + 1] = gate[1]
        threshold[i] = gate[2]
      else
        return false unless adj[2 * i] == gate[0] && adj[2 * i + 1] == gate[1] && threshold[i] == gate[2]
      i += 1
    first += n
  i = 0
  while i < 2
    source = i == 0 ? 1 : first ## i64
    return false unless wassat_diff_tree(lits, offs, lengths, cur, widths, low, high, source, n)
    start = cur[2] ## i64
    return false if widths[start] != n || cur[0] >= nc || lengths[cur[0]] != 1
    unit = lits[offs[cur[0]]] ## i64
    unit = 0 - unit if i == 0
    return false if unit < start || unit >= start + n
    cur[3 + i] = unit - start + i
    cur[0] += 1
    i += 1
  cur[0] == nc && cur[1] == nv + 1 && cur[3] < cur[4]

# Least fixed point of the monotone network. Activating sites as soon
# as possible preserves the closure, which contains every finite round.
-> wassat_diff_close(adj, threshold, cur, a, b) (i64[] i64[] i64[] i64 i64) i64
  while true
    old_a = a ## i64
    old_b = b ## i64
    rest = cur[14] ^ a ## i64
    while rest != 0
      i = ctz(rest) ## i64
      rest &= rest - 1
      if popcount(adj[2 * i] & a) + popcount(adj[2 * i + 1] & b) >= threshold[i]
        a |= 1 << i
    rest = cur[15] ^ b
    while rest != 0
      j = ctz(rest) ## i64
      i = j + 63
      rest &= rest - 1
      if popcount(adj[2 * i] & a) + popcount(adj[2 * i + 1] & b) >= threshold[i]
        b |= 1 << j
    break if a == old_a && b == old_b
  cur[12] = a
  cur[13] = b
  popcount(a) + popcount(b)

# a,b are active sites and x,y the remaining seed candidates. Take the
# closure of the chosen seeds, then overestimate reach by giving every
# candidate a seed for free. A successful relaxation returns UNKNOWN.
-> wassat_diff_search(adj, threshold, cur, a, b, x, y, left) (i64[] i64[] i64[] i64 i64 i64 i64 i64) i64
  if (cur[8] & 1023) == 0 && clock_ms() >= cur[6]
    cur[7] = 1
    return 0
  cur[8] += 1
  return 0 if wassat_diff_close(adj, threshold, cur, a, b) >= cur[4]
  return -1 if left == 0
  a = cur[12]
  b = cur[13]
  x &= a ^ -1
  y &= b ^ -1
  return -1 if (x | y) == 0
  if wassat_diff_close(adj, threshold, cur, a | x, b | y) < cur[4]
    cur[10] += 1
    return -1
  # If one available neighbor would activate this site, any solution
  # seeding the site can instead seed that neighbor. Remove one at a
  # time so a cycle cannot lose all its representatives.
  side = 0 ## i64
  while side < 2
    rest = side == 0 ? x : y ## i64
    while rest != 0
      bit = rest & (0 - rest) ## i64
      rest ^= bit
      i = side * 63 + ctz(bit) ## i64
      lo = adj[2 * i] ## i64
      hi = adj[2 * i + 1] ## i64
      if threshold[i] - popcount(lo & a) - popcount(hi & b) == 1 && ((lo & x) | (hi & y)) != 0
        if side == 0
          x ^= bit
        else
          y ^= bit
        cur[9] += 1
    side += 1
  # Branch first on a site that would still need the most neighbors
  # after all other eligible seeds were selected.
  best = -20000 ## i64
  pick = 0 ## i64
  side = 0
  while side < 2
    rest = side == 0 ? x : y
    while rest != 0
      i = side * 63 + ctz(rest)
      rest &= rest - 1
      lo = adj[2 * i]
      hi = adj[2 * i + 1]
      need = threshold[i] - popcount(lo & a) - popcount(hi & b) ## i64
      score = 128 * (need - popcount(lo & x) - popcount(hi & y)) + need ## i64
      if score > best
        best = score
        pick = i
    side += 1
  return 0 if best == -20000
  u = 0 ## i64
  v = 0 ## i64
  if pick < 63
    u = 1 << pick
  else
    v = 1 << (pick - 63)
  x ^= u
  y ^= v
  return 0 unless wassat_diff_search(adj, threshold, cur, a | u, b | v, x, y, left - 1) == -1
  wassat_diff_search(adj, threshold, cur, a, b, x, y, left)

# In contrast to closure, every activation in one round must read the
# previous round. Counts can only grow because seeds persist and every
# gate is monotone. Stop early at a fixed point or at the target.
-> wassat_diff_reach(adj, threshold, cur, a, b) (i64[] i64[] i64[] i64 i64) i64
  count = popcount(a)+popcount(b) ## i64
  step = 0 ## i64
  while step < cur[5] && count < cur[4]
    lo = a ## i64
    hi = b ## i64
    i = 0 ## i64
    while i < cur[11]
      if popcount(adj[2*i] & a)+popcount(adj[2*i+1] & b) >= threshold[i]
        if i < 63
          lo |= 1 << i
        else
          hi |= 1 << (i-63)
      i += 1
    break if a == lo && b == hi
    a = lo
    b = hi
    count = popcount(a)+popcount(b)
    step += 1
  count

# Swapping a seed and an inactive choice preserves the cardinality
# bound. Temporarily exclude recently removed seeds to escape plateaus.
# The trial count is independent of the subsequent refutation search.
-> wassat_diff_swap(adj, threshold, cur) (i64[] i64[] i64[]) bool
  n = cur[11] ## i64
  k = cur[3] ## i64
  return false if k <= 0 || k >= n
  order = i64[n]
  tabu = i64[n]
  rng = i64[1]
  rng[0] = 1
  i = 0 ## i64
  while i < n
    order[i] = i
    i += 1
  i = 0
  while i < k
    j = i+((wassat_xorshift32(rng)*(n-i))>>32) ## i64
    tmp = order[i] ## i64
    order[i] = order[j]
    order[j] = tmp
    i += 1
  step = 1 ## i64
  while step <= 128
    a = 0 ## i64
    b = 0 ## i64
    i = 0
    while i < k
      v = order[i] ## i64
      if v < 63
        a |= 1 << v
      else
        b |= 1 << (v-63)
      i += 1
    best = -1 ## i64
    drop = 0 ## i64
    add = 0 ## i64
    ties = 0 ## i64
    i = 0
    while i < k
      return false if clock_ms() >= cur[6]
      v = order[i]
      j = k
      while j < n
        w = order[j] ## i64
        lo = a ## i64
        hi = b ## i64
        if v < 63
          lo ^= 1 << v
        else
          hi ^= 1 << (v-63)
        if w < 63
          lo |= 1 << w
        else
          hi |= 1 << (w-63)
        score = wassat_diff_reach(adj,threshold,cur,lo,hi) ## i64
        if score >= cur[4]
          cur[12] = lo
          cur[13] = hi
          return true
        if tabu[w] < step && tabu[v] <= step+2
          if score > best
            ties = 0
            best = score
          if score == best
            ties += 1
            if ((wassat_xorshift32(rng)*ties)>>32) == 0
              drop = i
              add = j
        j += 1
      i += 1
    return false if best < 0
    tmp = order[drop]
    tabu[tmp] = step+3+(wassat_xorshift32(rng)>>29)
    tabu[order[add]] = step+3
    order[drop] = order[add]
    order[add] = tmp
    step += 1
  false

-> wassat_diff_solve(formula, deadline, cur)
  return nil if cur.size < 16 || formula["flat_lits_bits"] == 32 || deadline <= clock_ms()
  i = 0
  while i < 16
    cur[i] = 0
    i += 1
  cur[6] = deadline
  adj = i64[252]
  threshold = i64[126]
  return nil unless wassat_diff_decode(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
    formula["nvars"], formula["flat_ncl"], formula["flat_nlits"], cur, adj, threshold)
  if wassat_diff_swap(adj,threshold,cur)
    values = i8[formula["nvars"]+1]
    i = 0
    while i < cur[11]
      values[i+1] = (cur[12+i / 63] & (1 << (i%63))) != 0 ? 1 : -1
      i += 1
    model = wassat_residual_model(formula,values,deadline)
    return nil if model == nil
    return {"status": 1, "model": model}
  i = 0
  while i < cur[11]
    cur[14 + i / 63] |= 1 << (i % 63)
    i += 1
  return nil unless wassat_diff_search(adj, threshold, cur, 0, 0, cur[14], cur[15], cur[3]) == -1
  {"status": -1}

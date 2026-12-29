# Exact two-coloring as a constrained hitting set. Red is the color
# forbidden on short (three- or four-element) scopes. Each other scope
# needs a red element. Any elements still unchosen at a leaf can be blue.
#
# m shares the arithmetic search's length, node count, cap, stop reason,
# deadline and poll counter. Slots 4..8 are target count, width, size,
# sparse ordering and component count. Slots 12..17 are frontier index,
# ticket, split depth, completed subtrees, workers and reflection count.
#
# For each group of 63 targets store a live mask and five bit planes.
# An open target with k possible choices stores 32-k (widths are <= 28).
# Each newly excluded vertex increments the counters in its incidence
# mask. Carry out of the last plane means no choice is left. Targets
# hit by the new red vertex leave the live mask BEFORE incrementing.
#
# The first n trail slots contain the selected vertices. The second n
# are scratch for the rows of vertices lost on this move. This includes
# both the earlier siblings and new prohibitions, counting each once.
-> wassat_mcover_removed(trail, length, blocks, first, lost) (i64[] i64 i64 i64 i64) i64
  while lost != 0
    trail[length] = (first + ctz(lost)) * blocks
    length += 1
    lost &= lost - 1
  length

# Return -2 for a contradiction, -1 if all targets have been hit,
# otherwise the offset of a minimum-choice target. Prefer earlier rows
# on a tie. Workers must partition exactly the same search tree.
-> wassat_mcover_pick(hits, live, trail, n, length, blocks, depth) (i64[] i64[] i64[] i64 i64 i64 i64) i64
  stride = blocks * 6 ## i64
  base = depth * stride ## i64
  row = 0 ## i64
  row = trail[depth - 1] * blocks if depth > 0
  best = -1 ## i64
  pick = -1 ## i64
  i = 0 ## i64
  while i < blocks
    dest = base + 6 * i ## i64
    src = depth > 0 ? dest - stride : dest ## i64
    open = live[src] ## i64
    open &= hits[row + i] ^ -1 if depth > 0
    live[dest] = open
    i += 1
    next if open == 0
    a = live[src + 1] ## i64
    b = live[src + 2] ## i64
    c = live[src + 3] ## i64
    d = live[src + 4] ## i64
    e = live[src + 5] ## i64
    j = n ## i64
    while j < length
      mask = hits[trail[j] + i - 1] ## i64
      j += 1
      ab = a & mask ## i64
      a ^= mask
      bc = b & ab ## i64
      b ^= ab
      cd = c & bc ## i64
      c ^= bc
      next if cd == 0
      de = d & cd ## i64
      d ^= cd
      return -2 if (e & de & open) != 0
      e ^= de
    live[dest + 1] = a
    live[dest + 2] = b
    live[dest + 3] = c
    live[dest + 4] = d
    live[dest + 5] = e

    # A singleton cannot be improved, but later blocks may still
    # contradict the move. Two remaining choices are also common.
    next if best == 31
    small = open & e & d & c & b ## i64
    if small != 0
      if (small & a) != 0
        best = 31
        pick = 4 * (63 * (i - 1) + ctz(small & a))
      elsif best < 30
        best = 30
        pick = 4 * (63 * (i - 1) + ctz(small))
      next
    next if best == 30
    # Keep the rows with the greatest digit prefix, high to low.
    count = 0 ## i64
    if (open & e) != 0
      open &= e
      count += 16
    if (open & d) != 0
      open &= d
      count += 8
    if (open & c) != 0
      open &= c
      count += 4
    if (open & b) != 0
      open &= b
      count += 2
    if (open & a) != 0
      open &= a
      count += 1
    if count > best
      best = count
      pick = 4 * (63 * (i - 1) + ctz(open))
  pick

# Children partition solutions by the first red element of the chosen
# target. Each later sibling excludes all earlier choices at this depth.
-> wassat_mcover_dfs(targets, hits, live, bans, starts, trail, m, tickets, trace, depth, blocks, length, a0, a1, a2, a3) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] u8[] i64 i64 i64 i64 i64 i64 i64) i64
  # Each worker enumerates the same shallow prefix in the same order.
  # A skipped subtree is deferred to its owner. Only the final reduction
  # across workers may turn local exhaustion into a refutation.
  if depth == m[14] && depth > 0
    m[12] += 1
    return -1 unless m[12] == m[13]
    m[13] = 1 + ccall("__w_arr_fetch_add", tickets, 0, 1)
    m[15] += 1
  if m[1] >= m[2]
    m[3] = 1
    return 0
  if (m[1] & 1023) == 0
    m[11] += 1
    return 0 if m[14] > 0 && ccall("__w_arr_load_acq", tickets, 1) != 0
    if m[10] > 0 && clock_ms() >= m[10]
      m[3] = 2
      return 0
  m[1] += 1
  pick = wassat_mcover_pick(hits, live, trail, m[6], length, blocks, depth)
  return -1 if pick == -2
  if pick == -1
    m[0] = depth
    return 1
  old0 = a0 ## i64
  old1 = a1 ## i64
  old2 = a2 ## i64
  old3 = a3 ## i64
  v0 = targets[pick] & a0 ## i64
  v1 = targets[pick + 1] & a1 ## i64
  v2 = targets[pick + 2] & a2 ## i64
  v3 = targets[pick + 3] & a3 ## i64
  while (v0 | v1 | v2 | v3) != 0
    x = 0 ## i64
    b0 = 0 ## i64
    b1 = 0 ## i64
    b2 = 0 ## i64
    b3 = 0 ## i64
    if v0 != 0
      b0 = v0 & (0 - v0)
      x = ctz(b0)
      v0 ^= b0
      a0 ^= b0
    elsif v1 != 0
      b1 = v1 & (0 - v1)
      x = 63 + ctz(b1)
      v1 ^= b1
      a1 ^= b1
    elsif v2 != 0
      b2 = v2 & (0 - v2)
      x = 126 + ctz(b2)
      v2 ^= b2
      a2 ^= b2
    else
      b3 = v3 & (0 - v3)
      x = 189 + ctz(b3)
      v3 ^= b3
      a3 ^= b3

    # No red scope can be completed by x itself (the parent invariant).
    # Remove all elements that could now complete one on the next move.
    f0 = 0 ## i64
    f1 = 0 ## i64
    f2 = 0 ## i64
    f3 = 0 ## i64
    j = 0 ## i64
    if m[5] == 3
      row = x * m[6] * 4 ## i64
      while j < depth
        q = row + 4 * trail[j] ## i64
        f0 |= bans[q]
        f1 |= bans[q + 1]
        f2 |= bans[q + 2]
        f3 |= bans[q + 3]
        j += 1
    else
      # Group the forbidden quadruples containing x in batches of
      # 63. A bit in two has two earlier red members. Choosing x
      # therefore rules out the sole remaining member of that row.
      q = starts[x] ## i64
      last = starts[x + 1] ## i64
      while q < last
        one = 0 ## i64
        two = 0 ## i64
        j = 0
        while j < depth
          present = bans[q + trail[j]] ## i64
          two |= one & present
          one |= present
          j += 1
        q += m[6]
        while two != 0
          p = q + 4 * ctz(two) ## i64
          f0 |= bans[p]
          f1 |= bans[p + 1]
          f2 |= bans[p + 2]
          f3 |= bans[p + 3]
          two &= two - 1
        q += 252
    trail[depth] = x
    end_at = m[6] ## i64
    end_at = wassat_mcover_removed(trail, end_at, blocks, 0, ((old0 ^ a0) ^ b0) | (a0 & f0))
    end_at = wassat_mcover_removed(trail, end_at, blocks, 63, ((old1 ^ a1) ^ b1) | (a1 & f1))
    end_at = wassat_mcover_removed(trail, end_at, blocks, 126, ((old2 ^ a2) ^ b2) | (a2 & f2))
    end_at = wassat_mcover_removed(trail, end_at, blocks, 189, ((old3 ^ a3) ^ b3) | (a3 & f3))
    # Record a decision only if another candidate remains. Under the
    # parent decisions the proved siblings exclude earlier candidates,
    # so the target clause itself forces its final candidate.
    decision = trace.size > 0 && (v0 | v1 | v2 | v3) != 0
    trace.push(x + 1) if decision
    result = wassat_mcover_dfs(targets, hits, live, bans, starts, trail, m, tickets, trace, depth + 1, blocks, end_at,
      a0 & (f0 ^ -1), a1 & (f1 ^ -1), a2 & (f2 ^ -1), a3 & (f3 ^ -1))
    return result if result != -1
    trace.push(0) if decision
  -1

# Check reflection closure using both endpoints of each sorted arithmetic
# progression. With fixed width per color those endpoints determine the
# whole progression. Only apply this to a single uncompressed interval.
-> wassat_mcover_reflects(offs, elems, forbid, n, scopes) (i64[] i64[] i8[] i64 i64) bool
  seen = i8[2 * n * n]
  s = 0 ## i64
  while s < scopes
    p = offs[s] ## i64
    a = elems[p] ## i64
    step = elems[p + 1] - a ## i64
    p += 2
    while p < offs[s + 1]
      return false if elems[p] - elems[p - 1] != step
      p += 1
    seen[(forbid[s] * n + a) * n + elems[p - 1]] = 1
    s += 1
  s = 0
  while s < scopes
    a = n - 1 - elems[offs[s + 1] - 1] ## i64
    b = n - 1 - elems[offs[s]] ## i64
    return false if seen[(forbid[s] * n + a) * n + b] == 0
    s += 1
  true

-> wassat_mcover_search(targets, hits, bans, starts, trail, all, m, tickets, trace) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] u8[]) i64
  blocks = (m[4] + 62) / 63 ## i64
  live = i64[(m[6] + 1) * blocks * 6]
  i = 0 ## i64
  while i < m[4]
    idx = (i / 63) * 6 ## i64
    bit = 1 << (i % 63) ## i64
    live[idx] |= bit
    count = 32 - popcount(targets[4 * i]) - popcount(targets[4 * i + 1]) - popcount(targets[4 * i + 2]) - popcount(targets[4 * i + 3]) ## i64
    return 0 if count < 0 || count >= 32
    live[idx + 1] |= bit if (count & 1) != 0
    live[idx + 2] |= bit if (count & 2) != 0
    live[idx + 3] |= bit if (count & 4) != 0
    live[idx + 4] |= bit if (count & 8) != 0
    live[idx + 5] |= bit if (count & 16) != 0
    i += 1
  wassat_mcover_dfs(targets, hits, live, bans, starts, trail, m, tickets, trace, 0, blocks, m[6],
    all[0], all[1], all[2], all[3])

-> wassat_mcover_worker(targets, hits, bans, starts, all, plan, tickets, out, base) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64) i64
  m = i64[18]
  m[2] = plan[2]
  m[4] = plan[4]
  m[5] = plan[5]
  m[6] = plan[6]
  m[10] = plan[10]
  m[13] = 1 + ccall("__w_arr_fetch_add", tickets, 0, 1)
  # Give long searches enough independent subtrees that a worker
  # finishing one of the final tickets does not dominate the run.
  m[14] = m[4] > 256 ? 4 : 3
  trail = i64[2 * m[6]]
  status = wassat_mcover_search(targets, hits, bans, starts, trail, all, m, tickets, u8[0])
  if status == 1
    z = ccall("__w_arr_store_rel", tickets, 1, 1)
    i = 0
    while i < m[0]
      out[base + 7 + i] = trail[i]
      i += 1
  out[base] = status
  out[base + 1] = m[0]
  out[base + 2] = m[1]
  out[base + 3] = m[3]
  out[base + 4] = m[11]
  out[base + 5] = m[12]
  out[base + 6] = m[15]
  status

-> wassat_mcover_split(targets, hits, bans, starts, trail, all, m, workers)
  stride = m[6] + 7
  out = i64[workers * stride]
  tickets = i64[2]
  handles = []
  i = 0
  while i < workers
    base = i * stride
    handles.push(Thread.new -> wassat_mcover_worker(targets, hits, bans, starts, all, m, tickets, out, base))
    i += 1
  handles.each -> (handle)
    z = handle.join
  complete = true
  winner = -1
  total = 0
  i = 0
  while i < workers
    base = i * stride
    winner = base if out[base] == 1
    complete = false if out[base] != -1 || out[base + 5] != out[5]
    m[1] += out[base + 2]
    m[3] = out[base + 3] if out[base + 3] != 0
    m[11] += out[base + 4]
    total += out[base + 6]
    i += 1
  if winner >= 0
    m[0] = out[winner + 1]
    m[3] = 0
    i = 0
    while i < m[0]
      trail[i] = out[winner + 7 + i]
      i += 1
    return 1
  return 0 unless complete && total == out[5]
  m[15] += total
  -1

# Components are numbered by increasing original element. The decoder
# guarantees all elements of each scope are distinct and ordered.
-> wassat_mcover_component(assign, offs, elems, forbid, owner, index, degree, part, n, scopes, color, width, m, trace) (i8[] i64[] i64[] i8[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[] u8[]) i64
  return 0 if n > 252
  return 0 if trace.size > 0 && m[16] > 1
  starts = i64[n + 1]
  nt = 0 ## i64
  s = 0 ## i64
  while s < scopes
    p = offs[s] ## i64
    if owner[s] == part
      if forbid[s] != color
        nt += 1
      elsif width == 4
        while p < offs[s + 1]
          starts[index[elems[p]] + 1] += 1
          p += 1
    s += 1
  return 0 if nt == 0 || nt > 4096
  # A quadruple batch has one incidence word for each vertex, then
  # four vertex words for each of its 63 potential prohibitions.
  cursor = i64[n]
  i = 0 ## i64
  while i < n
    starts[i + 1] = starts[i] + ((starts[i + 1] + 62) / 63) * (n + 252)
    i += 1
  bans = i64[width == 3 ? 4 * n * n : starts[n] + 1]
  targets = i64[4 * (nt + 1)]
  order = i32[nt + 1]
  score = i64[nt]
  k = 0 ## i64
  s = 0
  while s < scopes
    if (s & 255) == 0 && m[10] > 0 && clock_ms() >= m[10]
      m[3] = 2
      return 0
    lo = offs[s] ## i64
    hi = offs[s + 1] ## i64
    hit = forbid[s] != color
    belongs = owner[s] == part
    s += 1
    next unless belongs
    if hit
      # Prefer short spans near the center of an interval. For sparse
      # triple systems prefer targets that meet many other targets.
      left = index[elems[lo]] ## i64
      right = index[elems[hi - 1]] ## i64
      dist = left + right + 1 - n ## i64
      dist = 0 - dist if dist < 0
      key = (right - left) * n + dist ## i64
      key = 0 if m[7] == 1
      p = lo
      while p < hi
        x = index[elems[p]] ## i64
        targets[4 * k + x / 63] |= 1 << (x % 63)
        key -= degree[elems[p]] if m[7] == 1
        p += 1
      score[k] = key
      j = k ## i64
      while j > 0 && score[order[j - 1] / 4] > key
        order[j] = order[j - 1]
        j -= 1
      order[j] = 4 * k
      k += 1
    else
      # Triples map a pair to its set of forbidden completions. For
      # quadruples each other member points to this prohibition and
      # the prohibition in turn names the three other members.
      p = lo
      while p < hi
        x = index[elems[p]] ## i64
        q = lo ## i64
        while q < hi
          if q != p
            y = index[elems[q]] ## i64
            if width == 3
              z = index[elems[lo + 3 - (q - lo) - (p - lo)]] ## i64
              bans[4 * (x * n + y) + z / 63] |= 1 << (z % 63)
            else
              group = starts[x] + (cursor[x] / 63) * (n + 252) ## i64
              slot = cursor[x] % 63 ## i64
              bans[group + y] |= 1 << slot
              bans[group + n + 4 * slot + y / 63] |= 1 << (y % 63)
          q += 1
        cursor[x] += 1 if width == 4
        p += 1
  # A model hits the first target at some x. Either it or its reflected
  # model therefore hits the set of min(x, n-1-x). Keep the original
  # target too, since the smaller set alone does not imply it.
  if trace.size == 0 && degree.size == n && m[7] == 0 && wassat_mcover_reflects(offs, elems, forbid, n, scopes)
    i = 0
    while i < n
      if (targets[order[0] + i / 63] & (1 << (i % 63))) != 0
        x = i
        x = n - 1 - i if n - 1 - i < i
        targets[4 * nt + x / 63] |= 1 << (x % 63)
      i += 1
    order[nt] = 4 * nt
    nt += 1
    m[17] += 1
  m[4] = nt
  m[5] = width
  m[6] = n
  trail = i64[2 * n]
  all = i64[4]
  i = 0
  while i < n
    all[i / 63] |= 1 << (i % 63)
    i += 1
  # Put the targets in branching order before transposing. Include the
  # reflection target, if any, in both views of the incidence relation.
  blocks = (nt + 62) / 63 ## i64
  rows = i64[4 * nt]
  hits = i64[n * blocks]
  i = 0
  while i < nt
    bit = 1 << (i % 63) ## i64
    j = 0
    while j < 4
      mask = targets[order[i] + j] ## i64
      rows[4 * i + j] = mask
      while mask != 0
        v = j * 63 + ctz(mask) ## i64
        hits[v * blocks + i / 63] |= bit
        mask &= mask - 1
      j += 1
    i += 1
  status = 0 ## i64
  if m[16] > 1
    status = wassat_mcover_split(rows, hits, bans, starts, trail, all, m, m[16])
  else
    status = wassat_mcover_search(rows, hits, bans, starts, trail, all, m, i64[2], trace)
  if status == 1
    i = 0
    while i < m[0]
      assign[trail[i]] = color
      i += 1
  status

# A vertex outside all targets may always be blue. Drop every red
# prohibition it satisfies, then split the remaining incidence graph.
# Each component either has a hitting set independent of the others or
# refutes the original formula. Zero is an interrupted search. Return 2
# before searching for shapes better left to the general backends.
-> wassat_mcover_run(assign, offs, elems, forbid, n, scopes, m) (i8[] i64[] i64[] i8[] i64 i64 i64[]) i64
  return 2 if scopes > 32768
  widths = i64[2]
  s = 0 ## i64
  while s < scopes
    w = offs[s + 1] - offs[s] ## i64
    c = forbid[s] ## i64
    return 2 if widths[c] != 0 && widths[c] != w
    widths[c] = w
    s += 1
  return 2 if widths[0] == widths[1]
  color = widths[1] < widths[0] ? 1 : 0 ## i64
  width = widths[color] ## i64
  return 2 if width != 3 && width != 4
  degree = i64[n]
  parent = i64[n]
  owner = i64[scopes]
  s = 0
  while s < scopes
    if forbid[s] != color
      p = offs[s] ## i64
      while p < offs[s + 1]
        degree[elems[p]] += 1
        p += 1
    s += 1
  i = 0 ## i64
  while i < n
    parent[i] = i
    i += 1
  s = 0
  while s < scopes
    if (s & 255) == 0 && m[10] > 0 && clock_ms() >= m[10]
      m[3] = 2
      return 0
    p = offs[s]
    last = offs[s + 1] ## i64
    while p < last && degree[elems[p]] != 0
      p += 1
    owner[s] = -1
    if p == last
      p = offs[s]
      x = elems[p] ## i64
      while parent[x] != x
        x = parent[x]
      owner[s] = x
      p += 1
      while p < last
        y = elems[p] ## i64
        while parent[y] != y
          y = parent[y]
        parent[y] = x
        p += 1
    s += 1
  sizes = i64[n]
  index = i64[n]
  i = 0
  while i < n
    if degree[i] > 0
      x = i
      while parent[x] != x
        x = parent[x]
      parent[i] = x
      index[i] = sizes[x]
      sizes[x] += 1
      return 2 if sizes[x] > 252
    i += 1
  s = 0
  while s < scopes
    owner[s] = parent[owner[s]] if owner[s] >= 0
    s += 1
  local = i8[n]
  part = 0 ## i64
  while part < n
    if sizes[part] > 0
      i = 0
      while i < sizes[part]
        local[i] = 1 - color
        i += 1
      m[8] += 1
      status = wassat_mcover_component(local, offs, elems, forbid, owner, index, degree, part, sizes[part], scopes, color, width, m, u8[0])
      return status if status != 1
      i = 0
      while i < n
        if degree[i] > 0 && parent[i] == part
          assign[i] = local[index[i]]
        i += 1
    part += 1
  i = 0
  while i < n
    assign[i] = 1 - color if degree[i] == 0
    i += 1
  1

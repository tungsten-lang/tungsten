# Infer a small integer length for each interval. Every set of pairwise
# disjoint intervals must have total length at most the axis limit. A
# positive clause listing all pairs of a set forbids that set from being
# disjoint. This implication is the only fact used about the input here.
#
# Compress by incidence counts to propose equal lengths. Before declaring
# a count vector forbidden, require EVERY subset with those counts to be
# forbidden, either directly or by containment. Grouping unrelated items
# can prevent recognition, but cannot strengthen the resulting bound.

-> wassat_scale_choose(n, k) (i64 i64) i64
  v = 1 ## i64
  i = 1 ## i64
  while i <= k
    v = v * (n - i + 1) / i
    i += 1
  v

# Search increasing integer lengths. A maximal allowed vector must fit.
# Requiring minimal forbidden vectors to overflow just guides inference.
# For unassigned lengths, test the lowest and highest possible values.
-> wassat_scale_search(rows, count, size, lengths, depth, least, limit, work) (i64[] i64 i64 i64[] i64 i64 i64 i64[]) bool
  if (work[4] & 255) == 0 && clock_ms() >= work[0]
    work[7] = 1
    return false
  work[4] += 1
  v = least ## i64
  while v <= limit - (size - 1 - depth)
    lengths[depth] = v
    i = 0 ## i64
    while i < count
      p = i * (size + 1) ## i64
      denied = rows[p + size] ## i64
      sum = 0 ## i64
      j = 0 ## i64
      while j < size
        x = lengths[j] ## i64
        if j > depth
          x = denied == 0 ? v + j - depth : limit - (size - 1 - j)
        sum += rows[p + j] * x
        j += 1
      break if (denied == 0 && sum > limit) || (denied != 0 && sum <= limit)
      i += 1
    if i == count
      return true if depth + 1 == size
      return true if wassat_scale_search(rows, count, size, lengths, depth + 1, v + 1, limit, work)
      return false if work[7] != 0
    v += 1
  false

# Masks are sets of distinct vertices, deduplicated before counting.
# Each vector of class counts has a mixed-radix index in [0, total).
-> wassat_pack_scale(masks, start, finish, n, result, work) (i64[] i64 i64 i64 i64[] i64[]) i64
  if n < 2 || n > 24 || finish <= start
    return 0
  seen = i8[1 << n]
  freq = i64[n]
  i = start ## i64
  while i < finish
    bits = masks[i] ## i64
    i += 1
    return 0 if bits < 1 || bits >= seen.size
    next if seen[bits] != 0
    seen[bits] = 1
    while bits > 0
      freq[ctz(bits)] += 1
      bits &= bits - 1
  group = i64[n]
  cap = i64[n]
  size = 0 ## i64
  i = 0
  while i < n
    j = 0 ## i64
    while j < i && freq[j] != freq[i]
      j += 1
    if j == i
      group[i] = size
      size += 1
    else
      group[i] = group[j]
    cap[group[i]] += 1
    i += 1
  return 0 if size > 10
  step = i64[size]
  total = 1 ## i64
  i = 0
  while i < size
    step[i] = total
    total *= cap[i] + 1
    i += 1
  return 0 if total > 65536
  hits = i64[total]
  i = start
  while i < finish
    bits = masks[i]
    i += 1
    next if seen[bits] == 0
    seen[bits] = 0
    key = 0 ## i64
    while bits > 0
      key += step[group[ctz(bits)]]
      bits &= bits - 1
    hits[key] += 1

  # Propagate prohibitions upwards. Score each class by the number
  # of forbidden subsets containing one fixed member, to order lengths.
  denied = i8[total]
  score = i64[size]
  key = 0
  while key < total
    if (key & 1023) == 0 && clock_ms() >= work[0]
      return 0
    copies = 1 ## i64
    i = 0
    while i < size
      k = (key / step[i]) % (cap[i] + 1) ## i64
      copies *= wassat_scale_choose(cap[i], k)
      denied[key] = 1 if k > 0 && denied[key - step[i]] != 0
      i += 1
    denied[key] = 1 if hits[key] == copies
    if denied[key] != 0
      i = 0
      while i < size
        k = (key / step[i]) % (cap[i] + 1)
        score[i] += copies * k / cap[i]
        i += 1
    key += 1
  rank = i64[size]
  i = 0
  while i < size
    j = 0
    while j < size
      rank[i] += 1 if score[j] < score[i] || (score[j] == score[i] && j < i)
      j += 1
    i += 1
  rows = i64[(size + 1) * total]
  count = 0 ## i64
  key = 0
  while key < total
    p = count * (size + 1) ## i64
    i = 0
    while i < size
      k = (key / step[i]) % (cap[i] + 1)
      rows[p + rank[i]] = k
      if denied[key] == 0
        break if k < cap[i] && denied[key + step[i]] == 0
      else
        break if k > 0 && denied[key - step[i]] != 0
      i += 1
    if i == size
      rows[p + size] = denied[key]
      count += 1
    key += 1
  return 0 if count > 1024
  lengths = i64[size]
  limit = size ## i64
  while limit <= 32
    if wassat_scale_search(rows, count, size, lengths, 0, 1, limit, work)
      # Check the inferred scale on every allowed pattern, independently
      # of the search order and the maximal-vector reduction.
      key = 0
      while key < total
        if denied[key] == 0
          sum = 0 ## i64
          i = 0
          while i < size
            sum += lengths[rank[i]] * ((key / step[i]) % (cap[i] + 1))
            i += 1
          return 0 if sum > limit
        key += 1
      i = 0
      while i < n
        result[i] = lengths[rank[group[i]]]
        i += 1
      return limit
    return 0 if work[7] != 0
    limit += 1
  0

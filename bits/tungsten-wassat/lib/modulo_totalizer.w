# Lower bounds carried by a two-level unary counter. For each subtree
# let h and l be the lengths of its true prefixes. Its asserted value
# h * modulus + l must be at least the number of true input wires.
# This is a one-way argument, so additional clauses are harmless.
#
# Use an exact set of sorted clauses (zero pads short clauses). Two
# packed pairs contain all four signed literals. A hash collision never
# substitutes for the required clause. The decoder bounds nv at 32767.
-> wassat_mod_clause(table, a, b, c, d, insert) (i64[] i64 i64 i64 i64 bool) bool
  if a > b
    t = a
    a = b
    b = t
  if c > d
    t = c
    c = d
    d = t
  if a > c
    t = a
    a = c
    c = t
  if b > d
    t = b
    b = d
    d = t
  if b > c
    t = b
    b = c
    c = t
  left = (a + 32768) * 65536 + b + 32768 ## i64
  right = (c + 32768) * 65536 + d + 32768 ## i64
  hash = left * 48271 + right * 69621 ## i64
  mask = table.size - 1 ## i64
  p = 2 * (hash ^ (hash >> 19)) & mask ## i64
  while table[p] != 0
    return true if table[p] == left && table[p + 1] == right
    p = (p + 2) & mask
  return false unless insert
  table[p] = left
  table[p + 1] = right
  true

# m: 0 deadline, 1 next fresh wire, 2 modulus, 3 maximum quotient,
# 4 limit, 5 leaf count, 6 merges checked, 7 labels, 8 demands,
# 9 search nodes, 10 forced exclusions, 11 stop, 12 variables.
-> wassat_mod_high(n, m) (i64 i64[]) i64
  h = n / m[2] ## i64
  h > m[3] ? m[3] : h

-> wassat_mod_low(n, m) (i64 i64[]) i64
  n < m[2] ? n : m[2] - 1

-> wassat_mod_tree(table, m, start, n, out) (i64[] i64[] i64 i64 i64) bool
  return true if n == 1
  return false if clock_ms() >= m[0]
  mod = m[2] ## i64
  a = (n + 1) / 2 ## i64
  b = n - a ## i64
  ah = wassat_mod_high(a, m) ## i64
  bh = wassat_mod_high(b, m) ## i64
  h = wassat_mod_high(n, m) ## i64
  al = wassat_mod_low(a, m) ## i64
  bl = wassat_mod_low(b, m) ## i64
  # Below the modulus the encoding emits an ordinary unary totalizer
  # inline. Larger children reserve their outputs before either subtree.
  left = start ## i64
  if a > 1
    left = m[1]
    m[1] += ah + al
    if n >= mod && a < mod
      return false unless wassat_mod_tree(table, m, start, a, left)
  right = start + a ## i64
  if b > 1
    right = m[1]
    m[1] += bh + bl
    if n >= mod && b < mod
      return false unless wassat_mod_tree(table, m, start + a, b, right)
  carry = 0 ## i64
  if n >= mod
    carry = m[1]
    m[1] += 1
  return false if m[1] > m[12] + 1

  # For low prefix sums below the modulus, either assert the matching
  # digit or carry a whole modulus. Reaching the modulus forces a carry.
  # Larger sums must also assert each remaining digit after the carry.
  i = 0 ## i64
  while i <= al
    x = i == 0 ? 0 : 1 - left - ah - i ## i64
    j = 0 ## i64
    while j <= bl
      y = j == 0 ? 0 : 1 - right - bh - j ## i64
      s = i + j ## i64
      if s > 0
        digit = s == mod ? 0 : out + h + s % mod - 1 ## i64
        return false unless wassat_mod_clause(table, x, y, digit, s > mod ? 0 : carry, false)
      j += 1
    i += 1

  # High prefixes add with and without carry. A sum beyond the available
  # high digits must be explicitly forbidden by the corresponding clause.
  if carry > 0
    i = 0
    while i <= ah
      x = i == 0 ? 0 : 1 - left - i
      j = 0
      while j <= bh
        y = j == 0 ? 0 : 1 - right - j
        s = i + j
        if s > 0
          return false unless wassat_mod_clause(table, x, y, s > h ? 0 : out + s - 1, 0, false)
        return false unless wassat_mod_clause(table, x, y, 0 - carry, s >= h ? 0 : out + s, false)
        j += 1
      i += 1
  m[6] += 1
  if n < mod || b >= mod
    return false unless wassat_mod_tree(table, m, start + a, b, right)
  if n < mod || a >= mod
    return false unless wassat_mod_tree(table, m, start, a, left)
  true

# Infer only candidate dimensions from the first binary exclusion at
# the root. All needed exclusions and every merge are checked below.
-> wassat_mod_counter(lits, offs, lens, nc, base, links, m) (i64[] i64[] i64[] i64 i64 i64[] i64[]) bool
  nv = m[12] ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      p = offs[ci] ## i64
      x = lits[p] ## i64
      y = lits[p + 1] ## i64
      if x > base && y <= base && y >= 0 - base
        links[x] = y
      elsif y > base && x <= base && x >= 0 - base
        links[y] = x
    ci += 1
  root = base + 1 ## i64
  while root <= nv && links[root] != 0
    root += 1
  m[5] = root - base - 1
  return false if m[5] < 2 || m[5] > 8192 || root >= nv
  child = nv + 1 ## i64
  upper = nv + 1 ## i64
  bottom = nv + 1 ## i64
  top = 0 ## i64
  ci = 0
  while ci < nc
    if lens[ci] <= 4
      p = offs[ci]
      if lens[ci] == 2
        if lits[p] == root && lits[p+1] < 0-root && 0-lits[p+1] < child
          child = 0-lits[p+1]
        if lits[p+1] == root && lits[p] < 0-root && 0-lits[p] < child
          child = 0-lits[p]
      if lens[ci] == 2 && lits[p] <= 0 - root && lits[p + 1] <= 0 - root
        a = 0 - lits[p] ## i64
        b = 0 - lits[p + 1] ## i64
        if a > b
          t = a
          a = b
          b = t
        if a < upper
          upper = a
          bottom = b
          top = b
        elsif a == upper
          bottom = b if b < bottom
          top = b if b > top
    ci += 1
  # When all remainders fit, the root has no quotient/remainder
  # exclusions. The first (-child | root) suggests its entire width.
  # Only a full check of all merges can certify such a bound.
  full = child <= upper && child <= nv && child-root <= 191
  unless full
    return false if upper > nv || bottom <= upper
    m[2] = top - upper + 1
    m[3] = upper - root + 1
    return false if m[2] < 2 || m[2] > 64 || m[3] > 128 || m[5] / m[2] < m[3]
    m[4] = m[3] * m[2] + bottom - upper - 1
    return false if m[4] >= m[5]
  # Include every short clause containing a counter variable, whatever
  # the order of its literals. Bound the load factor below one half.
  slots = 8 ## i64
  while slots < 4 * nc
    slots *= 2
  table = i64[slots]
  ci = 0
  while ci < nc
    if (ci & 4095) == 0 && clock_ms() >= m[0]
      return false
    p = offs[ci]
    w = lens[ci] ## i64
    ci += 1
    next if w > 4
    x = lits[p]
    y = w > 1 ? lits[p + 1] : 0
    c = w > 2 ? lits[p + 2] : 0 ## i64
    d = w > 3 ? lits[p + 3] : 0 ## i64
    if x > base || x < 0 - base || y > base || y < 0 - base || c > base || c < 0 - base || d > base || d < 0 - base
      ok = wassat_mod_clause(table, x, y, c, d, true)
  if full
    mod = 2 ## i64
    while mod <= 64 && mod <= child-root
      m[1] = child
      m[2] = mod
      m[3] = child-root-mod+1
      m[4] = (m[3]+1)*mod-1
      m[6] = 0
      if m[3] <= 128 && m[4] < m[5] && wassat_mod_tree(table,m,base+1,m[5],root)
        return true
      mod += 1
    return false
  i = bottom ## i64
  while i <= top
    return false unless wassat_mod_clause(table, 0 - upper, 0 - i, 0, 0, false)
    i += 1
  m[1] = top + 1
  wassat_mod_tree(table, m, base + 1, m[5], root)

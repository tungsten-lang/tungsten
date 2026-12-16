# Refute a bounded plan by counting distinct required actions.
# For an initially false fact f, a clause
#   -f(next) OR action_1 OR ... OR action_k OR f(now)
# forces one of those actions before f can ever hold. A common positive
# precondition of all its actions is required too. Count each fact once
# and insist on disjoint sets of producers. Only a binary implication
# proof that actions exclude one another gives a capacity of one per step.
#
# work: deadline, state width, stride, steps, template size, needed facts,
# selected actions, examined implications, completed closures, expired.
# An optional tail records the selected frame indices in discovery order.

# Blocks need not be contiguous. Match every non-unit clause to its
# translated counterpart in the first step. This lets us prove all the
# action exclusions just once. Units outside the initial and final states
# are unnecessary to the argument.
-> wassat_transition_layers(lits, offs, lens, nc, nl, nv, needed, template, work) (i64[] i64[] i64[] i64 i64 i64 i8[] i64[] i64[]) bool
  n = work[1] ## i64
  stride = work[2] ## i64
  steps = work[3] ## i64
  counts = i64[steps]
  ci = 0 ## i64
  while ci < nc
    if (ci & 4095) == 0 && clock_ms() >= work[0]
      work[9] = 1
      return false
    p = offs[ci] ## i64
    size = lens[ci] ## i64
    return false if p < 0 || size < 1 || size > 512 || p > nl - size
    if size == 1
      v = lits[p] ## i64
      if v > nv - n && v <= nv
        needed[v - (nv - n)] = 1
      ci += 1
      next
    lo = nv ## i64
    hi = 0 ## i64
    j = 0 ## i64
    while j < size
      v = lits[p + j]
      return false if v == 0 || v < 0 - nv || v > nv
      v = 0 - v if v < 0
      lo = v if v < lo
      hi = v if v > hi
      j += 1
    return false if hi <= n
    layer = (hi - n - 1) / stride ## i64
    shift = layer * stride ## i64
    return false if layer >= steps || lo <= shift
    slot = counts[layer] ## i64
    if layer == 0
      return false if slot >= template.size
      template[slot] = ci
    else
      return false if slot >= counts[0]
      ref = template[slot] ## i64
      return false if lens[ref] != size
      q = offs[ref] ## i64
      j = 0
      while j < size
        v = lits[q + j]
        return false if lits[p + j] != (v < 0 ? v - shift : v + shift)
        j += 1
    counts[layer] += 1
    ci += 1
  t = 1 ## i64
  while t < steps
    return false if counts[t] != counts[0]
    t += 1
  work[4] = counts[0]
  work[4] > 0

# The signed implication graph uses a central origin. A binary exclusion
# between two next-state facts holds at every noninitial time. It can be
# used at the start of every step only after checking the initial units.
-> wassat_transition_arc(head, edges, slot, center, x, y) (i64[] i64[] i64 i64 i64 i64) i64
  edges[slot] = center + y
  edges[slot + 1] = head[center - x]
  head[center - x] = slot
  edges[slot + 2] = center + x
  edges[slot + 3] = head[center - y]
  head[center - y] = slot + 2
  slot + 4

-> wassat_transition_exclusive(head, edges, actions, center, work) (i64[] i64[] i64[] i64 i64[]) bool
  seen = i64[head.size]
  queue = i64[head.size]
  i = 0 ## i64
  while i < work[6]
    if clock_ms() >= work[0]
      work[9] = 1
      return false
    queue[0] = center + actions[i]
    seen[queue[0]] = i + 1
    front = 0 ## i64
    back = 1 ## i64
    while front < back
      p = head[queue[front]] ## i64
      front += 1
      while p > 0
        x = edges[p] ## i64
        if seen[x] != i + 1
          seen[x] = i + 1
          queue[back] = x
          back += 1
        p = edges[p + 1]
        work[7] += 1
    j = 0 ## i64
    while j < i
      return false if seen[center - actions[j]] != i + 1
      j += 1
    work[8] += 1
    i += 1
  true

-> wassat_transition_count(lits, offs, lens, initial, needed, template, work) (i64[] i64[] i64[] i8[] i8[] i64[] i64[]) bool
  n = work[1] ## i64
  stride = work[2] ## i64
  center = stride + n ## i64
  head = i64[2 * center + 1]
  edges = i64[8 * work[4] + 1]
  frames = i64[n + 1]
  slot = 1 ## i64
  i = 0 ## i64
  while i < work[4]
    ci = template[i] ## i64
    i += 1
    p = offs[ci] ## i64
    size = lens[ci] ## i64
    a = lits[p] ## i64
    b = lits[p + size - 1] ## i64
    if size == 2
      slot = wassat_transition_arc(head, edges, slot, center, a, b)
      if a < 0 - stride && b < 0 - stride
        if initial[0 - a - stride] < 0 || initial[0 - b - stride] < 0
          slot = wassat_transition_arc(head, edges, slot, center, a + stride, b + stride)
    # Select facts with a choice of producers. Single-producer facts
    # may use a different resource and run concurrently.
    elsif size >= 4 && b > 0 && b <= n && a == 0 - stride - b && initial[b] < 0
      frames[b] = ci + 1

  # Close the required set under shared preconditions. A candidate may
  # be ignored if it has no usable frame. A duplicate action, however,
  # invalidates a distinct-action count.
  used = i8[stride + 1]
  actions = i64[stride]
  hits = i64[n + 1]
  last = i64[n + 1]
  repeat = true
  while repeat
    repeat = false
    v = 1 ## i64
    while v <= n
      fact = v ## i64
      v += 1
      next if needed[fact] != 1 || frames[fact] == 0
      needed[fact] = 2
      work[5] += 1
      ci = frames[fact] - 1
      work[9+work[5]] = ci if work.size >= 10+n
      p = offs[ci]
      size = lens[ci] - 2
      j = 1 ## i64
      while j <= n
        hits[j] = 0
        j += 1
      j = 1
      while j <= size
        a = lits[p + j]
        return false if a <= n || a > stride || used[a] != 0
        used[a] = 1
        actions[work[6]] = a
        work[6] += 1
        q = head[center + a] ## i64
        while q > 0
          x = edges[q] - center ## i64
          if x > 0 && x <= n && last[x] != a
            hits[x] += 1
            last[x] = a
          q = edges[q + 1]
        j += 1
      j = 1
      while j <= n
        if hits[j] == size && frames[j] != 0 && needed[j] == 0
          needed[j] = 1
          repeat = true
        j += 1
  return false if work[5] <= work[3] || work[6] > 8192
  wassat_transition_exclusive(head, edges, actions, center, work)

-> wassat_transition_flat(lits, offs, lens, nv, nc, nl, work) (i64[] i64[] i64[] i64 i64 i64 i64[]) bool
  return false if nv < 8 || nv > 4000000 || nc < 8 || nc > 3000000 || nl < 8
  return false if lits.size < nl || offs.size < nc || lens.size < nc
  n = 0 ## i64
  initial = i8[513]
  while n < nc && lens[n] == 1
    return false if n >= 512 || offs[n] < 0 || offs[n] >= nl
    x = lits[offs[n]] ## i64
    n += 1
    return false if x != n && x != 0 - n
    initial[n] = x > 0 ? 1 : -1
  return false if n < 2 || n >= nv
  ci = n ## i64
  while ci < nc && lens[ci] == 2
    ci += 1
  return false if ci >= nc || lens[ci] < 3 || offs[ci] < 0 || offs[ci] > nl - lens[ci]
  p = offs[ci] ## i64
  stride = 0 - lits[p] - lits[p + lens[ci] - 1] ## i64
  return false if stride <= n || stride > 65536 || (nv - n) % stride != 0
  steps = (nv - n) / stride ## i64
  return false if steps < 1 || steps >= n || nc / steps > 300000
  work[1] = n
  work[2] = stride
  work[3] = steps
  needed = i8[n + 1]
  template = i64[nc / steps]
  return false unless wassat_transition_layers(lits, offs, lens, nc, nl, nv, needed, template, work)
  wassat_transition_count(lits, offs, lens, initial, needed, template, work)

-> wassat_transition_refute(formula, work, deadline)
  return false if work.size < 10 || formula["flat_lits_bits"] == 32 || deadline <= clock_ms()
  i = 0
  while i < 10
    work[i] = 0
    i += 1
  work[0] = deadline
  wassat_transition_flat(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
    formula["nvars"], formula["flat_ncl"], formula["flat_nlits"], work)

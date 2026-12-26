# Exact event search for multi-mode, non-preemptive project scheduling.
# Jobs and prices can be recovered from the CNF or supplied externally.
# The projection must hold for every DIMACS model in either case.
#
# work[0..9] = jobs, horizon, two per-slot capacities, two project
# budgets, first mode literal, two overflow literals, profile count.
# work[10..18] = deadline, nodes, dominance hits, price cuts, phase,
# implication checks, profile stride, patterns, stopped.
# work[19..26] = decision diagram size and operations, prefix number,
# next ticket, completed tickets, event depth, total tickets, price pairs.
# Job i has 24 fields: first/last start bit, time origin, first activity
# bit, activity width, successor/predecessor/ancestor masks, shortest
# duration, then three (duration, slot demands, project demands) tuples.
#
# A price profile contains up to eight pairs of budget multipliers,
# 65 residual slot capacities, then a table per mode with 65 prefix
# charges and 65*65 window minima. All arithmetic is integer. The input
# bounds keep the total charge (including edge penalties) below 2^48.
WASSAT_PROJECT_TABLE = 4290
WASSAT_PROJECT_INF = 1000000000000000

# For a precedence i -> j, at each threshold t the indicator that j
# has started minus the indicator that i has finished is nonpositive.
# Add this difference times a nonnegative price to the total charge.
-> wassat_project_prices(raw, at, jobs, prices, work) (i64[] i64 i64[] i64[] i64[]) bool
  n = work[0] ## i64
  h = work[1] ## i64
  base = 0 ## i64
  while base < prices.size
    return false if at + 3 > raw.size
    pairs = raw[at] ## i64
    rows = raw[at + 1] ## i64
    edges = raw[at + 2] ## i64
    at += 3
    return false if pairs < 1 || pairs > 8 || (rows != 1 && rows != h) || edges > 4096
    return false if at + 2 * pairs + rows * 3 * n + edges * 4 > raw.size
    prices[base] = pairs
    j = 0 ## i64
    while j < 2 * pairs
      prices[base + 1 + j] = raw[at + j]
      j += 1
    at += 2 * pairs
    z = 0 ## i64
    while z < 3 * n
      pos = base + 82 + WASSAT_PROJECT_TABLE * z ## i64
      t = 0 ## i64
      while t < h
        prices[pos + t + 1] = prices[pos + t] + raw[at + (rows == 1 ? 0 : t * 3 * n) + z]
        t += 1
      z += 1
    at += rows * 3 * n
    delta = i64[n * 130]
    j = 0
    while j < edges
      a = raw[at] ## i64
      b = raw[at + 1] ## i64
      t = raw[at + 2] ## i64
      return false if a >= n || b >= n || t >= h || (jobs[24 * a + 5] & (1 << b)) == 0
      delta[130 * a + 65 + t] -= raw[at + 3]
      delta[130 * b + t] += raw[at + 3]
      at += 4
      j += 1
    i = 0 ## i64
    while i < n
      t = h ## i64
      while t > 0
        t -= 1
        delta[130 * i + t] += delta[130 * i + t + 1]
        delta[130 * i + 65 + t] += delta[130 * i + 66 + t]
      k = 0 ## i64
      while k < 3
        dur = jobs[24 * i + 9 + 5 * k] ## i64
        pos = base + 82 + WASSAT_PROJECT_TABLE * (3 * i + k) ## i64
        lo = 0 ## i64
        while lo <= h
          best = WASSAT_PROJECT_INF ## i64
          end_at = 0 ## i64
          while end_at <= h
            start = end_at - dur ## i64
            if start >= lo
              score = prices[pos + end_at] - prices[pos + start] + delta[130 * i + start] + delta[130 * i + 65 + end_at] ## i64
              best = score if score < best
            prices[pos + 65 + lo * 65 + end_at] = best
            end_at += 1
          lo += 1
        k += 1
      i += 1
    base += work[16]
  at == raw.size

-> wassat_project_load(raw, jobs, prices, work, nv) (i64[] i64[] i64[] i64[] i64) bool
  n = work[0] ## i64
  h = work[1] ## i64
  return false if h < 1 || h > 64 || work[6] < 1 || work[6] + 3 * n > nv + 1
  return false if work[7] < 1 || work[7] > nv || work[8] < 1 || work[8] > nv
  return false if work[4] > 1024 || work[5] > 1024 || raw.size < 10 + 21 * n
  at = 10 ## i64
  i = 0 ## i64
  while i < n
    p = 24 * i ## i64
    j = 0 ## i64
    while j < 6
      jobs[p + j] = raw[at + j]
      j += 1
    at += 6
    return false if jobs[p] < 1 || jobs[p + 1] < jobs[p] || jobs[p + 1] > nv
    return false if jobs[p + 1] - jobs[p] >= h || jobs[p + 2] >= h
    return false if jobs[p + 3] < 1 || jobs[p + 4] < 1 || jobs[p + 4] > h || jobs[p + 3] + 3 * jobs[p + 4] > nv + 1
    succ = jobs[p + 5] ## i64
    return false if succ >= (1 << n) || (succ & ((2 << i) - 1)) != 0
    while succ != 0
      q = 24 * ctz(succ) ## i64
      jobs[q + 6] |= 1 << i
      jobs[q + 7] |= jobs[p + 7] | (1 << i)
      succ &= succ - 1
    jobs[p + 8] = h
    j = 0
    while j < 15
      v = raw[at + j] ## i64
      if j % 5 == 0
        return false if v == 0 || v > h
        jobs[p + 8] = v if v < jobs[p + 8]
      elsif v > 1024
        return false
      jobs[p + 9 + j] = v
      j += 1
    at += 15
    i += 1
  wassat_project_prices(raw, at, jobs, prices, work)

# Tabulate the lower bounds once, keeping consecutive prices together.
# A waiting job has a window [earliest start, latest finish]. A fixed
# job pays its edge penalty plus only the part of its execution from
# the current time onward. No previous slot is charged twice.
-> wassat_project_tables(jobs, prices, work, table) (i64[] i64[] i64[] i64[]) bool
  n = work[0] ## i64
  h = work[1] ## i64
  lanes = work[26] ## i64
  profiles = work[9] ## i64
  fixed = 4225 * n * lanes ## i64
  lane = 0 ## i64
  r = 0 ## i64
  while r < profiles
    base = r * work[16] ## i64
    j = 0 ## i64
    while j < prices[base]
      u = prices[base + 1 + 2 * j] ## i64
      v = prices[base + 2 + 2 * j] ## i64
      i = 0 ## i64
      while i < n
        return false if clock_ms() >= work[10]
        pos = base + 82 + 3 * i * WASSAT_PROJECT_TABLE ## i64
        p = 24 * i + 9 ## i64
        lo = 0 ## i64
        while lo <= h
          hi = lo ## i64
          while hi <= h
            index = pos + 65 + lo * 65 + hi ## i64
            best = prices[index] + u * jobs[p + 3] + v * jobs[p + 4] ## i64
            alt = prices[index + WASSAT_PROJECT_TABLE] + u * jobs[p + 8] + v * jobs[p + 9] ## i64
            best = alt if alt < best
            alt = prices[index + 2 * WASSAT_PROJECT_TABLE] + u * jobs[p + 13] + v * jobs[p + 14]
            table[(4225 * i + lo * 65 + hi) * lanes + lane] = alt < best ? alt : best
            hi += 1
          if j == 0
            k = 0 ## i64
            while k < 3
              done = lo + jobs[p + 5 * k] ## i64
              index = pos + WASSAT_PROJECT_TABLE * k ## i64
              t = lo ## i64
              while t <= done && done <= h
                charge = prices[index + 65 + 65 * lo + done] + prices[index + lo] - prices[index + t] ## i64
                table[fixed + ((3 * i + k) * 4225 + 65 * lo + t) * profiles + r] = charge
                t += 1
              k += 1
          lo += 1
        i += 1
      lane += 1
      j += 1
    r += 1
  true

# Four fields per job: finish (zero if waiting), mode, earliest start,
# latest finish. The scratch sums at the end are local to an event.
-> wassat_project_cut(jobs, prices, table, state, work, t, x, y) (i64[] i64[] i64[] i64[] i64[] i64 i64 i64) bool
  n = work[0] ## i64
  lanes = work[26] ## i64
  profiles = work[9] ## i64
  fixed = 4225 * n * lanes ## i64
  start_at = 4 * n ## i64
  j = start_at ## i64
  while j < state.size
    state[j] = 0
    j += 1
  i = 0 ## i64
  while i < n
    done = state[4 * i] ## i64
    if done > 0
      k = state[4 * i + 1] ## i64
      start = done - jobs[24 * i + 9 + 5 * k] ## i64
      paid = done < t ? done : t ## i64
      offset = fixed + ((3 * i + k) * 4225 + start * 65 + paid) * profiles ## i64
      j = 0
      while j < profiles
        state[start_at + lanes + j] += table[offset + j]
        j += 1
    else
      offset = (4225 * i + state[4 * i + 2] * 65 + state[4 * i + 3]) * lanes ## i64
      j = 0
      while j < lanes
        state[start_at + j] += table[offset + j]
        j += 1
    i += 1
  lane = 0 ## i64
  r = 0 ## i64
  while r < profiles
    base = r * work[16] ## i64
    left = prices[base + 17 + t] - state[start_at + lanes + r] ## i64
    j = 0
    while j < prices[base]
      u = prices[base + 1 + 2 * j] ## i64
      v = prices[base + 2 + 2 * j] ## i64
      return true if state[start_at + lane] + u * (x - work[4]) + v * (y - work[5]) > left
      lane += 1
      j += 1
    r += 1
  false

# At a completion event choose any subset of the ready jobs, with any
# modes that fit. An earliest schedule always starts each job at zero
# or a completion: otherwise it could move one slot earlier. Starting
# nothing is allowed only when another completion is pending.
-> wassat_project_pick(jobs, prices, table, state, work, cache, tickets, arcs, previous, ended, t, waiting, ready, next_t, a, b, x, y) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i32[] i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  while ready != 0
    i = ctz(ready) ## i64
    ready &= ready - 1
    k = 0 ## i64
    while k < 3
      p = 24 * i + 9 + 5 * k ## i64
      done = t + jobs[p] ## i64
      child = a + jobs[p+1] ## i64
      fits = child <= work[2] && b + jobs[p+2] <= work[3]
      if arcs.size > 0
        z = 3*i+k ## i64
        child = arcs[3*work[0]*a+z]
        fits = child != 0
        # If this mode could also have started at the previous event,
        # shifting it back adds work only in that constant interval.
        # The earlier start branch precedes the omission in DFS order.
        # As with cache dominance, the first feasible branch in that
        # order therefore cannot be lost, even across split prefixes.
        if fits && previous > 0 && (jobs[24*i+6] & ended) == 0
          fits = arcs[3*work[0]*previous+z] == 0
      if fits && done <= work[1] && x + jobs[p + 3] <= work[4] && y + jobs[p + 4] <= work[5]
        state[4 * i] = done
        state[4 * i + 1] = k
        result = wassat_project_pick(jobs, prices, table, state, work, cache, tickets, arcs, previous, ended, t, waiting ^ (1 << i), ready, done < next_t ? done : next_t,
                                      child, b + jobs[p + 2], x + jobs[p + 3], y + jobs[p + 4])
        return result if result != -1
        state[4 * i] = 0
      k += 1
  return -1 if next_t > work[1]
  wassat_project_event(jobs, prices, table, state, work, cache, tickets, arcs, a, next_t, waiting, x, y)

# A completed failed subtree dominates later states with the same
# waiting jobs, identical running modes and remaining times, and no
# more of either project budget left. Compare the whole key on a hit.
# Eviction or more than four simultaneous jobs merely forfeits reuse.
-> wassat_project_event(jobs, prices, table, state, work, cache, tickets, arcs, previous, t, waiting, x, y) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i32[] i64 i64 i64 i64 i64) i64
  # Uniform prices can leave very uneven subtrees. Split those searches
  # a few events deeper. Every worker must enumerate exactly the same
  # shallow prefixes, so only owners may reuse cached subtrees.
  split = arcs.size > 0 ? 5 : 2 ## i64
  if work[24] == split
    work[21] += 1
    return -1 if work[21] != work[22]
    work[22] = 1 + ccall("__w_arr_fetch_add", tickets, 0, 1)
    work[23] += 1
  work[11] += 1
  # A recording worker owns the entire tree. Its extra cells contain
  # preorder reasons (expand, window, price, previously closed state).
  node = 26 + work[11] ## i64
  # Longer searches can certify the projection alone. The checker
  # then enumerates events itself, without a stored reason stream.
  work[node] = 0 if node < work.size
  if (work[11] & 1023) == 1 && clock_ms() >= work[10]
    work[18] = 1
    return 0
  # 1 retains the complete path, 0 is inconclusive, -1 closes a subtree.
  return 1 if waiting == 0
  n = work[0] ## i64
  running = 0 ## i64
  key = 0 ## i64
  a = 0 ## i64
  b = 0 ## i64
  next_t = work[1] + 1 ## i64
  busy = waiting ## i64
  ended = 0 ## i64
  i = 0 ## i64
  while i < n
    done = state[4 * i] ## i64
    if done > t
      busy |= 1 << i
      k = state[4 * i + 1] ## i64
      p = 24 * i + 9 + 5 * k ## i64
      if arcs.size > 0
        a = arcs[3*n*a+3*i+k]
        return 0 if a == 0
      else
        a += jobs[p + 1]
      b += jobs[p + 2]
      next_t = done if done < next_t
      running += 1
      key = (key << 13) | ((3 * i + k) * 64 + done - t) if running <= 4
    elsif done == t
      ended |= 1 << i
    i += 1
  # Each running job needs 13 bits (90 modes times 64 durations).
  # The time and two <=1024 budgets fit in another 29 bits.
  slot = 3 * ((((key ^ (key >> 21) ^ (key >> 42)) & 1048575) * 982451653 + (waiting ^ (waiting >> 17)) * 15485863) & 1048575) ## i64
  if work[24] >= split && running <= 4 && cache[slot] == waiting && cache[slot + 1] == key
    prev = cache[slot + 2] ## i64
    if (prev >> 22) <= t && ((prev >> 11) & 2047) <= x && (prev & 2047) <= y
      work[12] += 1
      work[node] = 3 if node < work.size
      return -1
  ready = 0 ## i64
  todo = waiting ## i64
  while todo != 0
    i = ctz(todo)
    todo &= todo - 1
    pred = jobs[24 * i + 6] & busy ## i64
    ready |= 1 << i if pred == 0
    lo = t ## i64
    while pred != 0
      j = ctz(pred) ## i64
      pred &= pred - 1
      end_at = state[4 * j] ## i64
      end_at = state[4 * j + 2] + jobs[24 * j + 8] if end_at == 0
      lo = end_at if end_at > lo
    if lo + jobs[24 * i + 8] > work[1]
      work[node] = 1 if node < work.size
      return -1
    state[4 * i + 2] = lo
  i = n
  while i > 0
    i -= 1
    next if (waiting & (1 << i)) == 0
    hi = work[1] ## i64
    succ = jobs[24 * i + 5] ## i64
    while succ != 0
      j = ctz(succ) ## i64
      succ &= succ - 1
      start = state[4 * j + 3] - jobs[24 * j + 8] ## i64
      hi = start if start < hi
    if state[4 * i + 2] + jobs[24 * i + 8] > hi
      work[node] = 1 if node < work.size
      return -1
    state[4 * i + 3] = hi
  if wassat_project_cut(jobs, prices, table, state, work, t, x, y)
    work[13] += 1
    work[node] = 2 if node < work.size
    return -1
  work[24] += 1
  result = wassat_project_pick(jobs, prices, table, state, work, cache, tickets, arcs, previous, ended, t, waiting, ready, next_t, a, b, x, y)
  work[24] -= 1
  if work[24] >= split && result == -1 && running <= 4
    cache[slot] = waiting
    cache[slot + 1] = key
    cache[slot + 2] = (t << 22) | (x << 11) | y
  result

-> wassat_project_worker(jobs, prices, table, plan, tickets, out, base, arcs) (i64[] i64[] i64[] i64[] i64[] i64[] i64 i32[]) i64
  work = i64[27]
  i = 0 ## i64
  while i < 27
    work[i] = plan[i]
    i += 1
  work[22] = 1 + ccall("__w_arr_fetch_add", tickets, 0, 1)
  state = i64[4 * work[0] + work[26] + work[9]]
  cache = i64[3 * 1048576]
  result = wassat_project_event(jobs, prices, table, state, work, cache, tickets, arcs, 0, 0, (1 << work[0]) - 1, 0, 0)
  out[base] = result
  out[base + 1] = work[21]
  out[base + 2] = work[23]
  out[base + 3] = work[11]
  out[base + 4] = work[12]
  out[base + 5] = work[13]
  out[base + 6] = work[18]
  if result == 1
    i = 0
    while i < work[0]
      out[base+7+2*i] = state[4*i]
      out[base+8+2*i] = state[4*i+1]
      i += 1
  result

-> wassat_project_search(jobs, prices, work, workers, arcs = nil, record = false, solution = nil)
  arcs = i32[0] if arcs == nil
  i = 0
  while i < prices.size
    work[26] += prices[i]
    i += work[16]
  table = i64[4225 * work[0] * (work[26] + 3 * work[9])]
  return false unless wassat_project_tables(jobs, prices, work, table)
  tickets = i64[1]
  if record
    tickets[0] = 1; work[22] = 1
    state = i64[4*work[0] + work[26] + work[9]]
    cache = i64[3*1048576]
    result = wassat_project_event(jobs, prices, table, state, work, cache, tickets, arcs, 0, 0, (1 << work[0])-1, 0, 0)
    return result == -1 && work[18] == 0 && work[21] == work[23] && clock_ms() < work[10]
  stride = 7 + 2*work[0]
  out = i64[stride * workers]
  if workers == 1
    z = wassat_project_worker(jobs, prices, table, work, tickets, out, 0, arcs)
  else
    handles = []
    i = 0
    while i < workers
      base = stride * i
      handles.push(Thread.new -> wassat_project_worker(jobs, prices, table, work, tickets, out, base, arcs))
      i += 1
    handles.each -> (handle)
      joined = handle.join
  complete = true
  i = 0
  while i < out.size
    complete = false if out[i] != -1 || out[i + 1] != out[1]
    work[23] += out[i + 2]
    work[11] += out[i + 3]
    work[12] += out[i + 4]
    work[13] += out[i + 5]
    work[18] += out[i + 6]
    if out[i] == 1 && solution != nil
      j = 0
      while j < 2*work[0]
        solution[j] = out[i+7+j]
        j += 1
    i += stride
  work[25] = out[1]
  complete && work[23] == work[25] && work[18] == 0 && clock_ms() < work[10]

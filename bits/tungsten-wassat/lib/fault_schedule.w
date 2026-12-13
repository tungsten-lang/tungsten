# SAT-only diagnosis for networks of six-state automata. A fault arms
# its origin and its immediate neighbours. Each armed component emits
# an alarm. After a reset it may originate a new fault. Between alarms
# it may also acknowledge a neighbour without resetting. Infer a trace
# from observation windows, then check it against the whole unrolling.
use model_proposal

# Each slice begins with contiguous positive state rows. Infer the
# stride from the gap to the next such block, independent of row order.
-> wassat_fault_shape(lits, offs, lens, nc, nv, shape) (i64[] i64[] i64[] i64 i64 i64[]) i64
  row = i8[nv+1]
  last = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 6
      start = offs[ci] ## i64
      low = nv ## i64
      j = start
      while j < start+6
        low = lits[j] if lits[j] < low
        j += 1
      if low > 0
        mask = 0 ## i64
        j = start
        while j < start+6
          d = lits[j]-low ## i64
          mask |= 1 << d if d < 6
          j += 1
        if mask == 63
          row[low] = 1
          last = low if low > last
    ci += 1
  states = 0 ## i64
  while states < nv && row[states+1] != 0
    states += 6
  return 0 if states < 12 || states > 360
  step = states
  while step < last && row[step+1] == 0
    step += 1
  return 0 if step >= last || step > 16384 || (last+5-states)%step != 0
  ticks = (last+5-states) / step ## i64
  return 0 if ticks < 3 || ticks > 1025 || ticks%2 != 1
  t = 0 ## i64
  while t <= ticks
    v = 1 ## i64
    while v <= states
      return 0 if row[t*step+v] == 0
      v += 6
    t += 1
  shape[0] = states / 6
  shape[1] = step
  shape[2] = ticks / 2
  1

# The first slice has implications from transitions to their source
# and destination states and to the synchronizing event. Selectors
# following the last slice imply observable events on odd ticks.
-> wassat_fault_decode(lits, offs, lens, nc, step, n, finish, actions, stars, obs, ends) (i64[] i64[] i64[] i64 i64 i64 i64 i64[] i64[] i32[] i8[]) i64
  src = i32[step+1]
  dst = i32[step+1]
  trigger = i32[step+1]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 1
      a = lits[offs[ci]] ## i64
      ends[a] = 1 if a > finish
    elsif lens[ci] == 2
      a = lits[offs[ci]] ## i64
      b = lits[offs[ci]+1] ## i64
      x = a < 0 ? -a : -b ## i64
      y = a < 0 ? b : a ## i64
      if x > 6*n && x <= step && y > 0
        if y <= 6*n
          src[x] = y
        elsif y <= step
          trigger[x] = y
        elsif y <= step+6*n
          dst[x] = y-step
      elsif x > finish && y > step && y <= finish
        obs[x] = y
    ci += 1
  v = 1 ## i64
  while v <= step
    if src[v] > 0 && dst[v] > 0
      u = (src[v]-1) / 6 ## i64
      from_state = src[v]-6*u-1 ## i64
      into = dst[v]-6*u-1 ## i64
      if from_state == 0 && into == 4
        actions[4*u] = v
      elsif from_state == 5 && into == 3
        actions[4*u+1] = v
      elsif from_state == 4 && into == 2
        actions[4*u+2] = trigger[v]
      elsif from_state == 2 && into == 0
        actions[4*u+3] = trigger[v]
    v += 1
  owner = i32[step+1]
  u = 0 ## i64
  while u < n
    k = 0 ## i64
    while k < 4
      a = actions[4*u+k] ## i64
      return 0 if a == 0 || owner[a] != 0
      owner[a] = k == 0 ? u+1 : -1
      k += 1
    stars[u] = 1 << u
    u += 1
  v = 1
  while v <= step
    k = owner[trigger[v]] ## i64
    if k > 0 && src[v] > 0 && (src[v]-1)%6 == 0 && dst[v] == src[v]+1
      stars[k-1] |= 1 << ((src[v]-1) / 6)
    v += 1
  1

# A prefix counter ends with a positive unit. Its interleaved selectors
# imply the same action at consecutive odd ticks. Place each observation
# at its nominal centre, allowing for clipping at both ends of the trace.
# Positive entries are alarms, negative entries are resets.
-> wassat_fault_windows(step, finish, actions, obs, ends, trace, values) (i64 i64 i64[] i32[] i8[] i64[] i8[]) i64
  at = finish+2
  radius = 0 ## i64
  i = 0 ## i64
  while i < trace.size
    start = at
    while at < obs.size && obs[at] > 0
      at += 2
      break if ends[at-3] != 0
    return 0 if at == start || ends[at-3] == 0
    width = (at-start) / 2 ## i64
    radius = width / 2 if width / 2 > radius
    i += 1
  at = finish+2
  i = 0
  while i < trace.size
    start = at
    first = obs[start] ## i64
    return 0 if ((first-1) / step)%2 != 1
    lo = (first-1) / (2*step) ## i64
    event = (first-1)%step+1 ## i64
    j = 2 ## i64
    while j < actions.size && actions[j] != event
      j += j%4 == 2 ? 1 : 3
    return 0 if j >= actions.size
    while true
      return 0 if obs[at] != first+step*(at-start)
      values[at] = -1
      at += 2
      break if ends[at-3] != 0
    width = (at-start) / 2 ## i64
    mid = lo == 0 ? width-1-radius : lo+radius ## i64
    return 0 if mid < lo || mid >= lo+width || mid >= trace.size || trace[mid] != 0
    trace[mid] = j%4 == 2 ? j / 4+1 : -(j / 4+1)
    values[start+2*(mid-lo)] = 1
    i += 1
  1

# Try larger stars first. A row selects one origin, one time slot, and
# the next pending alarm of every listening component. No alarm can be
# armed twice. An alarm of the origin must be isolated between resets.
-> wassat_fault_cover(trace, stars, pending, prev, after, covered, schedule, budget, deadline) (i64[] i64[] i32[] i32[] i32[] i32[] i32[] i64[] i64) i64
  pick = 0 ## i64
  while pick < trace.size && (trace[pick] < 0 || covered[pick] != 0)
    pick += 1
  return 1 if pick == trace.size
  n = stars.size ## i64
  # Prefer a single burst of alarms. Do not explain a later burst
  # with a fault from before the intervening reset.
  limit = pick
  while limit < trace.size && trace[limit] > 0
    limit += 1
  size = budget[1] ## i64
  while size > 0
    i = pick
    while i < limit
      u = trace[i]-1 ## i64
      if u >= 0 && covered[i] == 0 && (stars[u] & (1 << (trace[pick]-1))) != 0 && (prev[i] == 0 || trace[prev[i]-1] < 0) && (after[i] == 0 || trace[after[i]-1] < 0)
        t = prev[i] ## i64
        while t <= pick
          budget[0] -= 1
          return 0 if budget[0] <= 0 || ((budget[0] & 1023) == 0 && clock_ms() >= deadline)
          if schedule[t] == 0 && pending[n*t+trace[pick]-1] == pick+1
            left = stars[u] ## i64
            count = 0 ## i64
            while left != 0
              p = pending[n*t+ctz(left)] ## i64
              break if p > limit || (p != 0 && covered[p-1] != 0)
              count += 1 if p != 0
              left &= left-1
            if left == 0 && count == size
              left = stars[u]
              while left != 0
                p = pending[n*t+ctz(left)]
                covered[p-1] = u+1 if p != 0
                left &= left-1
              schedule[t] = u+1
              if wassat_fault_cover(trace,stars,pending,prev,after,covered,schedule,budget,deadline) == 1
                return 1
              schedule[t] = 0
              left = stars[u]
              while left != 0
                p = pending[n*t+ctz(left)]
                covered[p-1] = 0 if p != 0
                left &= left-1
              return 0 if budget[0] <= 0
          t += 1
      i += 1
    size -= 1
  0

-> wassat_fault_plan(trace, stars, schedule, silent, deadline) (i64[] i64[] i32[] i32[] i64) i64
  n = stars.size ## i64
  slots = trace.size ## i64
  pending = i32[n*(slots+1)]
  prev = i32[slots]
  after = i32[slots]
  covered = i32[slots]
  budget = i64[2]
  budget[0] = 500000
  u = 0 ## i64
  while u < n
    size = popcount(stars[u]) ## i64
    budget[1] = size if size > budget[1]
    seen = 0 ## i64
    t = slots-1
    while t >= 0
      if trace[t] == u+1 || trace[t] == -u-1
        after[t] = seen
        prev[seen-1] = t+1 if seen != 0
        seen = t+1
      pending[t*n+u] = seen if seen != 0 && trace[seen-1] > 0
      t -= 1
    u += 1
  return 0 if clock_ms() >= deadline
  return 0 unless wassat_fault_cover(trace,stars,pending,prev,after,covered,schedule,budget,deadline) == 1
  t = 0
  while t < slots
    if trace[t] > 0 && covered[t] != trace[t] && after[t] != 0 && trace[after[t]-1] < 0
      silent[t+1] = trace[t]
    t += 1
  1

-> wassat_fault_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 2000000 || nc > 8000000 || clock_ms() >= deadline
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  shape = i64[3]
  return nil if wassat_fault_shape(lits,offs,lens,nc,nv,shape) == 0
  n = shape[0]
  step = shape[1]
  slots = shape[2]
  finish = (2*slots+1)*step+6*n
  actions = i64[4*n]
  stars = i64[n]
  obs = i32[nv+1]
  ends = i8[nv+1]
  return nil if wassat_fault_decode(lits,offs,lens,nc,step,n,finish,actions,stars,obs,ends) == 0
  trace = i64[slots]
  values = i8[nv+1]
  return nil if wassat_fault_windows(step,finish,actions,obs,ends,trace,values) == 0
  schedule = i32[slots]
  silent = i32[slots]
  return nil if wassat_fault_plan(trace,stars,schedule,silent,deadline) == 0
  faults = 0
  t = 0
  while t <= 2*slots
    i = 0
    while i < actions.size
      values[t*step+actions[i]] = -1
      i += 1
    j = t / 2
    if t%2 == 0 && j < slots
      if schedule[j] > 0
        values[t*step+actions[4*(schedule[j]-1)]] = 1
        faults += 1
      if silent[j] > 0
        values[t*step+actions[4*(silent[j]-1)+1]] = 1
    elsif t%2 == 1
      event = trace[j]
      k = event > 0 ? 4*(event-1)+2 : 4*(-event-1)+3
      values[t*step+actions[k]] = 1
    t += 1
  # With shuffled clauses a stuttering state can advance just one
  # tick per sweep. Allow time also for the final counting network.
  model = wassat_proposal_complete(formula,values,deadline,2*slots+64)
  return nil if model == nil
  {"lane": "fault_schedule", "model": model, "meta": [n,slots,faults]}

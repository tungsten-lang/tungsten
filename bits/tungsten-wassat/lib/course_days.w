# Timetables without room variables. A short positive clause offers
# teachers for one course. A day flag implies a disjunction of times,
# and each teacher choice and day together imply a teacher-day flag.
# Use the ordering of the day rows to align slots across courses. This
# is a model proposal only. No scheduling failure establishes UNSAT.
-> wassat_teacher_rows(lits, offs, lens, nc, selector, times, days, key, shape) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i32[] i64[]) bool
  # Mark possible day rows and positive teacher choices, including
  # unit choices. Most positive units actually belong to counters.
  rows = i32[2048*12]
  count = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    if n >= 1 && n <= 16
      j = offs[ci] ## i64
      neg = 0 ## i64
      while j < offs[ci]+n
        if lits[j] < 0
          break if neg != 0
          neg = -lits[j]
        j += 1
      if j == offs[ci]+n
        if neg == 0
          j = offs[ci]
          while j < offs[ci]+n
            selector[lits[j]] = -ci-1
            j += 1
        elsif n >= 5
          return false if count >= rows.size || days[neg] != 0
          days[neg] = 1
          rows[count] = ci
          count += 1
        elsif n == 1
          days[neg] = -1
    ci += 1
  return false if count < 6
  # Teacher-day gates distinguish real selectors from counter units.
  # Some encoders pad a short week with days pinned false.
  seen = i8[nc]
  total = 0 ## i64
  active = i32[key.size]
  padded = i32[key.size]
  ci = 0
  while ci < nc
    if lens[ci] == 3
      a = 0 ## i64
      day = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j] ## i64
        if x < 0
          a = -x if selector[-x] < 0
          day = -x if days[-x] != 0
        j += 1
      if a != 0 && day != 0
        if days[day] == 1
          active[a] += 1
          row = -selector[a]-1 ## i64
          if seen[row] == 0
            seen[row] = 1
            total += 1
        else
          padded[a] += 1
          days[day] = -2
    ci += 1
  return false if total < 2 || total > 2048 || count%total != 0
  nd = count / total ## i64
  return false if nd < 3 || nd > 12
  shape[0] = total
  shape[3] = nd
  v = 1 ## i64
  while v < key.size
    days[v] = 0 if days[v] == -1
    if selector[v] != 0
      if seen[-selector[v]-1] == 0
        selector[v] = 0
      else
        return false if active[v] != nd
        shape[6] = nd+padded[v] if shape[6] == 0
        return false if shape[6] > 12 || shape[6] != nd+padded[v]
    v += 1
  slot = 0 ## i64
  i = 0 ## i64
  while i < count
    ci = rows[i]
    c = i / nd + 1 ## i64
    slot = 0 if i%nd == 0
    j = offs[ci]
    while j < offs[ci]+lens[ci]
      x = lits[j]
      if x > 0
        return false if days[x] != 0 || selector[x] != 0 || times[x] != 0
        slot += 1
        return false if slot > 62
        times[x] = c
        key[x] = slot
      else
        days[-x] = c
      j += 1
    i += 1
  true

# Count the interior transitions of the weekly counter attached to
# each teacher's day flags. Its first and last rows have no transitions.
-> wassat_teacher_limits(lits, offs, lens, nc, selector, days, key, limits, nd) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i32[] i64) bool
  owner = i32[key.size]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 3
      a = 0 ## i64
      d = 0 ## i64
      gate = 0 ## i64
      j = offs[ci] ## i64
      while j < offs[ci]+3
        x = lits[j] ## i64
        if x > 0
          gate = x
        elsif days[-x] != 0
          d = -x
        elsif selector[-x] < 0
          a = -x
        j += 1
      if a > 0 && d > 0 && gate > 0
        return false if owner[gate] != 0 && owner[gate] != key[a]
        owner[gate] = key[a]
    ci += 1
  ci = 0
  while ci < nc
    if lens[ci] == 3
      t = 0 ## i64
      pos = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j]
        if x > 0
          pos += 1
        elsif owner[-x] > 0
          t = owner[-x]
        j += 1
      limits[t] += 1 if t != 0 && pos == 1
    ci += 1
  v = 1 ## i64
  count = 0 ## i64
  while v < key.size
    if selector[v] < 0
      t = key[v]
      return false if t == 0
      if limits[t] >= 0
        return false if limits[t]%(nd-2) != 0
        cap = 1 + limits[t] / (nd-2) ## i64
        return false if cap > nd
        limits[t] = cap == 1 ? -nd : -cap
        count += 1
    v += 1
  count > 0

# Pick permitted working days for each teacher. Prefer days with
# more available periods, varying the ties on each restart.
-> wassat_teacher_days(shape, order, bounds, key, selector, limits, away, rng) (i64[] i32[] i32[] i32[] i32[] i32[] i64[] i64[]) i64
  masks = i64[12]
  d = 0 ## i64
  while d < shape[3]
    j = bounds[d] ## i64
    while j < bounds[d+1]
      masks[d] |= 1<<order[j]
      j += 1
    d += 1
  v = 1 ## i64
  while v < key.size
    if selector[v] < 0
      t = key[v] ## i64
      if limits[t] < 0
        limits[t] = -limits[t]
        available = 0 ## i64
        i = 0 ## i64
        while i < limits[t]
          best = -1 ## i64
          pick = 0 ## i64
          d = 0
          while d < shape[3]
            if (available & masks[d]) == 0
              score = 64*popcount(masks[d]) + wassat_xorshift32(rng)%64 ## i64
              if score > best
                best = score
                pick = d
            d += 1
          available |= masks[pick]
          i += 1
        away[t] = ((1<<shape[2])-1) ^ available
    v += 1
  v = 1
  while v < limits.size
    limits[v] = -limits[v] if limits[v] > 0
    v += 1
  0

# Try every one- or two-day decomposition into consecutive blocks.
# Keep a random minimum-conflict move. A small penalty for evicting
# the most recent placement breaks immediate two-way exchanges.
-> wassat_teacher_pick(lits, offs, lens, row, hours, daily, weekly, periods, key, forbidden, away, busy,
                       occupied, spans, day, recent, last, rng, pick) (i64[] i64[] i64[] i64 i64 i64 i64 i64 i32[] i64[] i64[] i64[] i64 i64[] i32[] i64 i64 i64[] i64[]) bool
  best = 1000 ## i64
  ties = 0 ## i64
  j = offs[row] ## i64
  while j < offs[row]+lens[row]
    a = lits[j] ## i64
    t = key[a] ## i64
    banned = forbidden[a] | away[t] ## i64
    block = hours < daily ? hours : daily ## i64
    while block*2 >= hours
      rest = hours-block ## i64
      break if rest != 0 && weekly < 2
      i = 0 ## i64
      while i < periods
        left = spans[block*64+i] ## i64
        if left != 0 && (left & banned) == 0
          k = block == rest ? i+1 : 0 ## i64
          while k < periods
            right = spans[rest*64+k] ## i64
            if rest == 0 || (day[k] != day[i] && right != 0 && (right & banned) == 0)
              mask = left | right ## i64
              cost = 2*(popcount(mask & occupied)+popcount(mask & busy[t])) ## i64
              cost += 1 if (mask & recent) != 0 && (last == t || (mask & occupied & recent) != 0)
              if cost < best
                best = cost
                ties = 0
              if cost == best
                ties += 1
                if wassat_xorshift32(rng)%ties == 0
                  pick[0] = a
                  pick[1] = mask
            break if rest == 0
            k += 1
        i += 1
      block -= 1
    j += 1
  ties > 0

# Keep placed courses pairwise compatible. When a better placement
# displaces one or more courses, put them back in the pending pool.
-> wassat_teacher_place(lits, offs, lens, shape, classes, teachers, key, hours, daily, weekly, order, bounds,
                        forbidden, selector, limits, assigned, chosen, deadline) (i64[] i64[] i64[] i64[] i64[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i32[] i32[] i32[] i64[] i64) bool
  total = shape[0] ## i64
  n = shape[2] ## i64
  spans = i64[64*64]
  day = i32[64]
  d = 0 ## i64
  while d < shape[3]
    i = bounds[d] ## i64
    while i < bounds[d+1]
      day[i] = d
      k = i ## i64
      mask = 0 ## i64
      while k < bounds[d+1]
        mask |= 1<<order[k]
        spans[(k-i+1)*64+i] = mask
        k += 1
      i += 1
    d += 1
  rng = i64[1]
  rng[0] = 1
  pick = i64[2]
  busy = i64[key.size]
  away = i64[key.size]
  pending = i32[total]
  occupied = i64[total+1]
  count = 0 ## i64
  c = 1 ## i64
  while c <= total
    return false if teachers[c] == 0 || hours[c] > 2*daily[c]
    classes[c] = wassat_proposal_root(classes,c)
    occupied[classes[c]] += hours[c]
    return false if occupied[classes[c]] > n
    count += 1 if classes[c] == c
    c += 1
  shape[5] = count
  round = 0 ## i64
  while round < 40 && clock_ms() < deadline
    wassat_teacher_days(shape,order,bounds,key,selector,limits,away,rng)
    c = 1
    while c <= total
      pending[c-1] = c
      busy[key[assigned[c]]] = 0
      chosen[c] = 0
      occupied[classes[c]] = 0
      c += 1
    todo = total ## i64
    step = 0 ## i64
    last = 0 ## i64
    while todo > 0 && step < 12*total
      return false if (step & 63) == 0 && clock_ms() >= deadline
      i = wassat_xorshift32(rng)%todo
      c = pending[i]
      todo -= 1
      pending[i] = pending[todo]
      g = classes[c] ## i64
      ok = wassat_teacher_pick(lits,offs,lens,teachers[c]-1,hours[c],daily[c],weekly[c],n,key,forbidden,away,
          busy,occupied[g],spans,day,chosen[last],key[assigned[last]],rng,pick)
      break unless ok
      t = key[pick[0]] ## i64
      mask = pick[1]
      if (mask & (occupied[g] | busy[t])) != 0
        i = 1
        while i <= total
          if (chosen[i] & mask) != 0 && (classes[i] == g || key[assigned[i]] == t)
            occupied[classes[i]] ^= chosen[i]
            busy[key[assigned[i]]] ^= chosen[i]
            chosen[i] = 0
            pending[todo] = i
            todo += 1
          i += 1
      assigned[c] = pick[0]
      chosen[c] = mask
      occupied[g] |= mask
      busy[t] |= mask
      last = c
      step += 1
    shape[4] += step
    return true if todo == 0 && step > 0 && chosen[c] != 0
    round += 1
  false

# Once the schedule is chosen, close each teacher-day disjunction
# explicitly. Otherwise unused day flags leave ternary counter clauses
# in the residual formula, beyond the binary completion solver.
-> wassat_teacher_values(lits, offs, lens, nc, days, selector, values) (i64[] i64[] i64[] i64 i32[] i32[] i8[]) i64
  # A vacant teacher or time can still appear negatively in resource
  # clauses. Setting pure negative variables false removes those gates.
  positive = i8[values.size]
  ci = 0 ## i64
  while ci < nc
    p = offs[ci] ## i64
    while p < offs[ci]+lens[ci]
      positive[lits[p]] = 1 if lits[p] > 0
      p += 1
    if lens[ci] >= 5 && lens[ci] <= 16
      j = offs[ci] ## i64
      d = 0 ## i64
      used = -1 ## i64
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        if x < 0
          break if d != 0 || days[-x] == 0
          d = -x
        elsif values[x] == 1
          used = 1
        j += 1
      values[d] = used if d != 0 && j == offs[ci]+lens[ci]
    ci += 1
  ci = 0
  while ci < nc
    if lens[ci] == 3
      a = 0 ## i64
      d = 0
      gate = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j]
        if x > 0
          gate = x
        elsif days[-x] != 0
          d = -x
        elsif selector[-x] < 0
          a = -x
        j += 1
      if a > 0 && d > 0 && gate > 0
        if values[a] == 1 && values[d] == 1
          values[gate] = 1
        elsif values[gate] == 0
          values[gate] = -1
    ci += 1
  v = 1 ## i64
  while v < values.size
    values[v] = -1 if positive[v] == 0 && values[v] == 0
    v += 1
  0

-> wassat_course_teacher_model(formula, deadline, allow_bound, emit, proof = nil)
  return nil if clock_ms() >= deadline
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 750000 || nc < 1 || nc > 4000000 || formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  shape = i64[7]
  selector = i32[nv+1]
  times = i32[nv+1]
  days = i32[nv+1]
  key = i32[nv+1]
  return nil unless wassat_teacher_rows(lits,offs,lens,nc,selector,times,days,key,shape)
  size = shape[0]+1
  classes = i64[size]
  parent = i64[nv+1]
  wassat_course_classes(lits,offs,lens,nc,selector,times,days,parent,classes)
  teachers = i32[size]
  hours = i32[size]
  daily = i32[size]
  weekly = i32[size]
  return nil unless wassat_course_flags(lits,offs,lens,nc,selector,times,days,parent,key,teachers,hours,daily,weekly)
  slots = i32[nv+1]
  return nil unless wassat_course_limits(shape,times,key,slots,hours,daily,weekly)
  if allow_bound
    bound = wassat_teacher_bound(formula,shape,key,teachers,hours,times,days,slots,deadline,emit,proof)
    return bound if emit || proof != nil || bound != nil
  order = i32[64]
  bounds = i32[shape[3]+1]
  forbidden = i64[nv+1]
  return nil unless wassat_course_paths(lits,offs,lens,nc,times,days,slots,shape,order,bounds,forbidden,selector)
  limits = i32[nv+1]
  return nil unless wassat_teacher_limits(lits,offs,lens,nc,selector,days,key,limits,shape[6])
  assigned = i32[size]
  chosen = i64[size]
  return nil unless wassat_teacher_place(lits,offs,lens,shape,classes,teachers,key,hours,daily,weekly,
    order,bounds,forbidden,selector,limits,assigned,chosen,deadline)
  values = i8[nv+1]
  v = 1
  while v <= nv
    if times[v] != 0
      values[v] = (chosen[times[v]] & (1<<slots[v])) != 0 ? 1 : -1
    elsif selector[v] != 0
      values[v] = -1
    v += 1
  c = 1
  while c < size
    values[assigned[c]] = 1
    c += 1
  wassat_teacher_values(lits,offs,lens,nc,days,selector,values)
  model = wassat_proposal_complete(formula,values,deadline)
  return nil if model == nil
  {"lane": "course_blocks", "model": model, "meta": shape}

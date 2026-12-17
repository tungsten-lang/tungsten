# SAT-only proposal for timetables with a room and teacher per course
# and consecutive periods within a day. Assign one room to each class.
# Fit the busiest classes first and retry a class if its last courses
# do not fit. Propagation, residual solving and full replay decide if
# the inferred resource and cardinality constraints were sufficient.
use model_proposal
use xorshift

# The frequent long positive rows are room choices. Each has a shorter
# teacher row. A room and a time jointly imply a resource flag, so all
# times of a course can be found without reference to DIMACS numbering.
-> wassat_course_domains(lits, offs, lens, nc, shape, selector, times, days, rooms) (i64[] i64[] i64[] i64 i64[] i32[] i32[] i32[] i32[]) bool
  counts = i64[64]
  positive = i8[nc]
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    if n >= 3 && n < 64
      j = offs[ci] ## i64
      while j < offs[ci]+n && lits[j] > 0
        j += 1
      if j == offs[ci]+n
        counts[n] += 1
        positive[ci] = 1
    ci += 1
  size = 4 ## i64
  i = 5 ## i64
  while i < 64
    size = i if counts[i] > counts[size]
    i += 1
  total = counts[size] ## i64
  return false if total < size || total >= rooms.size
  shape[0] = total
  shape[1] = size
  course = 0 ## i64
  teachers = 0 ## i64
  ci = 0
  while ci < nc
    if positive[ci] == 1 && lens[ci] <= size
      tag = -ci-1 ## i64
      if lens[ci] == size
        course += 1
        rooms[course] = ci
        tag = course
      else
        teachers += 1
      j = offs[ci]
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        return false if selector[x] != 0
        selector[x] = tag
        j += 1
    ci += 1
  return false if teachers != total
  ci = 0
  while ci < nc
    if lens[ci] == 3
      c = 0 ## i64
      t = 0 ## i64
      gate = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j]
        if x > 0
          gate = x
        elsif selector[-x] > 0
          c = selector[-x]
        elsif selector[-x] == 0
          t = -x
        j += 1
      if c > 0 && t > 0 && gate > 0
        return false if times[t] != 0 && times[t] != c
        times[t] = c
    ci += 1

  # Day flags are disjunctions of a single course's time variables.
  ci = 0
  while ci < nc
    if lens[ci] >= 4
      c = 0
      flag = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+lens[ci]
        x = lits[j]
        if x < 0
          break if flag != 0
          flag = -x
        else
          break if times[x] == 0 || (c != 0 && c != times[x])
          c = times[x]
        j += 1
      if j == offs[ci]+lens[ci] && flag > 0
        days[flag] = c
        shape[3] += 1 if c == 1
    ci += 1
  shape[3] >= 3 && shape[3] <= 12

# Binary components of the auxiliary variables identify shared resources.
# Two courses belong to the same class when their times imply flags in
# the same component. Ignore counters private to a single course.
-> wassat_course_classes(lits, offs, lens, nc, selector, times, days, parent, classes) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64[] i64[]) i64
  v = 1 ## i64
  while v < parent.size
    parent[v] = v
    v += 1
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      x = lits[offs[ci]] ## i64
      y = lits[offs[ci]+1] ## i64
      a = x < 0 ? -x : x ## i64
      b = y < 0 ? -y : y ## i64
      if selector[a] == 0 && selector[b] == 0 && times[a] == 0 && times[b] == 0 && days[a] == 0 && days[b] == 0
        parent[wassat_proposal_root(parent,a)] = wassat_proposal_root(parent,b)
    ci += 1
  first = i32[parent.size]
  v = 1
  while v < classes.size
    classes[v] = v
    v += 1
  ci = 0
  while ci < nc
    if lens[ci] == 2
      x = lits[offs[ci]]
      y = lits[offs[ci]+1]
      if x > 0 || (y < 0 && times[-y] != 0)
        tmp = x ## i64
        x = y
        y = tmp
      # A small class can use direct pair conflicts, or a mix of
      # individual times and group flags in one at-most-one constraint.
      v = y < 0 ? -y : y ## i64
      if x < 0 && times[-x] != 0 && days[v] == 0 && selector[v] == 0
        a = wassat_proposal_root(parent,v)
        b = times[-x]
        first[a] = times[v] if times[v] != 0
        if first[a] == 0
          first[a] = b
        else
          parent_a = wassat_proposal_root(classes,first[a]) ## i64
          classes[wassat_proposal_root(classes,b)] = parent_a
    ci += 1
  0

# The set of flags implied by a room (over all times) identifies the
# room. The same holds for a time over all rooms and a teacher over all
# days. Use the least component as a key and check uniqueness per row.
# Also count the transition clauses of the sequential counters.
-> wassat_course_flags(lits, offs, lens, nc, selector, times, days, parent, key, teachers, lower, daily, weekly) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64[] i32[] i32[] i32[] i32[] i32[]) bool
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    if n == 3 || n == 4
      a = 0 ## i64
      t = 0 ## i64
      d = 0 ## i64
      gate = 0 ## i64
      pos = 0 ## i64
      j = offs[ci] ## i64
      while j < offs[ci]+n
        x = lits[j] ## i64
        if x > 0
          pos += 1
          gate = x
        elsif selector[-x] != 0
          a = -x
        elsif times[-x] > 0
          t = -x
        elsif days[-x] > 0
          d = -x
        j += 1
      if n == 3 && pos == 2
        j = offs[ci]
        while j < offs[ci]+3
          x = lits[j]
          lower[times[x]] += 1 if x > 0 && times[x] > 0
          j += 1
      if n == 3 && pos == 1
        if selector[a] > 0 && t > 0
          code = wassat_proposal_root(parent,gate) ## i64
          key[t] = code if key[t] == 0 || code < key[t]
          key[a] = code if key[a] == 0 || code < key[a]
        elsif selector[a] < 0 && d > 0
          c = days[d] ## i64
          return false if teachers[c] != 0 && teachers[c] != -selector[a]
          teachers[c] = -selector[a]
          key[a] = gate if key[a] == 0 || gate < key[a]
        elsif d > 0 && t == 0 && a == 0
          weekly[days[d]] += 1
      elsif n == 4 && pos == 1 && d > 0 && t > 0
        daily[times[t]] += 1
    ci += 1
  true

# Start each day as a clique. Contiguity clauses forbid pairs of
# nonconsecutive endpoints unless an intermediate time is selected.
# Removing those pairs leaves paths, one per day, in either direction.
-> wassat_course_paths(lits, offs, lens, nc, times, days, slots, shape, order, bounds, forbidden, selector) (i64[] i64[] i64[] i64 i32[] i32[] i32[] i64[] i32[] i32[] i64[] i32[]) bool
  adj = i64[64]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] >= 4
      j = offs[ci] ## i64
      mask = 0 ## i64
      day = false
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        if x > 0 && times[x] == 1
          mask |= 1<<slots[x]
        elsif x < 0 && days[-x] == 1
          day = true
        else
          break
        j += 1
      if day && j == offs[ci]+lens[ci]
        rest = mask ## i64
        while rest != 0
          v = cttz(rest) ## i64
          adj[v] = mask ^ (1<<v)
          rest &= rest-1
    ci += 1
  ci = 0
  while ci < nc
    if lens[ci] == 3
      a = -1 ## i64
      b = -1 ## i64
      j = offs[ci]
      while j < offs[ci]+3
        x = lits[j]
        if x < 0 && times[-x] == 1
          b = a
          a = slots[-x]
        j += 1
      if b >= 0
        adj[a] &= (1<<b) ^ -1
        adj[b] &= (1<<a) ^ -1
    elsif lens[ci] == 2
      a = lits[offs[ci]]
      b = lits[offs[ci]+1]
      if a < 0 && b < 0
        forbidden[-a] |= 1<<slots[-b] if selector[-a] < 0 && times[-b] > 0
        forbidden[-b] |= 1<<slots[-a] if selector[-b] < 0 && times[-a] > 0
    ci += 1
  unseen = (1<<shape[2])-1 ## i64
  k = 0 ## i64
  d = 0 ## i64
  while unseen != 0
    v = 0
    while v < shape[2] && ((unseen & (1<<v)) == 0 || popcount(adj[v]) != 1)
      v += 1
    return false if v == shape[2] || d >= shape[3]
    bounds[d] = k
    while true
      order[k] = v
      k += 1
      unseen ^= 1<<v
      more = adj[v] & unseen ## i64
      break if more == 0
      return false if popcount(more) != 1
      v = cttz(more)
    return false if k-bounds[d] < 3
    d += 1
  bounds[d] = k
  d == shape[3]

# Recover the slot matrix and the three limits for each course.
# A lower-bound counter has one transition per hour after the first
# time slot. A sequential upper bound k has k-1 internal transitions
# per interior position. The day counters share the same encoding.
-> wassat_course_limits(shape, times, key, slots, lower, daily, weekly) (i64[] i32[] i32[] i32[] i32[] i32[] i32[]) bool
  ids = i32[key.size]
  n = 0 ## i64
  v = 1 ## i64
  while v < times.size
    if times[v] > 0
      root = key[v] ## i64
      return false if root == 0
      if ids[root] == 0
        n += 1
        ids[root] = n
      slots[v] = ids[root]-1
    v += 1
  days = shape[3] ## i64
  week = shape.size > 6 ? shape[6] : days ## i64
  return false if week < days
  return false if n > 62 || n < 3*days
  shape[2] = n
  masks = i64[shape[0]+1]
  v = 1
  while v < times.size
    if times[v] > 0
      c = times[v] ## i64
      bit = 1<<slots[v] ## i64
      return false if (masks[c] & bit) != 0
      masks[c] |= bit
    v += 1
  c = 1
  while c <= shape[0]
    return false if popcount(masks[c]) != n
    inside = n-2*days ## i64
    return false if lower[c]%(n-1) != 0 || daily[c]%inside != 0
    lower[c] = lower[c] / (n-1)
    lower[c] = 1 if lower[c] == 0
    daily[c] = 1 + daily[c] / inside
    # Subtract the unconditional transitions of the within-day counters.
    count = weekly[c]-daily[c]*inside ## i64
    return false if count < 0 || count%(week-2) != 0
    weekly[c] = 1 + count / (week-2)
    weekly[c] = days if count == 0 && lower[c] > daily[c]
    return false if lower[c] > n || weekly[c] > days || lower[c] > daily[c]*weekly[c]
    c += 1
  true

# For one teacher, split the required hours over as many days as the
# counters permit. Sample a free interval per day without materializing
# all combinations of teacher and times.
-> wassat_course_fit(shape, order, bounds, hours, limit, busy, rng) (i64[] i32[] i32[] i64 i64 i64 i64[]) i64
  block = (hours+limit-1) / limit ## i64
  mask = 0 ## i64
  used = 0 ## i64
  while hours > 0
    length = hours < block ? hours : block ## i64
    opts = 0 ## i64
    chosen = 0 ## i64
    pick = 0 ## i64
    d = 0 ## i64
    while d < shape[3]
      if (used & (1<<d)) == 0
        i = bounds[d] ## i64
        while i+length <= bounds[d+1]
          bits = 0 ## i64
          j = i ## i64
          while j < i+length
            bits |= 1<<order[j]
            j += 1
          if (bits & busy) == 0
            opts += 1
            if wassat_xorshift32(rng)%opts == 0
              chosen = bits
              pick = d
          i += 1
      d += 1
    return 0 if opts == 0
    mask |= chosen
    used |= 1<<pick
    hours -= length
  mask

-> wassat_course_place(lits, offs, lens, shape, classes, teachers, key, hours, daily, weekly,
                       order, bounds, forbidden, room, assigned, chosen, deadline) (i64[] i64[] i64[] i64[] i64[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i32[] i32[] i64[] i64) bool
  total = shape[0] ## i64
  load = i32[total+1]
  busy = i64[key.size]
  rng = i64[1]
  rng[0] = 1
  c = 1 ## i64
  while c <= total
    return false if teachers[c] == 0
    classes[c] = wassat_proposal_root(classes,c)
    load[classes[c]] += hours[c]
    c += 1
  queue = i32[total]
  priority = i32[total]
  label = 0 ## i64
  while true
    g = 0 ## i64
    c = 1
    while c <= total
      g = c if load[c] > load[g]
      c += 1
    break if g == 0
    label += 1
    return false if label > shape[1] || load[g] > shape[2]
    load[g] = 0
    round = 0 ## i64
    while true
      round += 1
      shape[4] += 1
      return false if round > 256 || clock_ms() >= deadline
      # Long blocks and courses with few teachers get first pick.
      n = 0 ## i64
      c = 1
      while c <= total
        if classes[c] == g
          room[c] = label
          span = hours[c] < daily[c] ? hours[c] : daily[c] ## i64
          score = 64*span-lens[teachers[c]-1] ## i64
          if round > 1
            score += wassat_xorshift32(rng)%8
          i = n ## i64
          while i > 0 && priority[i-1] < score
            priority[i] = priority[i-1]
            queue[i] = queue[i-1]
            i -= 1
          priority[i] = score
          queue[i] = c
          n += 1
        c += 1
      occupied = 0 ## i64
      i = 0
      while i < n
        c = queue[i]
        row = teachers[c]-1 ## i64
        options = (1<<lens[row])-1 ## i64
        chosen[c] = 0
        while options != 0
          rest = options ## i64
          best = 1000 ## i64
          pick = 0 ## i64
          while rest != 0
            j = cttz(rest) ## i64
            a = lits[offs[row]+j] ## i64
            return false if key[a] == 0
            cost = popcount(busy[key[a]] | forbidden[a])+wassat_xorshift32(rng)%7 ## i64
            if cost < best
              best = cost
              pick = j
            rest &= rest-1
          options ^= 1<<pick
          a = lits[offs[row]+pick]
          mask = wassat_course_fit(shape,order,bounds,hours[c],weekly[c],occupied | busy[key[a]] | forbidden[a],rng) ## i64
          if mask != 0
            chosen[c] = mask
            assigned[c] = a
            busy[key[a]] |= mask
            occupied |= mask
            break
        break if chosen[c] == 0
        i += 1
      break if i == n
      while i > 0
        i -= 1
        c = queue[i]
        busy[key[assigned[c]]] ^= chosen[c]
  shape[5] = label
  true

-> wassat_course_values(lits, offs, lens, shape, times, key, slots, rooms,
                        teachers, room, assigned, chosen, values) (i64[] i64[] i64[] i64[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i8[]) bool
  ids = i32[key.size]
  count = 0 ## i64
  c = 1 ## i64
  while c <= shape[0]
    row = rooms[c] ## i64
    seen = 0 ## i64
    i = offs[row] ## i64
    while i < offs[row]+lens[row]
      x = lits[i] ## i64
      code = key[x] ## i64
      return false if code == 0
      if ids[code] == 0
        count += 1
        return false if count > shape[1]
        ids[code] = count
      bit = 1<<(ids[code]-1) ## i64
      return false if (seen & bit) != 0
      seen |= bit
      values[x] = ids[code] == room[c] ? 1 : -1
      i += 1
    row = teachers[c]-1
    i = offs[row]
    while i < offs[row]+lens[row]
      x = lits[i]
      values[x] = assigned[c] == x ? 1 : -1
      i += 1
    c += 1
  i = 1
  while i < times.size
    if times[i] != 0
      values[i] = (chosen[times[i]] & (1<<slots[i])) != 0 ? 1 : -1
    i += 1
  true

use course_capacity
use course_days

-> wassat_course_model(formula, deadline, allow_bound = false)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 750000 || nc < 1 || nc > 4000000
  return nil if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  shape = i64[6]
  selector = i32[nv+1]
  times = i32[nv+1]
  days = i32[nv+1]
  rooms = i32[2049]
  unless wassat_course_domains(lits,offs,lens,nc,shape,selector,times,days,rooms)
    return wassat_course_teacher_model(formula,deadline,allow_bound,false)
  return nil if clock_ms() >= deadline
  size = shape[0]+1
  classes = i64[size]
  parent = i64[nv+1]
  wassat_course_classes(lits,offs,lens,nc,selector,times,days,parent,classes)
  key = i32[nv+1]
  teachers = i32[size]
  hours = i32[size]
  daily = i32[size]
  weekly = i32[size]
  return nil unless wassat_course_flags(lits,offs,lens,nc,selector,times,days,parent,key,teachers,hours,daily,weekly)
  slots = i32[nv+1]
  return nil unless wassat_course_limits(shape,times,key,slots,hours,daily,weekly)
  order = i32[64]
  bounds = i32[shape[3]+1]
  forbidden = i64[nv+1]
  return nil unless wassat_course_paths(lits,offs,lens,nc,times,days,slots,shape,order,bounds,forbidden,selector)
  room = i32[size]
  assigned = i32[size]
  chosen = i64[size]
  return nil unless wassat_course_place(lits,offs,lens,shape,classes,teachers,key,hours,daily,weekly,
    order,bounds,forbidden,room,assigned,chosen,deadline)
  values = i8[nv+1]
  return nil unless wassat_course_values(lits,offs,lens,shape,times,key,slots,rooms,
    teachers,room,assigned,chosen,values)
  model = wassat_proposal_complete(formula,values,deadline)
  return nil if model == nil
  {"lane": "course_blocks", "model": model, "meta": shape}

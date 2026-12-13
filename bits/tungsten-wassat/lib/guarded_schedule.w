# SAT proposals for timetables with a shared choice per course. A lesson
# selects a time t, t implies a choice of room r, and under (t,r) each
# course selector a is equivalent to a resource flag z. Combine these into
# one option per (t,r,a), with the selected flag true and the others false.
# The forward implications suggest the map. Only replay on the entire CNF
# (including the reverse implications) can accept a proposed schedule.
use backdoor

WASSAT_SCHEDULE_MAX_LESSONS = 2048
WASSAT_SCHEDULE_MAX_SELECTORS = 8
WASSAT_SCHEDULE_MAX_OPTIONS = 600000
WASSAT_SCHEDULE_MS = 600

# Positive rows give the domains. Positive owner IDs are small selector
# clauses, negative ones are lesson rows. Both are one-based. No variable
# numbering, clause order or literal order is needed to identify a guard.
-> wassat_schedule_index(f, deadline)
  nv = f["nvars"]; nc = f["flat_ncl"]
  return nil if nv < 1 || nv > 160000 || nc < 1 || nc > 3000000
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  return nil if offs.size < nc || lens.size < nc
  owner = i32[nv+1]; slot = i8[nv+1]; head = i32[nv+2]
  rows = i32[WASSAT_SCHEDULE_MAX_LESSONS]
  kind = i8[nc]
  nr = 0; groups = 0; choices = 0; ci = 0
  while ci < nc
    return nil if (ci & 4095) == 0 && clock_ms() >= deadline
    off = offs[ci]; k = lens[ci]
    return nil if k < 1 || k > 128 || off < 0 || off > lits.size-k
    neg = 0; j = 0
    while j < k
      x = lits[off+j]
      return nil if x == 0 || x < -nv || x > nv
      neg += 1 if x < 0
      j += 1
    if neg == 0
      id = ci+1
      if k > WASSAT_SCHEDULE_MAX_SELECTORS
        return nil if nr >= rows.size
        rows[nr] = ci; nr += 1; id = 0-nr
      else
        groups += 1; choices += k
      j = 0
      while j < k
        v = lits[off+j]
        return nil if owner[v] != 0
        owner[v] = id; slot[v] = j
        j += 1
    elsif k == 2 && neg == 2
      u = 0-lits[off]; v = 0-lits[off+1]
      return nil if u == v
      head[u+1] += 1; head[v+1] += 1
      kind[ci] = 2
    elsif neg == 1 && k >= 3 && k <= 9
      kind[ci] = 1
    elsif k == 4 && neg == 3
      kind[ci] = 3
    else
      return nil
    ci += 1
  # Tight schedules with few interchangeable selectors are better left
  # to the existing capacity and clique checks.
  return nil if nr == 0 || groups == 0 || choices < 2*groups
  v = 1
  while v <= nv
    return nil if head[v+1] > 1024
    head[v+1] += head[v]; v += 1
  adj = i32[head[nv+1]]
  cursor = i32[nv+1]
  room = i32[nv+1]; course = i32[nv+1]
  flag = i32[(nv+1)*WASSAT_SCHEDULE_MAX_SELECTORS]
  ci = 0
  while ci < nc
    return nil if (ci & 4095) == 0 && clock_ms() >= deadline
    off = offs[ci]
    if kind[ci] == 2
      u = 0-lits[off]; v = 0-lits[off+1]
      adj[head[u]+cursor[u]] = v; cursor[u] += 1
      adj[head[v]+cursor[v]] = u; cursor[v] += 1
    elsif kind[ci] == 1
      j = 0
      while lits[off+j] > 0
        j += 1
      t = 0-lits[off+j]
      return nil if owner[t] >= 0 || room[t] != 0
      room[t] = ci+1
    elsif kind[ci] == 3
      # Read -t | -r | -a | z. The reverse has positive a.
      a = 0; t = 0; r = 0; z = 0; j = 0
      while j < 4
        x = lits[off+j]
        if x > 0
          z = x
        elsif owner[-x] > 0
          a = 0-x
        elsif owner[-x] < 0
          t = 0-x
        else
          r = 0-x
        j += 1
      if owner[z] == 0
        return nil if a == 0 || t == 0 || r == 0 || r == z
        return nil if course[r] != 0 && course[r] != owner[a]
        course[r] = owner[a]
        key = r*WASSAT_SCHEDULE_MAX_SELECTORS+slot[a]
        return nil if flag[key] != 0 && flag[key] != z
        flag[key] = z
    ci += 1
  { "rows": rows, "nr": nr, "head": head, "adj": adj, "room": room,
    "owner": owner, "course": course, "flag": flag }

# Store each option as t, r, a, z and zero or more negated flags. Options
# in a row have equal length. The first pass bounds the allocation even
# when many lessons refer to the same room and selector group.
-> wassat_schedule_options(f, index, deadline)
  lits = f["flat_lits"] ## i64[]
  offs = f["flat_offs"] ## i64[]
  lens = f["flat_lens"] ## i64[]
  rows = index["rows"]; nr = index["nr"]; room = index["room"]
  owner = index["owner"]; course = index["course"]; flag = index["flag"]
  first = i32[nr+1]; group = i32[nr]; width = i32[nr]
  pos = i32[0]; data = i32[0]
  pass = 0
  while pass < 2
    count = 0; at = 0; i = 0
    while i < nr
      return nil if clock_ms() >= deadline
      first[i] = count
      ci = rows[i]; j = 0
      while j < lens[ci]
        t = lits[offs[ci]+j]; rc = room[t]-1
        return nil if rc < 0
        p = 0
        while p < lens[rc]
          r = lits[offs[rc]+p]; p += 1
          next if r < 0
          g = course[r]
          return nil if owner[r] != 0 || g == 0 || (group[i] != 0 && group[i] != g)
          group[i] = g
          k = lens[g-1]; width[i] = k+3
          if pass == 0
            count += k; at += k*(k+3)
            return nil if count > WASSAT_SCHEDULE_MAX_OPTIONS
          else
            base = r*WASSAT_SCHEDULE_MAX_SELECTORS
            a = 0
            while a < k
              return nil if flag[base+a] == 0
              pos[count] = at; count += 1
              data[at] = t; data[at+1] = r
              data[at+2] = lits[offs[g-1]+a]; data[at+3] = flag[base+a]
              at += 4
              b = 0
              while b < k
                if b != a
                  data[at] = 0-flag[base+b]; at += 1
                b += 1
              a += 1
        j += 1
      i += 1
    first[nr] = count
    if pass == 0
      pos = i32[count]; data = i32[at]
    pass += 1
  { "first": first, "pos": pos, "data": data, "group": group, "width": width }

# penalty[nv+x] counts active reasons not to set literal x. An option
# contributes one to the complement of each literal and to all binary
# neighbours of its positive literals. Shared flags are reference counted.
-> wassat_schedule_adjust(data, at, width, head, adj, penalty, nv, delta) (i32[] i64 i64 i32[] i32[] i32[] i64 i64)
  end_at = at+width
  while at < end_at
    x = data[at]; at += 1
    penalty[nv-x] += delta
    if x > 0
      p = head[x]
      while p < head[x+1]
        penalty[nv+adj[p]] += delta
        p += 1
  0

-> wassat_schedule_cost(data, at, width, penalty, nv) (i32[] i64 i64 i32[] i64) i64
  score = 0 ## i64
  end_at = at+width
  while at < end_at
    score += penalty[nv+data[at]]
    at += 1
  score

# Greedy construction favours reusing an active resource on equal costs.
# Repacking a course breaks ties uniformly to explore other assignments.
-> wassat_schedule_insert(i, first, pos, data, width, head, adj, penalty, nv, pick, rng, reuse) (i64 i32[] i32[] i32[] i64 i32[] i32[] i32[] i64 i32[] i64[] bool) i64
  best = 1 << 30; ties = 0; choice = first[i]
  j = first[i]
  while j < first[i+1]
    at = pos[j]
    score = 2*wassat_schedule_cost(data,at,width,penalty,nv)
    score -= 1 if reuse && penalty[nv-data[at+3]] > 0
    if score < best
      best = score; ties = 0
    if score == best
      ties += 1
      choice = j if wassat_xorshift32(rng)%ties == 0
    j += 1
  pick[i] = choice
  wassat_schedule_adjust(data,pos[choice],width,head,adj,penalty,nv,1)
  (best+1)/2

-> wassat_schedule_trial(index, opts, nv, pick, meta, deadline)
  nr = index["nr"]; head = index["head"]; adj = index["adj"]
  first = opts["first"]; pos = opts["pos"]; data = opts["data"]
  width = opts["width"]; group = opts["group"]
  penalty = i32[2*nv+1]; tabu = i32[pos.size]
  order = i32[nr]; rng = i64[1]; rng[0] = meta[2]
  i = 0
  while i < nr
    order[i] = i; i += 1
  i = nr-1
  while i > 0
    j = wassat_xorshift32(rng)%(i+1)
    tmp = order[j]; order[j] = order[i]; order[i] = tmp
    i -= 1

  # Give the least flexible courses their pick of times first.
  total = 0; k = 4
  while k <= 3+WASSAT_SCHEDULE_MAX_SELECTORS
    j = 0
    while j < nr
      i = order[j]; j += 1
      next if width[i] != k
      return false if clock_ms() >= deadline
      total += wassat_schedule_insert(i,first,pos,data,k,head,adj,penalty,nv,pick,rng,true)
    k += 1

  low = total
  step = 0
  while total > 0 && step < 600
    return false if clock_ms() >= deadline
    step += 1; meta[3] += 1
    if step%24 == 0
      # Changing a shared selector one lesson at a time would conflict
      # with its other lessons. Remove a whole conflicted course first.
      family = 0; ties = 0; j = 0
      while j < nr
        i = order[j]; j += 1
        if wassat_schedule_cost(data,pos[pick[i]],width[i],penalty,nv) > 0
          ties += 1
          family = group[i] if wassat_xorshift32(rng)%ties == 0
      return false if family == 0
      i = 0
      while i < nr
        if group[i] == family
          at = pos[pick[i]]
          wassat_schedule_adjust(data,at,width[i],head,adj,penalty,nv,-1)
          total -= wassat_schedule_cost(data,at,width[i],penalty,nv)
        i += 1
      i = 0
      while i < nr
        if group[i] == family
          return false if clock_ms() >= deadline
          total += wassat_schedule_insert(i,first,pos,data,width[i],head,adj,penalty,nv,pick,rng,false)
        i += 1
      meta[4] += 1
    else
      # All deltas are measured with the old option removed. Block an
      # immediate reversal unless it would set a new conflict minimum.
      best = 1 << 30; ties = 0; row = -1; choice = 0
      i = 0
      while i < nr
        at = pos[pick[i]]; k = width[i]
        if wassat_schedule_cost(data,at,k,penalty,nv) != 0
          return false if clock_ms() >= deadline
          wassat_schedule_adjust(data,at,k,head,adj,penalty,nv,-1)
          old = wassat_schedule_cost(data,at,k,penalty,nv)
          j = first[i]
          while j < first[i+1]
            if j != pick[i]
              delta = wassat_schedule_cost(data,pos[j],k,penalty,nv)-old
              if tabu[j] <= step || total+delta < low
                if delta < best
                  best = delta; ties = 0
                if delta == best
                  ties += 1
                  if wassat_xorshift32(rng)%ties == 0
                    row = i; choice = j
            j += 1
          wassat_schedule_adjust(data,at,k,head,adj,penalty,nv,1)
        i += 1
      if row >= 0
        tabu[pick[row]] = step+3+wassat_xorshift32(rng)%10+total*3/5
        wassat_schedule_adjust(data,pos[pick[row]],width[row],head,adj,penalty,nv,-1)
        pick[row] = choice
        wassat_schedule_adjust(data,pos[choice],width[row],head,adj,penalty,nv,1)
        total += best
    low = total if total < low
  total == 0

# No schedule or exhausted budget means no proposal. Unused variables
# default to false. Use the common input checker before returning a model.
-> wassat_schedule_model(f, deadline)
  index = wassat_schedule_index(f,deadline)
  return nil if index == nil
  opts = wassat_schedule_options(f,index,deadline)
  return nil if opts == nil
  nr = index["nr"]; nv = f["nvars"]
  pos = opts["pos"]; data = opts["data"]
  pick = i32[nr]; meta = i64[5]
  meta[0] = nr; meta[1] = pos.size
  while meta[2] < 12 && clock_ms() < deadline
    meta[2] += 1
    if wassat_schedule_trial(index,opts,nv,pick,meta,deadline)
      model = i64[nv]; v = 1
      while v <= nv
        model[v-1] = 0-v; v += 1
      i = 0
      while i < nr
        # Only t, r, a and the selected z are positive.
        at = pos[pick[i]]; j = 0
        while j < 4
          v = data[at+j]; model[v-1] = v
          j += 1
        i += 1
      return nil unless wassat_model_satisfies?(f,model)
      return { "lane": "guarded_schedule", "model": model, "meta": meta }
  nil

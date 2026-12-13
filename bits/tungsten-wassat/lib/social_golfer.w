# SAT-only construction for social golfer schedules. Rotate a partition
# of the players to generate all rounds. Relabel to the two rounds fixed
# by the input, then lift seat choices through the original clauses.
use model_proposal

-> wassat_golf_shift(p, weeks, moving, k) (i64 i64 i64 i64) i64
  return p if p >= moving
  p - p%weeks + (p+k)%weeks

# The two rounds define a bipartite graph on groups. Its edges are
# players. Permute the first round and match columns of the second by
# their incident rows. Equal columns may be matched in either order.
-> wassat_golf_align(groups, src, dst, names, perm, depth, free, deadline) (i64 i64[] i64[] i64[] i64[] i64 i64 i64) bool
  if depth < groups
    return false if clock_ms() >= deadline
    options = free ## i64
    while options != 0
      g = cttz(options) ## i64
      options ^= 1<<g
      perm[depth] = g
      if wassat_golf_align(groups,src,dst,names,perm,depth+1,free ^ (1<<g),deadline)
        return true
    return false
  used = 0 ## i64
  j = 0 ## i64
  while j < groups
    k = 0 ## i64
    while k < groups
      if (used & (1<<k)) == 0
        i = 0 ## i64
        while i < groups
          a = src[i*groups+j] ## i64
          b = dst[perm[i]*groups+k] ## i64
          break if (a == 0) != (b == 0)
          names[a-1] = b-1 if a != 0
          i += 1
        break if i == groups
      k += 1
    return false if k == groups
    used |= 1<<k
    j += 1
  true

# A pair of rotating players is characterized by its two cycles and
# relative offset. Within a single cycle the two directions coincide.
-> wassat_golf_pair(x, y, weeks, moving) (i64 i64 i64 i64) i64
  a = x / weeks ## i64
  b = y / weeks ## i64
  delta = (y-x)%weeks ## i64
  delta = weeks-delta if a == b && 2*delta > weeks
  (a*(moving / weeks)+b)*weeks+delta

# Search one partition. Each fixed player shares a group with one member
# of every moving cycle. Other groups start with the least unused player.
# The shape holds player count, group size, weeks, moving players, nodes.
-> wassat_golf_partition(shape, pos, free, seats, used, dst, names, deadline) (i64[] i64 i64 i64[] i8[] i64[] i64[] i64) bool
  n = shape[0] ## i64
  size = shape[1] ## i64
  weeks = shape[2] ## i64
  moving = shape[3] ## i64
  shape[4] += 1
  return false if shape[4] > 200000 || clock_ms() >= deadline
  if pos == n
    groups = n / size ## i64
    src = i64[groups*groups]
    row = i64[n]
    i = 0 ## i64
    while i < n
      row[seats[i]] = i / size
      i += 1
    i = 0
    while i < n
      p = wassat_golf_shift(seats[i],weeks,moving,1) ## i64
      src[row[p]*groups+i / size] = p+1
      i += 1
    return wassat_golf_align(groups,src,dst,names,i64[groups],0,(1<<groups)-1,deadline)
  base = pos - pos%size ## i64
  group = pos / size ## i64
  fixed = group < n-moving
  if pos == base && fixed
    seats[pos] = moving+group
    return wassat_golf_partition(shape,pos+1,free,seats,used,dst,names,deadline)
  first = fixed ? base+1 : base ## i64
  choices = free ## i64
  if fixed
    # Translate each cycle so its representative in group zero is zero.
    choices &= ((1<<weeks)-1) << ((pos-first)*weeks)
    choices &= 1<<((pos-first)*weeks) if group == 0
  elsif pos == base
    choices &= -choices
  else
    choices &= -1 << (seats[pos-1]+1)
  while choices != 0
    y = cttz(choices) ## i64
    choices ^= 1<<y
    i = first
    while i < pos
      key = wassat_golf_pair(seats[i],y,weeks,moving) ## i64
      break if used[key] != 0
      used[key] = 1
      i += 1
    if i == pos
      seats[pos] = y
      if wassat_golf_partition(shape,pos+1,free ^ (1<<y),seats,used,dst,names,deadline)
        return true
    while i > first
      i -= 1
      used[wassat_golf_pair(seats[i],y,weeks,moving)] = 0
  false

# A seat belongs to two long clauses, one for each position and one
# for each player that week. The shorter disjunctions link all seats
# in a group for a given player to a single membership variable.
# Union seats by week, membership flags by group, and sequential
# counter variables by the player pair whose meetings they limit.
-> wassat_golf_components(lits, offs, lens, nc, n, size, owner, parent, units) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[]) bool
  i = 1 ## i64
  while i < parent.size
    parent[i] = i
    i += 1
  ci = 0 ## i64
  while ci < nc
    off = offs[ci] ## i64
    if lens[ci] == n
      a = 0 ## i64
      j = off ## i64
      while j < off+n
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        owner[v] = -1
        b = wassat_proposal_root(parent,v) ## i64
        a = b if a == 0
        parent[b] = a
        j += 1
    elsif lens[ci] == 1
      x = lits[off]
      units[x < 0 ? -x : x] = x
    ci += 1
  ci = 0
  while ci < nc
    if lens[ci] == size+1
      off = offs[ci]
      a = 0
      j = off
      while j <= off+size
        x = lits[j]
        v = x < 0 ? -x : x
        if owner[v] != -1
          return false if a != 0 || owner[v] != 0
          a = v
        j += 1
      return false if a == 0
      j = off
      while j <= off+size
        x = lits[j]
        owner[x < 0 ? -x : x] = a
        j += 1
    ci += 1
  ci = 0
  while ci < nc
    if lens[ci] == 2 || lens[ci] == 3
      a = 0
      j = offs[ci]
      while j < offs[ci]+lens[ci]
        x = lits[j]
        v = x < 0 ? -x : x
        if (lens[ci] == 2 && owner[v] == 0) || (lens[ci] == 3 && owner[v] == v)
          b = wassat_proposal_root(parent,v)
          a = b if a == 0
          parent[b] = a
        j += 1
    ci += 1
  true

# A player is identified by any two of its incident pair counters.
# Take the two smallest distinct roots, invariant across all groups.
-> wassat_golf_players(lits, offs, lens, nc, n, owner, parent, player) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[]) bool
  lo = i64[parent.size]
  hi = i64[parent.size]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 3
      pair = 0 ## i64
      count = 0 ## i64
      off = offs[ci] ## i64
      j = off ## i64
      while j < off+3
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        count += 1 if owner[v] == v
        pair = wassat_proposal_root(parent,v) if owner[v] == 0
        j += 1
      if count == 2 && pair != 0
        j = off
        while j < off+3
          x = lits[j]
          v = x < 0 ? -x : x
          if owner[v] == v
            if lo[v] == 0 || pair < lo[v]
              hi[v] = lo[v]
              lo[v] = pair
            elsif pair != lo[v] && (hi[v] == 0 || pair < hi[v])
              hi[v] = pair
          j += 1
    ci += 1
  names = i64[n]
  count = 0
  v = 1
  while v < parent.size
    if owner[v] == v
      return false if hi[v] == 0
      i = 0 ## i64
      while i < count && (lo[names[i]] != lo[v] || hi[names[i]] != hi[v])
        i += 1
      if i == count
        return false if count == n
        names[i] = v
        count += 1
      player[v] = i
    v += 1
  count == n

# Keep position clauses (all members of a single group) and index the
# corresponding signed literal by week, position and player.
-> wassat_golf_positions(lits, offs, lens, nc, shape, owner, parent, player, slots) (i64[] i64[] i64[] i64 i64[] i64[] i64[] i64[] i64[]) bool
  n = shape[0] ## i64
  size = shape[1] ## i64
  weeks = shape[2] ## i64
  groups = n / size ## i64
  index = i64[parent.size]
  lengths = i64[weeks]
  fill = i64[weeks*groups]
  nw = 0 ## i64
  positions = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == n
      off = offs[ci] ## i64
      group = 0 ## i64
      j = off ## i64
      while j < off+n
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        return false if owner[v] <= 0 || owner[v] == v
        g = wassat_proposal_root(parent,owner[v]) ## i64
        group = g if j == off
        break if g != group
        j += 1
      if j == off+n
        root = wassat_proposal_root(parent,v) ## i64
        if index[root] == 0
          nw += 1
          return false if nw > weeks
          index[root] = nw
        w = index[root]-1 ## i64
        if index[group] == 0
          return false if lengths[w] >= groups
          lengths[w] += 1
          index[group] = w*groups+lengths[w]
        g = index[group]-1
        return false if g / groups != w || fill[g] == size
        start = (g*size+fill[g])*n ## i64
        fill[g] += 1
        positions += 1
        j = off
        while j < off+n
          x = lits[j]
          v = x < 0 ? -x : x
          k = start+player[owner[v]] ## i64
          return false if slots[k] != 0
          slots[k] = x
          j += 1
    ci += 1
  positions == n*weeks

# Encode the two complete, pinned weeks as their group incidence graph.
-> wassat_golf_seed(shape, slots, units, values, deadline) (i64[] i64[] i64[] i8[] i64) bool
  n = shape[0] ## i64
  size = shape[1] ## i64
  weeks = shape[2] ## i64
  moving = shape[3] ## i64
  groups = n / size ## i64
  pinned = i8[weeks]
  first = i64[n]
  dst = i64[groups*groups]
  fixed = 0 ## i64
  w = 0 ## i64
  while w < weeks
    seen = 0 ## i64
    i = 0 ## i64
    while i < n
      p = 0 ## i64
      while p < n
        x = slots[(w*n+i)*n+p] ## i64
        if units[x < 0 ? -x : x] == x
          return false if (seen & (1<<p)) != 0 || fixed >= 2
          seen |= 1<<p
          if fixed == 0
            first[p] = i / size
          else
            k = first[p]*groups+i / size ## i64
            return false if dst[k] != 0
            dst[k] = p+1
        p += 1
      i += 1
    if seen != 0
      return false if popcount(seen) != n
      pinned[w] = 1
      fixed += 1
    w += 1
  return false if fixed != 2
  seats = i64[n]
  names = i64[n]
  used = i8[(size-1)*(size-1)*weeks]
  return false unless wassat_golf_partition(shape,0,(1<<moving)-1,seats,used,dst,names,deadline)
  shift = 2 ## i64
  w = 0
  while w < weeks
    if pinned[w] == 0
      i = 0
      while i < n
        p = names[wassat_golf_shift(seats[i],weeks,moving,shift)]
        x = slots[(w*n+i)*n+p]
        values[x < 0 ? -x : x] = x < 0 ? -1 : 1
        i += 1
      shift += 1
    w += 1
  true

-> wassat_golf_model(formula, n, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 100000 || nc < 1 || nc > 600000 || clock_ms() >= deadline
  return nil if n < 9 || n > 48 || formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  counts = i64[n+1]
  ci = 0
  while ci < nc
    return nil if lens[ci] < 1 || lens[ci] > n
    counts[lens[ci]] += 1
    ci += 1
  return nil if counts[1] != 2*n || counts[n]%(2*n) != 0
  weeks = counts[n] / (2*n)
  return nil if weeks < 3 || weeks%2 != 1 || weeks > n
  # One membership clause per player and group in every week. Count
  # these directly, since the fixed players may span a whole cycle.
  size = 3
  while size <= 8 && (n%size != 0 || counts[size+1] != weeks*n*(n / size))
    size += 1
  return nil if size > 8
  moving = (size-1)*weeks
  groups = n / size
  return nil if groups > 8 || moving >= n || n-moving > groups
  shape = i64[5]
  shape[0] = n
  shape[1] = size
  shape[2] = weeks
  shape[3] = moving
  owner = i64[nv+1]
  parent = i64[nv+1]
  units = i64[nv+1]
  return nil unless wassat_golf_components(lits,offs,lens,nc,n,size,owner,parent,units)
  player = i64[nv+1]
  return nil unless wassat_golf_players(lits,offs,lens,nc,n,owner,parent,player)
  slots = i64[weeks*n*n]
  return nil unless wassat_golf_positions(lits,offs,lens,nc,shape,owner,parent,player,slots)
  values = i8[nv+1]
  return nil unless wassat_golf_seed(shape,slots,units,values,deadline)
  model = wassat_proposal_complete(formula,values,deadline)
  return nil if model == nil
  {"lane": "social_golfer", "model": model, "meta": shape}

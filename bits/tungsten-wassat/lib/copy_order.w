# Order interchangeable components by their first selected event.
# A repeated incidence pattern only proposes a permutation. Verify
# every generator against the complete input before emitting clauses.
use solver
use model_proposal

# Sort a short row in place, then compute its bucket. Bucket collisions
# never establish equality: compare the entire sorted row on lookup.
-> wassat_copy_bucket(a, off, count, mask) (i64[] i64 i64 i64) i64
  i = off+1 ## i64
  while i < off+count
    x = a[i] ## i64
    j = i ## i64
    while j > off && a[j-1] > x
      a[j] = a[j-1]
      j -= 1
    a[j] = x
    i += 1
  h = count ## i64
  i = off
  while i < off+count
    h = (h*65599+a[i]) & mask
    i += 1
  h

+ WassatCopyOrder
  -> new(@nv, @nc, @width, @deadline)
    @group = i32[@nv+1]
    @degree = i32[@nv+1]
    @event = i32[@nv+1]
    @row = i32[@nv+1]
    @distance = i32[@nv+1]
    @groups = 0
    @size = 0
    @members = i32[@nv+1]
    @mask = 1
    while @mask < 2*@nc
      @mask = 2*@mask+1
    @heads = i32[@mask+1]
    @links = i32[@nc+1]

  # In event encodings, short frame clauses connect successive states
  # of an object. Long rows and their pairwise exclusions also link
  # distinct objects. Keep those out of component discovery.
  -> partition(ls, cs, cl) (i64[] i64[] i64[]) bool
    parent = i64[@nv+1]
    min_degree = @nc+1
    c = 0
    while c < @nc
      w = cl[c]
      return false if w < 1 || w > @width || (w > 4 && w != @width)
      p = cs[c]
      j = p
      while j < p+w
        x = ls[j]; v = x.abs
        @degree[v] += 1
        parent[v] = v if w == 4
        if w == @width
          @event[v] = x
          @row[v] = c+1
        j += 1
      c += 1
    c = 0
    while c < @nc
      w = cl[c]; p = cs[c]; c += 1
      next if w > 4
      if w == 2
        r = @row[ls[p].abs]
        next if r != 0 && r == @row[ls[p+1].abs]
      root = 0
      j = p
      while j < p+w
        v = ls[j].abs
        if parent[v] != 0
          u = wassat_proposal_root(parent,v)
          root = u if root == 0
          parent[u] = root
          min_degree = @degree[v] if w == 1 && @degree[v] < min_degree
        j += 1
    ids = i32[@nv+1]
    local = 0
    v = 1
    while v <= @nv
      if parent[v] != 0
        u = wassat_proposal_root(parent,v)
        if ids[u] == 0
          @groups += 1
          return false if @groups > 32
          ids[u] = @groups
        @group[v] = ids[u]
        local += 1
      @distance[v] = @nv+1
      v += 1
    return false if @groups < 2 || local%@groups != 0
    @size = local / @groups
    # Distances from sparsely occurring unit facts suggest a time order.
    c = 0
    while c < @nc
      v = ls[cs[c]].abs
      @distance[v] = 0 if cl[c] == 1 && @degree[v] == min_degree
      c += 1
    changed = true
    while changed
      return false if clock_ms() >= @deadline
      changed = false
      c = 0
      while c < @nc
        w = cl[c]; p = cs[c]; c += 1
        next unless w == 4
        d = @nv
        j = p
        while j < p+w
          v = ls[j].abs
          d = @distance[v] if @distance[v] < d
          j += 1
        j = p
        while j < p+w
          v = ls[j].abs
          if @distance[v] > d+1
            @distance[v] = d+1
            changed = true
          j += 1
    true

  # Refine signed literal colors by the multisets of neighboring colors.
  # Global variables and long clauses anchor the correspondence.
  -> match(ls, cs, cl) (i64[] i64[] i64[]) bool
    colors = i64[2*@nv+2]
    sums = i64[colors.size]
    v = 2
    while v < colors.size
      colors[v] = v if @group[v / 2] == 0
      v += 1
    pass = 0
    while pass < 4
      c = 0
      while c < @nc
        p = cs[c]; w = cl[c]; h = w
        if w == @width
          h = @width+c+1
        else
          j = p
          while j < p+w
            x = ls[j]
            b = 2*x.abs+(x < 0 ? 1 : 0)
            h += colors[b]
            j += 1
        h = (h*65599) & 1073741823
        h = ((h ^ (h>>13))*65599) & 1073741823
        j = p
        while j < p+w
          x = ls[j]
          b = 2*x.abs+(x < 0 ? 1 : 0)
          sums[b] += h
          j += 1
        c += 1
      v = 2
      while v < colors.size
        if @group[v / 2] != 0
          colors[v] = (sums[v]+31*sums[v ^ 1]+257*colors[v]) & 1073741823
        v += 1
      v = 2
      while v < colors.size
        sums[v] = 0
        v += 1
      pass += 1
    # Equal color pairs give a candidate signed bijection. Refuse
    # duplicates within a component, incomplete copies and sign ties.
    keys = {}
    v = 1
    while v <= @nv
      g = @group[v]
      if g > 0
        a = colors[2*v]; b = colors[2*v+1]
        return false if a == b
        key = a < b ? (a<<30)+b : (b<<30)+a
        if !keys.has_key?(key)
          return false if keys.size >= @size
          keys[key] = keys.size+1
        id = keys[key]-1
        at = (g-1)*@size+id
        return false if @members[at] != 0
        @members[at] = a < b ? v : -v
      v += 1
    keys.size == @size

  -> contains(sorted, cs, cl, tmp, w) (i64[] i64[] i64[] i64[] i64) bool
    pos = @heads[wassat_copy_bucket(tmp,0,w,@mask)]
    while pos != 0
      if cl[pos-1] == w
        j = 0
        while j < w && tmp[j] == sorted[cs[pos-1]+j]
          j += 1
        return true if j == w
      pos = @links[pos]
    false

  # Transpositions with the first component generate every permutation.
  # Each swap is its own inverse, including the signs. Membership in
  # the original clause set therefore suffices in both directions.
  -> verify(ls, cs, cl, sorted) (i64[] i64[] i64[] i64[]) bool
    c = 0
    while c < @nc
      p = cs[c]; w = cl[c]
      j = p
      while j < p+w
        sorted[j] = ls[j]
        j += 1
      h = wassat_copy_bucket(sorted,p,w,@mask)
      @links[c+1] = @heads[h]
      @heads[h] = c+1
      c += 1
    tmp = i64[@width]
    perm = i32[@nv+1]
    g = 1
    while g < @groups
      v = 1
      while v <= @nv
        perm[v] = v
        v += 1
      j = 0
      while j < @size
        a = @members[j]; b = @members[g*@size+j]
        return false if a == 0 || b == 0
        perm[a.abs] = a > 0 ? b : -b
        perm[b.abs] = b > 0 ? a : -a
        j += 1
      c = 0
      while c < @nc
        return false if (c & 1023) == 0 && clock_ms() >= @deadline
        w = cl[c]
        j = 0
        while j < w
          x = ls[cs[c]+j]
          tmp[j] = x > 0 ? perm[x] : -perm[-x]
          j += 1
        return false unless self.contains(sorted,cs,cl,tmp,w)
        c += 1
      g += 1
    true

  # Select events in the first copy and translate them using exactly
  # the checked permutations. A binary exclusion between each pair
  # lets us insist on strict order for finite first-event times.
  -> events(cs, cl, sorted) (i64[] i64[] i64[])
    order = []
    tmp = i64[2]
    j = 0
    while j < @size
      v = @members[j].abs
      if @event[v] != 0 && @degree[v] >= @width
        entry = []
        g = 0
        while g < @groups
          x = @members[g*@size+j]
          x = -x if @members[j] != @event[v]
          i = 0
          while i < g
            tmp[0] = -x; tmp[1] = -entry[i]
            return nil unless self.contains(sorted,cs,cl,tmp,2)
            i += 1
          entry.push(x)
          g += 1
        k = order.size
        order.push(entry)
        while k > 0
          u = order[k-1][0].abs
          break if @distance[u] < @distance[v] || (@distance[u] == @distance[v] && @row[u] <= @row[v])
          order[k] = order[k-1]
          k -= 1
        order[k] = entry
      j += 1
    order

  # p[g,j] = OR of events 0..j in copy g. If p[g,j] holds, then
  # p[g-1,j-1] holds too. Copies without events may remain at the end.
  -> lift(f, order, work)
    width = order.size
    return nil if width < 2 || clock_ms() >= @deadline
    count = @groups*width
    added = 3*count-@groups+(@groups-1)*width
    nl = f["flat_nlits"]
    lits = i64[nl+7*count-3*@groups+(@groups-1)*(2*width-1)]
    offs = i64[@nc+added]; lens = i64[offs.size]
    old = f["flat_lits"]
    p = 0
    while p < nl
      lits[p] = old[p]
      p += 1
    c = 0
    while c < @nc
      offs[c] = f["flat_offs"][c]
      lens[c] = f["flat_lens"][c]
      c += 1
    g = 0
    while g < @groups
      j = 0
      while j < width
        x = order[j][g]
        last = @nv+g*width+j+1
        offs[c] = p; lens[c] = 2; c += 1
        lits[p] = -x; lits[p+1] = last; p += 2
        offs[c] = p
        if j > 0
          lens[c] = 3; c += 1
          lits[p] = -last; lits[p+1] = x; lits[p+2] = last-1; p += 3
          offs[c] = p; lens[c] = 2; c += 1
          lits[p] = last; lits[p+1] = 1-last; p += 2
        else
          lens[c] = 2; c += 1
          lits[p] = x; lits[p+1] = -last; p += 2
        if g > 0
          offs[c] = p
          lits[p] = -last; p += 1
          if j == 0
            lens[c] = 1
          else
            lens[c] = 2
            lits[p] = last-width-1; p += 1
          c += 1
        j += 1
      g += 1
    return nil if p != lits.size || c != offs.size
    work[0] = @groups
    work[1] = width
    {"nvars": @nv+count, "nclauses": c, "clauses": [], "boxed": false,
     "flat_lits": lits, "flat_offs": offs, "flat_lens": lens, "flat_ncl": c, "flat_nlits": p}

  -> reduce(f, work)
    ls = f["flat_lits"]; cs = f["flat_offs"]; cl = f["flat_lens"]
    return nil unless self.partition(ls,cs,cl)
    return nil unless self.match(ls,cs,cl)
    sorted = i64[f["flat_nlits"]]
    return nil unless self.verify(ls,cs,cl,sorted)
    order = self.events(cs,cl,sorted)
    return nil if order == nil
    self.lift(f,order,work)

-> wassat_copy_order(f, width, deadline, work)
  nv = f["nvars"]
  nc = f["flat_ncl"]
  return nil if f["flat_lits_bits"] == 32 || width < 6 || width > 64 || nv > 20000 || nc > 200000
  return nil if clock_ms() >= deadline
  WassatCopyOrder.new(nv,nc,width,deadline).reduce(f,work)

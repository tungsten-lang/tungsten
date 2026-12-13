# Search for a sequence of median reversals when successive rows and
# rows two apart have required intersections. Follow a point for a
# whole half-turn, then cover the slots by mutually compatible tracks.
# These are bounded SAT proposals. Only a checked completion can win.
use windmill_orbit

# A row has six slots, plus an optional pair of outer slots at a
# change of direction. Joining its middle two slots makes a five.
# L and R are the median positions before and after reversal. The
# median continues into the next row. The point next to it continues
# two rows ahead, on the side determined by the intervening row.
# The coordinate system reverses on passing the end of a half-turn.
-> wassat_track_chains(meta, dir, width, left, right, arc, parts, gap) (i64[] i32[] i32[] i32[] i32[] i32[] i32[] i32[]) bool
  steps = meta[1] ## i64
  pred = i8[steps*8]
  i = 0 ## i64
  slots = 0 ## i64
  while i < steps
    left[i] = width[i] / 2+(dir[i] > 0 ? 1 : -2)
    right[i] = width[i]-1-left[i]
    slots += width[i]
    i += 1
  i = 0
  while i < steps*8
    arc[i] = -1
    i += 1
  i = 0
  while i < steps
    j = (i+1)%steps ## i64
    k = (i+2)%steps ## i64
    side = j == 0 ? -dir[j] : dir[j] ## i64
    x = 8*i+right[i] ## i64
    y = 8*j+left[j] ## i64
    z = 8*k+left[k]+(k < i ? -side : side) ## i64
    return false if pred[y] != 0 || pred[z] != 0
    arc[x] = y
    arc[x-side] = z
    pred[y] = 1
    pred[z] = 1
    i += 1
  # Each maximal chain is a column of the cover. Count the chains
  # that change sides. Each physical point uses an odd number of them.
  count = 0 ## i64
  changes = 0 ## i64
  i = 0
  while i < steps
    j = 0 ## i64
    while j < width[i]
      x = i*8+j ## i64
      if pred[x] == 0
        return false if count >= 124
        p = count*5 ## i64
        parts[p] = x
        parts[p+4] = width[i] == 8 && (j == 0 || j == 7) ? 1 : 0
        distance = 0 ## i64
        while arc[x] >= 0
          distance += (steps+arc[x] / 8-x / 8)%steps
          return false if distance >= steps
          x = arc[x]
        parts[p+1] = x
        parts[p+2] = distance
        before = wassat_orbit_sign(j-left[i]) ## i64
        after = wassat_orbit_sign(right[x / 8]-x%8) ## i64
        parts[p+3] = before != (x / 8 < i ? -after : after) ? 1 : 0
        changes += parts[p+3]
        count += 1
      j += 1
    i += 1
  return false if count != slots-2*steps || changes < meta[0] || (changes-meta[0])%2 != 0
  meta[7] = count
  meta[8] = changes-meta[0]
  # Join a chain end to a later start on the same side. Leave time
  # for the intervening points to move past the median. A zero gap
  # identifies the two central slots of a shortened block.
  i = 0
  while i < count
    a = parts[5*i+1] ## i64
    u = a / 8 ## i64
    out_side = wassat_orbit_sign(right[u]-a%8) ## i64
    next_dir = u+1 == steps ? -dir[0] : dir[u+1] ## i64
    away = out_side*(right[u]-a%8)+(out_side == next_dir ? 0 : 1) ## i64
    j = 0
    while j < count
      b = parts[5*j] ## i64
      v = b / 8 ## i64
      in_side = wassat_orbit_sign(b%8-left[v]) ## i64
      prev_dir = v == 0 ? -dir[steps-1] : dir[v-1] ## i64
      approach = in_side*(b%8-left[v])+(in_side == prev_dir ? 0 : 1) ## i64
      dist = v > u ? v-u : steps+v-u ## i64
      if dist < 3 || dist < away || dist < approach || out_side != (v > u ? in_side : -in_side)
        dist = steps+1
      if u == v && a%8 == left[u]-dir[u] && b%8 == right[u]+dir[u]
        dist = 0
      gap[i*count+j] = dist
      j += 1
    i += 1
  true

# A track covers up to 124 chains in two 62-bit words. The remaining
# fields record the rows visited, the side on other rows, rows where
# two slots coalesce, rows using outer slots, and excess side changes.
-> wassat_track_add(meta, width, right, arc, parts, seq, q, lo, hi, cost, tracks, rank) (i64[] i32[] i32[] i32[] i32[] i32[] i64 i64 i64 i64 i64[] i8[])
  steps = meta[1] ## i64
  start = meta[9]*8 ## i64
  if start >= tracks.size
    meta[5] = 1
    return
  visit = 0 ## i64
  lt = 0 ## i64
  gt = 0 ## i64
  thin = 0 ## i64
  outer = 0 ## i64
  j = 0 ## i64
  while j < q
    x = parts[5*seq[j]] ## i64
    while x >= 0
      i = x / 8 ## i64
      visit |= 1<<i
      rank[meta[9]*steps+i] = x%8
      outer |= 1<<i if width[i] == 8 && (x%8 == 0 || x%8 == 7)
      y = arc[x] ## i64
      if y < 0
        y = parts[5*seq[(j+1)%q]]
        if y / 8 == i && x != y
          thin |= 1<<i
          break
      stop = y / 8 ## i64
      stop += steps if stop <= i
      k = i+1 ## i64
      while k < stop
        if (right[i] < x%8) != (k >= steps)
          lt |= 1<<(k%steps)
        else
          gt |= 1<<(k%steps)
        k += 1
      x = arc[x]
    j += 1
  return if (lt | gt | visit) != (1<<steps)-1
  tracks[start] = lo
  tracks[start+1] = hi
  tracks[start+2] = visit
  tracks[start+3] = lt
  tracks[start+4] = gt
  tracks[start+5] = thin
  tracks[start+6] = outer
  tracks[start+7] = cost
  meta[9] += 1

# Enumerate short cyclic lists of chains once, starting at the least
# index. Bound the number of jumps across unused rows independently
# of the number of joins inside a single row.
-> wassat_track_build(meta, width, right, arc, parts, gap, seq, tracks, rank, q, duration,
                      changes, jumps, lo, hi) (i64[] i32[] i32[] i32[] i32[] i32[] i32[] i64[] i8[] i64 i64 i64 i64 i64 i64)
  steps = meta[1] ## i64
  count = meta[7] ## i64
  start = seq[0] ## i64
  row = seq[q-1]*count ## i64
  close = gap[row+start] ## i64
  if duration+close == steps && (jumps < 3 || close == 0) && changes%2 == 1
    wassat_track_add(meta,width,right,arc,parts,seq,q,lo,hi,changes-1,tracks,rank)
  return if q >= 9
  k = start+1 ## i64
  while k < count
    dist = gap[row+k] ## i64
    time = duration+dist+parts[5*k+2] ## i64
    odd = changes+parts[5*k+3] ## i64
    if time <= steps && odd <= 5 && odd <= meta[8]+1 && (jumps < 3 || dist == 0)
      bit = 1<<(k%62) ## i64
      if ((k < 62 ? lo : hi) & bit) == 0
        seq[q] = k
        wassat_track_build(meta,width,right,arc,parts,gap,seq,tracks,rank,q+1,time,
          odd,jumps+(dist > 0 ? 1 : 0),lo | (k < 62 ? bit : 0),hi | (k >= 62 ? bit : 0))
        return if meta[5] != 0
    k += 1

# If two tracks visit the same row, their order must reverse there.
# Without such a row the known comparisons must still change at most
# once. Row zero is the low bit, so a mask numerically below a single
# bit contains only earlier rows.
-> wassat_track_compatible(tracks, rank, steps, x, y) (i64[] i8[] i64 i64 i64) bool
  a = 8*x ## i64
  b = 8*y ## i64
  return false if ((tracks[a+5] & tracks[b+6]) | (tracks[a+6] & tracks[b+5])) != 0
  va = tracks[a+2] ## i64
  vb = tracks[b+2] ## i64
  meet = va & vb ## i64
  return false if (meet & (meet-1)) != 0
  less = (tracks[a+3] & (vb | tracks[b+4])) | (va & tracks[b+4]) ## i64
  more = (tracks[b+3] & (va | tracks[a+4])) | (vb & tracks[a+4]) ## i64
  if meet == 0
    return less == 0 || more == 0 || less < (more & -more) || more < (less & -less)
  d = ctz(meet) ## i64
  if rank[x*steps+d] > rank[y*steps+d]
    return more < meet && (less & (meet-1)) == 0
  less < meet && (more & (meet-1)) == 0

-> wassat_track_count(counts, base, low, high) (i32[] i64 i64 i64)
  while low != 0
    counts[base+ctz(low)] += 1
    low &= low-1
  while high != 0
    counts[base+62+ctz(high)] += 1
    high &= high-1

# Every chain outside a proposed track needs at least one disjoint
# track that can coexist with it. One witness can support several
# chains. Witnesses need not agree with each other until the cover.
-> wassat_track_supported(meta, tracks, rank, starts, index, x, lo, hi) (i64[] i64[] i8[] i32[] i32[] i64 i64 i64) bool
  a = 8*x ## i64
  cost = meta[8]-tracks[a+7] ## i64
  budget = meta[6]-popcount(tracks[a+5]) ## i64
  return false if cost < 0 || budget < 0
  lo ^= tracks[a]
  hi ^= tracks[a+1]
  while (lo | hi) != 0
    col = lo != 0 ? ctz(lo) : 62+ctz(hi) ## i64
    i = starts[col] ## i64
    while i < starts[col+1]
      y = index[i] ## i64
      b = 8*y ## i64
      if (
        ((tracks[a] & tracks[b]) | (tracks[a+1] & tracks[b+1])) == 0 && tracks[b+7] <= cost &&
        popcount(tracks[b+5]) <= budget && wassat_track_compatible(tracks,rank,meta[1],x,y)
      )
        lo &= tracks[b] ^ -1
        hi &= tracks[b+1] ^ -1
        break
      i += 1
    return false if i == starts[col+1]
  true

# Index the live tracks by chain. Removing one track can take away
# another's only witness, so repeat until stable. Each track has at
# most nine chains, the bound on the sequence in wassat_track_build.
-> wassat_track_filter(meta, tracks, rank, live, counts, lo, hi) (i64[] i64[] i8[] i32[] i32[] i64 i64) i64
  count = meta[7] ## i64
  size = meta[9] ## i64
  starts = i32[count+1]
  index = i32[9*size]
  while size > 0
    i = 0 ## i64
    while i < count
      return 0 if counts[i] == 0
      starts[i+1] = starts[i]+counts[i]
      counts[i] = 0
      i += 1
    i = 0
    while i < size
      x = live[i] ## i64
      half = 0 ## i64
      while half < 2
        bits = tracks[8*x+half] ## i64
        while bits != 0
          col = half*62+ctz(bits) ## i64
          index[starts[col]+counts[col]] = x
          counts[col] += 1
          bits &= bits-1
        half += 1
      i += 1
    kept = 0 ## i64
    i = 0
    while i < size
      if (i & 63) == 0 && clock_ms() >= meta[4]
        meta[5] = 1
        return 0
      x = live[i] ## i64
      if wassat_track_supported(meta,tracks,rank,starts,index,x,lo,hi)
        live[kept] = x
        kept += 1
      i += 1
    return size if kept == size
    size = kept
    i = 0
    while i < count
      counts[i] = 0
      i += 1
    i = 0
    while i < size
      wassat_track_count(counts,0,tracks[8*live[i]],tracks[8*live[i]+1])
      i += 1
  0

# Choose the least supported mandatory chain, postponing the optional
# ends. Filter the remaining tracks once per branch. Counts and live
# lists on earlier levels stay intact for backtracking.
-> wassat_track_cover(meta, parts, tracks, rank, live, counts, chosen, depth, size, lo, hi,
                      excess, thin) (i64[] i32[] i64[] i8[] i32[] i32[] i32[] i64 i64 i64 i64 i64 i64) bool
  if (lo | hi) == 0
    meta[10] = depth
    return excess == 0
  if (meta[3] & 255) == 0 && clock_ms() >= meta[4]
    meta[5] = 1
    return false
  meta[3] += 1
  count = meta[7] ## i64
  stride = meta[9] ## i64
  best = 2*stride+1 ## i64
  col = 0 ## i64
  half = 0 ## i64
  while half <= 1
    need = half == 0 ? lo : hi ## i64
    while need != 0
      k = 62*half+ctz(need) ## i64
      ways = counts[depth*count+k] ## i64
      return false if ways == 0
      ways += stride if parts[5*k+4] != 0
      if ways < best
        best = ways
        col = k
      need &= need-1
    half += 1
  bit = 1<<(col%62) ## i64
  offset = depth*stride ## i64
  base = (depth+1)*count ## i64
  i = offset ## i64
  while i < offset+size
    x = live[i] ## i64
    a = x*8 ## i64
    if (tracks[a+col / 62] & bit) != 0
      cost = excess-tracks[a+7] ## i64
      budget = thin-popcount(tracks[a+5]) ## i64
      if cost >= 0 && budget >= 0
        j = 0 ## i64
        while j < count
          counts[base+j] = 0
          j += 1
        total = 0 ## i64
        pool_lo = 0 ## i64
        pool_hi = 0 ## i64
        j = offset
        while j < offset+size
          y = live[j] ## i64
          b = y*8 ## i64
          low = tracks[b] ## i64
          high = tracks[b+1] ## i64
          if (
            ((tracks[a] & low) | (tracks[a+1] & high)) == 0 && tracks[b+7] <= cost &&
            popcount(tracks[b+5]) <= budget && wassat_track_compatible(tracks,rank,meta[1],x,y)
          )
            if tracks[b+7] > 0
              pool_lo |= low
              pool_hi |= high
            live[offset+stride+total] = y
            total += 1
            wassat_track_count(counts,base,low,high)
          j += 1
        if cost <= popcount(pool_lo)+popcount(pool_hi)
          chosen[depth] = x
          if wassat_track_cover(meta,parts,tracks,rank,live,counts,chosen,depth+1,total,
              lo ^ tracks[a],hi ^ tracks[a+1],cost,budget)
            return true
          return false if meta[5] != 0
    i += 1
  false

# At each cut, name each point on the side of its first appearance.
# The order of points appearing together gives the prerequisites for
# the column-exclusion sort. Ignore the tracks that drop a pair of ends.
-> wassat_track_label(meta, left, tracks, rank, chosen, guards, negative, values) (i64[] i32[] i64[] i8[] i32[] i32[] i8[] i8[]) bool
  steps = meta[1] ## i64
  n = meta[0] ## i64
  h = n / 2 ## i64
  slots = i32[8*steps]
  widths = i32[steps]
  blocks = i32[12*steps]
  names = i32[meta[10]]
  i = 0 ## i64
  while i < meta[10]
    x = chosen[i] ## i64
    visited = tracks[8*x+2] ## i64
    while visited != 0
      row = ctz(visited) ## i64
      slot = 8*row+rank[x*steps+row] ## i64
      return false if slots[slot] != 0
      slots[slot] = i+1
      visited &= visited-1
    i += 1
  cut = 0 ## i64
  while cut < steps
    flip = 0 ## i64
    while flip < 2
      i = 0
      while i < meta[10]
        names[i] = -1
        i += 1
      l = 0 ## i64
      r = 0 ## i64
      m = 0 ## i64
      d = 0 ## i64
      odd = 0 ## i64
      while d < steps
        u = (d+cut)%steps ## i64
        rev = (u < cut) != (flip == 1)
        size = 0 ## i64
        j = 0 ## i64
        while j < 8
          k = rev ? 7-j : j ## i64
          id = slots[8*u+k]-1 ## i64
          if id >= 0
            if names[id] < 0
              if k == left[u]
                names[id] = h
                m += 1
              elsif (k < left[u]) != rev
                names[id] = l
                l += 1
              else
                names[id] = h+1+r
                r += 1
            blocks[12*d+size] = names[id]
            size += 1
          j += 1
        widths[d] = size
        odd += size%2
        d += 1
      if l == h && r == h && m == 1 && wassat_orbit_relabel(meta,widths,blocks,guards,negative,values)
        meta[11] = odd
        return true
      flip += 1
    cut += 1
  false

# Meta shares the orbit header [n, steps, sectors, nodes, deadline,
# stopped]. The other fields hold the odd limit, chain count, excess,
# track count, solution depth and actual number of odd rows.
-> wassat_track_trial(meta, dir, width, guards, negative, values) (i64[] i32[] i32[] i32[] i8[] i8[]) bool
  steps = meta[1] ## i64
  left = i32[steps]
  right = i32[steps]
  arc = i32[steps*8]
  parts = i32[124*5]
  gap = i32[124*124]
  return false unless wassat_track_chains(meta,dir,width,left,right,arc,parts,gap)
  tracks = i64[16384*8]
  rank = i8[16384*steps]
  seq = i32[9]
  count = meta[7] ## i64
  meta[9] = 0
  i = 0 ## i64
  while i < count
    if clock_ms() >= meta[4]
      meta[5] = 1
      return false
    seq[0] = i
    wassat_track_build(meta,width,right,arc,parts,gap,seq,tracks,rank,1,parts[5*i+2],
      parts[5*i+3],0,i < 62 ? 1<<i : 0,i < 62 ? 0 : 1<<(i-62))
    return false if meta[5] != 0
    i += 1
  # A dummy track consumes both optional ends of the row without
  # adding a point. The two unused side changes count as excess.
  i = 0
  first = -1 ## i64
  while i < count
    if parts[5*i+4] != 0
      if parts[5*i]%8 == 0
        first = i
      else
        pos = meta[9]*8 ## i64
        return false if first < 0 || pos >= tracks.size
        tracks[pos+first / 62] |= 1<<(first%62)
        tracks[pos+i / 62] |= 1<<(i%62)
        tracks[pos+7] = 2
        meta[9] += 1
        first = -1
    i += 1
  size = meta[9] ## i64
  live = i32[size*(count+1)]
  counts = i32[count*(count+1)]
  chosen = i32[count]
  i = 0
  while i < size
    live[i] = i
    wassat_track_count(counts,0,tracks[8*i],tracks[8*i+1])
    i += 1
  lo = (1<<(count < 62 ? count : 62))-1 ## i64
  hi = count <= 62 ? 0 : (1<<(count-62))-1 ## i64
  size = wassat_track_filter(meta,tracks,rank,live,counts,lo,hi)
  return false if size == 0
  return false unless wassat_track_cover(meta,parts,tracks,rank,live,counts,chosen,0,size,lo,hi,meta[8],meta[6])
  wassat_track_label(meta,left,tracks,rank,chosen,guards,negative,values)

# Alternate directions apart from a few repeated signs. Start with
# roughly evenly spaced repeats and leave a double interval at the
# cut. Absorb the rounding error in the middle interval. A half-turn
# has an odd number of flips. On even lengths, first extend the first
# repeat by one row, then try an odd number of isolated repeats.
-> wassat_track_generate(meta, guards, negative, values) (i64[] i32[] i8[] i8[]) bool
  n = meta[0] ## i64
  steps = meta[1] ## i64
  return false if steps < 12 || steps > 24 || n < 15 || n > 61 || n%2 == 0 || meta[6] < 1
  dir = i32[steps]
  width = i32[steps]
  paired = steps%2 == 0
  turns = 4 ## i64
  while turns <= 6
    extra = paired ? 1 : 0 ## i64
    mean = (steps-extra+(turns+1) / 2) / (turns+1) ## i64
    spacing = mean ## i64
    while spacing >= 2
      middle = steps-extra-spacing*turns ## i64
      if middle >= 2
        sign = 1 ## i64
        next_turn = extra ## i64
        j = 0 ## i64
        i = 0 ## i64
        while i < steps
          dir[i] = sign
          width[i] = 6
          if j < turns && i == next_turn
            j += 1
            next_turn += j == turns / 2 ? middle : spacing
          elsif i >= extra
            sign = -sign
          i += 1
        i = 0
        while i < steps
          if dir[i] == (i+1 == steps ? -dir[0] : dir[i+1])
            width[i] = 8
            width[(i+1)%steps] = 8
          i += 1
        return true if wassat_track_trial(meta,dir,width,guards,negative,values)
        return false if meta[5] != 0
      spacing -= 1
    turns += 2
    if turns > 6 && paired
      turns = 3
      paired = false
  false

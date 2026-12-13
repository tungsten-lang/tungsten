# Fixed-mode allowable sequences with threefold rotational symmetry.
# A slot is one position in the increasing block just before its reversal.
# The same point can occupy slots on several lines. Each equality of two
# slots implies the equality of their images in the other two sectors.
# Maintain those equalities in a rollback union-find. A set may contain
# at most one slot per row, and at most one assigned point.
use atomic_stop

-> wassat_orbit_root(parent, u) (i32[] i64) i64
  while parent[u] != u
    u = parent[u]
  u

-> wassat_orbit_undo(parent, label, first, rows, changes, at) (i32[] i32[] i32[] i64[] i32[] i64)
  while changes[0] > at
    u = changes[changes[0]]
    changes[0] -= 1
    if u < 0
      u = -1-u
      first[label[u]] = -1
      label[u] = -1
    else
      rows[parent[u]] ^= rows[u]
      parent[u] = u

-> wassat_orbit_assign(parent, label, first, rows, changes, images, count, slot, point) (i32[] i32[] i32[] i64[] i32[] i32[] i64 i64 i64) bool
  a = wassat_orbit_root(parent,slot)
  return label[a] == point if label[a] >= 0
  prev = first[point]
  if prev < 0
    changes[0] += 1
    changes[changes[0]] = -1-a
    label[a] = point
    first[point] = slot
    return true
  i = 0 ## i64
  while i < count
    a = wassat_orbit_root(parent,images[slot*count+i])
    b = wassat_orbit_root(parent,images[prev*count+i])
    if a != b
      return false if (rows[a] & rows[b]) != 0
      if label[a] >= 0
        return false if label[b] >= 0
        tmp = a
        a = b
        b = tmp
      changes[0] += 1
      changes[changes[0]] = a
      parent[a] = b
      rows[b] |= rows[a]
    i += 1
  true

# Record eligible positions on one side in nearest-first order. A choice
# is a subset of those positions plus the nearest unused points. Keep a
# bit per previous row to identify intersections before changing state.
-> wassat_orbit_options(order, mid, side, fresh, h, wanted, history, options, contacts, start,
                        forbidden, first, parent, rows, d, pivot_slot, greedy) (i32[] i64 i64 i64 i64 i64 i64[] i32[] i64[] i64 i64 i32[] i32[] i64[] i64 i64 bool) i64
  edge = h+1-fresh ## i64
  old = order[mid] ## i64
  pos = 8*start ## i64
  count = 0 ## i64
  i = 1 ## i64
  required = 0 ## i64
  while i < edge && count < 14
    x = order[mid+side*i] ## i64
    if (x-old)*side > 0
      old = x
      if (history[x] & forbidden) == 0
        root = wassat_orbit_root(parent,first[x]) ## i64
        if (rows[root] & (1<<d)) != 0
          j = 1 ## i64
          while j <= wanted && wassat_orbit_root(parent,pivot_slot+side*j) != root
            j += 1
          if j > wanted
            i += 1
            next
          required |= 1<<count
        options[pos+count] = i
        count += 1
    i += 1
  last = start+2 ## i64
  return last if count+fresh < wanted
  bits = (1<<count)-1 ## i64
  bits = (1<<wanted)-1 if greedy && wanted < count
  while bits >= 0 && last < start+514
    add = wanted-popcount(bits) ## i64
    if add >= 0 && add <= fresh && (bits & required) == required
      at = last*8 ## i64
      touched = 0 ## i64
      mask = bits ## i64
      while mask != 0
        distance = options[pos+cttz(mask)] ## i64
        options[at] = distance
        touched |= history[order[mid+side*distance]]
        mask &= mask-1
        at += 1
      i = 0
      while i < add
        options[at+i] = edge+i
        i += 1
      options[8*last+7] = add
      contacts[last] = touched
      last += 1
    break if greedy
    bits -= 1
  last

# Both halves move in the same way. The chosen points move across
# the pivot in reverse order and the others keep their relative order.
-> wassat_orbit_side(order, mid, n, side, options, start, left, right) (i32[] i64 i64 i64 i32[] i64 i64 i64) i64
  h = n / 2 ## i64
  out = mid+n ## i64
  at = out+side*left ## i64
  wrong = 0 ## i64
  taken = 0 ## i64
  i = 1 ## i64
  while i <= h
    x = order[mid+side*i] ## i64
    if taken < left && options[start+taken] == i
      to = out+side*(left-right-taken-1) ## i64
      order[to] = x
      taken += 1
    else
      at += side
      to = at
      order[at] = x
    wrong += 1 if (to < out && x <= h) || (to > out && x >= h)
    i += 1
  wrong

-> wassat_orbit_sign(x) (i64) i64
  x == 0 ? 0 : (x < 0 ? -1 : 1)

# Each orbit contains three points. If y is the rotation of x, the
# side of y after one sector is the opposite of x's initial side.
# A pair (x,y) determines both boundary sides of its missing third
# point. Count how many as yet unpaired points fit each requirement.
# Also bound how many side changes fit before the next boundary.
-> wassat_orbit_sides(meta, order, capacity, parent, label, first, images, d) (i64[] i32[] i32[] i32[] i32[] i32[] i32[] i64) bool
  n = meta[0] ## i64
  steps = meta[1] ## i64
  count = meta[2] ## i64
  k = steps / 3 ## i64
  h = n / 2 ## i64
  start = (steps+1)*n ## i64
  i = 7 ## i64
  while i < 16
    meta[i] = 0
    i += 1
  wrong = 0 ## i64
  i = 0
  while i < n
    x = order[d*n+i] ## i64
    a = wassat_orbit_sign(x-h) ## i64
    b = order[start+x] ## i64
    if first[x] < 0
      meta[11+3*a+b] += 1
    else
      base = first[x]*count ## i64
      y = label[wassat_orbit_root(parent,images[base+1])] ## i64
      z = label[wassat_orbit_root(parent,images[base+2])] ## i64
      return false if y == x || z == x
      if y >= 0
        return false if order[start+y] != -a
        sy = wassat_orbit_sign(y-h) ## i64
        if d >= 2*k
          return false if order[start+n+x] != sy
        elsif i != h && (i-h)*sy <= 0
          wrong += 1
        meta[11-3*b-sy] -= 1 if z < 0
      elsif z < 0
        meta[11+3*a+b] += 1
      if count == 6
        r = 0 ## i64
        while r < 3
          if d >= meta[18+r]
            y = label[wassat_orbit_root(parent,images[base+3+r])]
            return false if y >= 0 && order[start+(2+r)*n+y] != a*meta[21+r]
          r += 1
    i += 1
  return false if d < 2*k && wrong > capacity[d]-capacity[2*k]
  i = 7
  while i < 16
    return false if meta[i] < 0
    i += 1
  true

# Cache the sides at sector boundaries and the images of the initial
# order under the three reflections. A snapshot always belongs to the
# current branch, since every path to a deeper row passes through it.
-> wassat_orbit_snapshot(meta, order, d) (i64[] i32[] i64)
  n = meta[0] ## i64
  steps = meta[1] ## i64
  r = 0 ## i64
  while r < 5
    if d == meta[16+r]
      offset = (steps+1+r)*n ## i64
      i = 0 ## i64
      while i < n
        order[offset+order[d*n+i]] = wassat_orbit_sign(i-n / 2)
        i += 1
    r += 1

# meta: n, steps, number of transformations, nodes, deadline, stopped,
# two-step intersections, nine side counts, five snapshots, three signs
# and an optional cumulative node limit for probing generated modes.
-> wassat_orbit_search(meta, widths, capacity, order, history, options, contacts, blocks,
                        before, source, parent, label, first, rows, changes, images, d, lo, hi, wrong) (i64[] i32[] i32[] i32[] i64[] i32[] i64[] i32[] i64[] i32[] i32[] i32[] i32[] i64[] i32[] i32[] i64 i64 i64 i64) bool
  return wrong == 0 if d == meta[1]
  return false if wrong > capacity[d]
  return false if meta[24] != 0 && meta[3] >= meta[24]
  if (meta[3] & 1023) == 0 && clock_ms() >= meta[4]
    meta[5] = 1
    return false
  meta[3] += 1
  wassat_orbit_snapshot(meta,order,d)
  if d >= meta[1] / 3
    return false unless wassat_orbit_sides(meta,order,capacity,parent,label,first,images,d)
  n = meta[0] ## i64
  steps = meta[1] ## i64
  mid = d*n+n / 2 ## i64
  pivot = order[mid] ## i64
  size = widths[d] < 0 ? -widths[d] : widths[d] ## i64
  left = size / 2+1 ## i64
  left = size-left-1 if widths[d] < 0
  right = size-left-1 ## i64
  # A previous pair of rows in the same orbit tells us if two lines
  # intersect, even when their common point is still unknown.
  yes = 0 ## i64
  no = 0 ## i64
  i = 0 ## i64
  while i < d
    p = source[d*steps+i] ## i64
    if p >= 0
      if (before[p >> 6] & (1<<(p & 63))) != 0
        yes |= 1<<i
      else
        no |= 1<<i
    if d-i == 1 || d-i == steps-1 || (meta[6] != 0 && (d-i == 2 || d-i == steps-2))
      yes |= 1<<i
    i += 1
  return false if (no & (yes | history[pivot])) != 0
  base = d*1028 ## i64
  u = d*12 ## i64
  greedy = meta[24] != 0 && d < steps / 3
  end_l = wassat_orbit_options(order,mid,-1,lo,n / 2,left,history,options,contacts,base,
    no,first,parent,rows,d,u+left,greedy) ## i64
  end_r = wassat_orbit_options(order,mid,1,n-hi,n / 2,right,history,options,contacts,base+514,
    no,first,parent,rows,d,u+left,greedy) ## i64
  blocks[u+left] = pivot
  i = base+2
  while i < end_l
    prior = contacts[i] | history[pivot] ## i64
    if (prior & no) == 0
      j = base+516 ## i64
      while j < end_r
        shared = prior | contacts[j] ## i64
        if (shared & no) == 0 && (shared & yes) == yes
          old = changes[0] ## i64
          k = 0 ## i64
          while k < size
            if k < left
              blocks[u+k] = order[mid-options[8*i+left-1-k]]
            elsif k > left
              blocks[u+k] = order[mid+options[8*j+k-left-1]]
            break unless wassat_orbit_assign(parent,label,first,rows,changes,images,meta[2],u+k,blocks[u+k])
            k += 1
          if k == size
            before[d] = shared
            k = 0
            while k < size
              history[blocks[u+k]] |= 1<<d
              k += 1
            order[mid+n+right-left] = pivot
            remain = ((right-left)*(pivot-n / 2) >= 0 ? 1 : 0) ## i64
            remain += wassat_orbit_side(order,mid,n,-1,options,8*i,left,right)
            remain += wassat_orbit_side(order,mid,n,1,options,8*j,right,left)
            if wassat_orbit_search(meta,widths,capacity,order,history,options,contacts,blocks,
                before,source,parent,label,first,rows,changes,images,d+1,lo-options[8*i+7],hi+options[8*j+7],remain)
              return true
            return false if meta[5] != 0
            k = 0
            while k < size
              history[blocks[u+k]] ^= 1<<d
              k += 1
          wassat_orbit_undo(parent,label,first,rows,changes,old)
        j += 1
    i += 1
  false

# Map a slot to the corresponding position in a rotated or reflected
# row. Passing the end of the sequence reverses orientation once more.
-> wassat_orbit_trial(meta, modes, blocks) (i64[] i32[] i32[]) bool
  return false if meta.size < 25 || meta[0] > 161 || meta[0] < 15 || meta[1] < 6 || meta[1] > 60
  steps = meta[1] ## i64
  wassat_orbit_attempt(meta,modes,blocks,i32[(steps+6)*meta[0]],i32[steps*1028*8],i64[steps*1028])

-> wassat_orbit_attempt(meta, modes, blocks, order, options, contacts) (i64[] i32[] i32[] i32[] i32[] i64[]) bool
  n = meta[0] ## i64
  steps = meta[1] ## i64
  count = meta[2] ## i64
  return false if n < 15 || n > 161 || n%2 == 0 || n%3 != 0
  return false if steps < 6 || steps > 60 || steps%3 != 0 || (count != 3 && count != 6)
  return false if modes.size < steps || blocks.size < 12*steps
  # Start on a reflection axis when available. Otherwise put the
  # widest crossing first, where all the labels are interchangeable.
  k = steps / 3 ## i64
  shift = 0 ## i64
  widest = 0 ## i64
  i = 0 ## i64
  while i < k
    w = modes[i] < 0 ? -modes[i] : modes[i] ## i64
    if w > widest
      widest = w
      shift = i
    i += 1
  shift = k / 2 if count == 6
  shift = 0 if meta[24] != 0
  widths = i32[steps]
  i = 0
  while i < steps
    widths[i] = i+shift < steps ? modes[i+shift] : -modes[i+shift-steps]
    i += 1
  meta[16] = k
  meta[17] = 2*k
  i = 0
  while i < 3
    axis = steps-2*shift+k*i ## i64
    meta[18+i] = count == 6 ? axis%steps : steps
    meta[21+i] = (axis >= steps) != (i == 1) ? -1 : 1
    i += 1
  history = i64[n]
  first = i32[n]
  i = 0
  while i < n
    order[i] = i
    first[i] = -1
    i += 1
  capacity = i32[steps+1]
  source = i32[steps*steps]
  parent = i32[12*steps]
  label = i32[12*steps]
  rows = i64[12*steps]
  images = i32[12*steps*count]
  d = steps-1 ## i64
  while d >= 0
    size = widths[d] < 0 ? -widths[d] : widths[d] ## i64
    return false if size < 4 || size > 12
    capacity[d] = capacity[d+1]+2*((size-1) / 2)-1
    i = 0
    while i < d
      source[d*steps+i] = -1
      i += 1
    r = 0 ## i64
    while r < count
      delta = (r%3)*(steps / 3) ## i64
      a = (r >= 3 ? steps-1-d-2*shift : d)+delta ## i64
      flip = (r >= 3) != (r%3 == 1)
      if a >= steps
        a -= steps
        flip = !flip
      elsif a < 0
        a += steps
        flip = !flip
      return false if widths[a] != (flip ? -widths[d] : widths[d]) && r < 3
      return false if r >= 3 && widths[a] != (flip ? widths[d] : -widths[d])
      j = 0 ## i64
      while j < size
        u = d*12+j ## i64
        parent[u] = u
        label[u] = -1
        rows[u] = 1<<d
        images[u*count+r] = a*12+(flip ? size-1-j : j)
        j += 1
      if a < d
        i = 0
        while i < d
          b = ((r >= 3 ? 2*steps-1-i-2*shift : i)+delta)%steps ## i64
          if b < d
            source[d*steps+i] = a > b ? (a<<6)+b : (b<<6)+a
          i += 1
      r += 1
    d -= 1
  # Each log entry either reduces the number of independent slots
  # or introduces a point. Both counts are bounded along a branch.
  trial = i32[12*steps]
  hit = wassat_orbit_search(meta,widths,capacity,order,history,options,contacts,trial,
    i64[steps],source,parent,label,first,rows,i32[12*steps+n+1],images,0,n / 2,n / 2+1,n-1)
  return false unless hit
  # Return to the input's time origin. The prefix which wrapped past
  # the final reversal has its orientations and slot order reversed.
  names = i32[n]
  i = 0
  while i < n
    if shift == 0
      names[i] = i
    else
      names[order[(steps-shift)*n+i]] = n-1-i
    i += 1
  d = 0
  while d < steps
    size = widths[d] < 0 ? -widths[d] : widths[d] ## i64
    row = (d+shift)%steps ## i64
    i = 0
    while i < size
      j = d+shift < steps ? i : size-1-i ## i64
      blocks[row*12+j] = names[trial[12*d+i]]
      i += 1
    d += 1
  true

# The CNF fixes the sides of the initial order. On each side some
# outer columns may also be excluded from an interval of rows. Place
# the points needed in that interval nearest the middle. For two points
# that meet on a line, preserve their order before that meeting.
-> wassat_orbit_relabel(meta, widths, blocks, guards, negative, values) (i64[] i32[] i32[] i32[] i8[] i8[]) bool
  n = meta[0] ## i64
  h = n / 2 ## i64
  steps = meta[1] ## i64
  links = i8[n*n]
  near = i8[n]
  forward = i64[n]
  backward = i64[n]
  mirror = i32[n]
  names = i32[n]
  d = 0 ## i64
  while d < steps
    size = widths[d] < 0 ? -widths[d] : widths[d] ## i64
    i = 0 ## i64
    while i < size
      x = blocks[d*12+i] ## i64
      forward[x] |= 1<<d
      backward[x] |= 1<<(steps-1-d)
      if x != h
        edge = x < h ? 0 : n-1 ## i64
        near[x] = 1 if negative[guards[d*n+edge]] != 0
        j = 0 ## i64
        while j < i
          y = blocks[d*12+j] ## i64
          links[y*n+x] = 1 if x < h
          links[x*n+y] = 1 if y > h
          j += 1
      i += 1
    d += 1
  # Reflection pairs a point's entire membership word with its reverse.
  # For equal words pair nearest with nearest to preserve line order.
  reflected = meta[2] == 6
  if reflected
    x = h-1 ## i64
    while x >= 0
      y = h+1 ## i64
      while y < n && (mirror[y] != 0 || forward[x] != backward[y])
        y += 1
      return false if y == n
      mirror[x] = y+1
      mirror[y] = x+1
      near[x] = 1 if near[y] != 0
      x -= 1
    x = 0
    while x < h
      y = 0
      while y < h
        links[x*n+y] = 1 if links[(mirror[x]-1)*n+mirror[y]-1] != 0
        y += 1
      x += 1
  # Topological order with the inner columns first. Mark prerequisites
  # too, so a required point is never delayed by an unrelated one.
  names[h] = h+1
  side = -1 ## i64
  while side <= 1
    i = h ## i64
    while i > 0
      x = h+side*i ## i64
      if near[x] != 0
        j = 1 ## i64
        while j <= h
          y = h+side*j ## i64
          near[y] = 1 if links[x*n+y] != 0
          j += 1
      i -= 1
    i = 1
    while i <= h
      pick = -1 ## i64
      j = 1 ## i64
      while j <= h
        x = h+side*j ## i64
        if names[x] == 0 && (pick < 0 || near[x] != 0)
          y = 0 ## i64
          while y < n && (links[x*n+y] == 0 || names[y] != 0)
            y += 1
          if y == n
            pick = x
            break if near[x] != 0
        j += 1
      return false if pick < 0
      names[pick] = h+side*i+1
      names[mirror[pick]-1] = h-side*i+1 if reflected
      i += 1
    break if reflected
    side += 2
  d = 0
  while d < steps
    i = 0 ## i64
    while i < n
      y = guards[d*n+names[i]-1] ## i64
      bit = (forward[i] >> d) & 1 ## i64
      return false if bit != 0 && negative[y] != 0
      values[y] = bit == 1 ? 1 : -1
      i += 1
    d += 1
  true

# When the row modes are free we can choose the initial cut anywhere
# in the cycle. Rotate the membership rows, renumber by the permutation
# at that cut and try both orientations against the column exclusions.
-> wassat_orbit_cut(meta, widths, order, blocks, guards, negative, values) (i64[] i32[] i32[] i32[] i32[] i8[] i8[]) bool
  n = meta[0]
  steps = meta[1]
  adjusted = i32[steps]
  moved = i32[12*steps]
  names = i32[n]
  cut = 0
  while cut < steps / 3
    flip = 0
    while flip < 2
      i = 0
      while i < n
        names[order[cut*n+i]] = flip == 0 ? i : n-i-1
        i += 1
      d = 0
      while d < steps
        row = (d+cut)%steps
        reverse = (row < cut) != (flip == 1)
        adjusted[d] = reverse ? -widths[row] : widths[row]
        size = widths[row] < 0 ? -widths[row] : widths[row]
        j = 0
        while j < size
          moved[12*d+j] = names[blocks[12*row+(reverse ? size-1-j : j)]]
          j += 1
        d += 1
      return true if wassat_orbit_relabel(meta,adjusted,moved,guards,negative,values)
      flip += 1
    cut += 1
  false

# A small search over sector shapes when no directions are prescribed.
# Try separated odd crossings, give the widest lines a third of the
# rows, and alternate directions except at two isolated turns. The
# sector repeats twice more with its orientation alternating each time.
# Spend only a short probe on each shape and reuse the large buffers.
-> wassat_orbit_generate(meta, sizes, choices, widths, guards, negative, values) (i64[] i32[] i64 i32[] i32[] i8[] i8[]) bool
  n = meta[0]
  steps = meta[1]
  k = steps / 3
  return false if k < 5 || k > 13 || k%2 == 0 || choices < 3
  odd = 0
  narrow = 13
  middle = 0
  wide = 0
  i = 0
  while i < choices
    x = sizes[i]
    return false if x < 4 || x > 12
    if x%2 == 1
      odd = x
    else
      narrow = x if x < narrow
      if x > wide
        middle = wide
        wide = x
    i += 1
  return false if odd == 0 || middle == 0
  order = i32[(steps+6)*n]
  options = i32[steps*1028*8]
  contacts = i64[steps*1028]
  blocks = i32[12*steps]
  gap = 2
  while gap <= k / 2
    mask = (1<<k)-1
    while mask > 0
      if (mask & (3 | (1<<gap))) == 0 && popcount(mask) == k / 3
        a = 0
        while a < k-2
          b = a+2
          while b < k && b-a < k-1
            return false if clock_ms() >= meta[4]
            sign = 1
            i = 0
            while i < k
              sign = -sign if i != a && i != b
              size = (mask & (1<<i)) != 0 ? wide : middle
              size = odd if i == 0 || i == gap
              size = narrow if i == 1
              widths[i] = sign*size
              widths[i+k] = -sign*size
              widths[i+2*k] = sign*size
              i += 1
            meta[24] = meta[3]+4*steps
            if wassat_orbit_attempt(meta,widths,blocks,order,options,contacts)
              if wassat_orbit_cut(meta,widths,order,blocks,guards,negative,values)
                return true
            b += 1
          a += 1
      mask -= 1
    gap += 1
  false

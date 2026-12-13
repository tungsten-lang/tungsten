# SAT-only search for median crossings. An allowable sequence starts in
# increasing order. Each step draws a block around the median and reverses
# it. A pair may exchange order only once. The final two sides must be
# reversed and the original median must again be in the middle.
use atomic_stop

# A left point can move to the median exactly when its label is smaller
# than every label between it and the median, including the median itself.
# The right side uses record highs instead. Unvisited labels form two
# untouched outer intervals. Introduce them nearest first, avoiding all
# permutations of their initial names. Limit branching on old labels.
-> wassat_order_records(order, mid, direction, visited, records, base) (i32[] i64 i64 i64 i64[] i64) i64
  previous = order[mid] ## i64
  count = 0 ## i64
  i = 1 ## i64
  while i <= visited && count < 9
    v = order[mid+i*direction] ## i64
    if (v-previous)*direction > 0
      previous = v
      records[base+count] = 1<<v
      count += 1
    i += 1
  count

# Enumerate subsets of previously visited points. Fill the remaining
# places from the unused interval abutting this side.
-> wassat_order_choices(records, base, available, size, fresh, right_start, options, start) (i64[] i64 i64 i64 i64 i64 i64[] i64) i64
  last = start ## i64
  bits = (1<<available)-1 ## i64
  while bits >= 0
    add = size-popcount(bits) ## i64
    if add >= 0 && add <= fresh
      mask = ((1<<add)-1) << (right_start > 0 ? right_start : fresh-add) ## i64
      rest = bits ## i64
      while rest != 0
        mask |= records[base+cttz(rest)]
        rest &= rest-1
      options[last] = mask
      last += 1
    bits -= 1
  last

# Copy the points not drawn in their original order. Write the selected
# ones backwards across the middle. Return the number on the wrong side.
-> wassat_order_reverse(order, offset, n, mask, left, right) (i32[] i64 i64 i64 i64 i64) i64
  h = n / 2 ## i64
  out = offset+n ## i64
  pivot = out+h ## i64
  cursor = left == h ? pivot+right+1 : out ## i64
  at = pivot+right ## i64
  wrong = 0 ## i64
  i = offset ## i64
  while i < out
    v = order[i] ## i64
    if (mask & (1<<v)) != 0
      order[at] = v
      wrong += 1 if (at < pivot && v <= h) || (at > pivot && v >= h)
      at -= 1
    else
      order[cursor] = v
      wrong += 1 if (cursor < pivot && v <= h) || (cursor > pivot && v >= h)
      cursor += 1
      cursor = pivot+right+1 if cursor == pivot-left
    i += 1
  wrong

# The search favors sequences with an intersection two steps back,
# frequent intersections four steps back and short runs in one direction.
# These restrictions only guide SAT proposals. The three move counts
# are for blocks of five, six and seven. A block of five or six moves at
# most three misplaced points home, a block of seven at most five.
# meta holds the point count, step count, deadline, nodes and stop flag.
-> wassat_order_search(order, path, records, options, meta, stop, d, lo, hi,
                       a, b, c, misses, run, wrong) (i32[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64 i64 i64) bool
  return wrong == 0 if d == meta[1]
  if (meta[3] & 2047) == 0
    if clock_ms() >= meta[2] || wassat_stop_load(stop) != 0
      meta[4] = 1
      return false
  meta[3] += 1
  maximum = 3*(a+b+c)+2*c ## i64
  return false if wrong > maximum || (d+1 == meta[1] && wrong != maximum)
  n = meta[0] ## i64
  h = n / 2 ## i64
  mid = n*d+h ## i64
  pivot = 1<<order[mid] ## i64
  base = 18*d ## i64
  nl = wassat_order_records(order,mid,-1,h-lo,records,base) ## i64
  nr = wassat_order_records(order,mid,1,hi-h-1,records,base+9) ## i64
  second = d >= 2 ? path[d-2] : -1 ## i64
  fourth = d >= 4 ? path[d-4] : -1 ## i64
  reachable = pivot ## i64
  i = 0 ## i64
  while i < nl
    reachable |= records[base+i]
    i += 1
  i = 0
  while i < nr
    reachable |= records[base+9+i]
    i += 1
  return false if (reachable & second) == 0 || (misses == 0 && (reachable & fourth) == 0)
  start = 1024*d ## i64
  size = d == 0 ? (c > 0 ? 7 : 6) : 5 ## i64
  while size <= 7
    if (size == 5 && a > 0) || (size == 6 && b > 0) || (size == 7 && c > 0)
      more = size / 2+1 ## i64
      less = size-1-more ## i64
      side = 1 ## i64
      while side >= -1
        left = side == 1 ? more : less ## i64
        right = side == 1 ? less : more ## i64
        if run != 2*side && left <= nl+lo && right <= nr+n-hi
          span = side*run > 0 ? run+side : side ## i64
          end_l = wassat_order_choices(records,base,nl,left,lo,0,options,start) ## i64
          end_r = wassat_order_choices(records,base+9,nr,right,n-hi,hi,options,start+512) ## i64
          i = start
          while i < end_l
            x = options[i] | pivot ## i64
            new_lo = lo-popcount(x & ((1<<lo)-1)) ## i64
            j = start+512 ## i64
            while j < end_r
              mask = x | options[j] ## i64
              loss = (mask & fourth) == 0 ? 1 : 0 ## i64
              if (mask & second) != 0 && loss <= misses
                new_hi = hi+popcount(mask >> hi) ## i64
                path[d] = mask
                remain = wassat_order_reverse(order,d*n,n,mask,left,right) ## i64
                if wassat_order_search(order,path,records,options,meta,stop,d+1,new_lo,new_hi,
                    a-(size == 5 ? 1 : 0),b-(size == 6 ? 1 : 0),c-(size == 7 ? 1 : 0),misses-loss,span,remain)
                  return true
                return false if meta[4] != 0
              j += 1
            i += 1
        break if d == 0
        side -= 2
    break if d == 0
    size += 1
  false

-> wassat_order_trial(n, steps, odd, wide, misses, path, meta, stop, deadline) (i64 i64 i64 i64 i64 i64[] i64[] i64[] i64) bool
  return false if n < 7 || n > 61 || n%2 == 0 || steps < 3 || steps > 40
  return false if wide < 0 || wide > odd || odd >= steps || path.size < steps
  meta[0] = n
  meta[1] = steps
  meta[2] = deadline
  meta[3] = 0
  meta[4] = 0
  order = i32[(steps+1)*n]
  i = 0 ## i64
  while i < n
    order[i] = i
    i += 1
  wassat_order_search(order,path,i64[18*steps],i64[1024*steps],meta,stop,0,n / 2,n / 2+1,
    odd-wide,steps-odd,wide,misses,0,n-1)

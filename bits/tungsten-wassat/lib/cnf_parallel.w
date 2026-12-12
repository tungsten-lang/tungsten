# Parallel path for the plain, one-clause-per-line subset of DIMACS.
# Anything else goes to the general scanner, which owns syntax diagnostics.
# Every worker validates its entire byte range in both passes. Its output
# interval is determined by prefix sums of actual counts, never header hints.
#
# Sixteen words per chunk: byte bounds, clause and literal starts, exclusive
# clause and literal ends, the shape census (same slots 6..13 as shape_hdr),
# and a completion flag. Only the coordinator writes the offset sentinel.

-> wassat_plain_header(data, hdr) (u8[] i64[]) i64
  return 0 if data.size < 10 || data[0] != 112 || data[1] != 32 || data[2] != 99
  return 0 if data[3] != 110 || data[4] != 102 || data[5] != 32
  i = 6 ## i64
  k = 0 ## i64
  while k < 2
    first = i ## i64
    x = 0 ## i64
    while i < data.size && data[i] >= 48 && data[i] <= 57
      x = 10*x + data[i] - 48
      return 0 if x > 2000000000
      i += 1
    return 0 if i == first || i == data.size || data[i] != (k == 0 ? 32 : 10)
    hdr[k] = x
    i += 1
    k += 1
  return 0 if hdr[0] > 200000000 || hdr[1] == 0
  i

-> wassat_plain_chunk(data, nv, plan, slot, bits, lits, offs, lens, small, starts) (u8[] i64 i64[] i64 i64 i64[] i64[] i64[] i32[] i32[]) i64
  i = plan[slot] ## i64
  last = plan[slot+1] ## i64
  ci = plan[slot+2] ## i64
  pos = plan[slot+3] ## i64
  cap_c = plan[slot+4] ## i64
  cap_l = plan[slot+5] ## i64
  start = pos ## i64
  while i < last
    c = data[i] ## i64
    if c == 48
      return 0 if i+1 >= last || data[i+1] != 10 || ci >= cap_c
      len = pos-start ## i64
      if bits == 0
        plan[slot+6] = len if len > plan[slot+6]
        plan[slot+7+len] += 1 if len <= 5
        plan[slot+13] = ci+1 if len == 0 && plan[slot+13] == 0
      elsif bits == 32
        starts[ci] = start
      else
        offs[ci] = start
        lens[ci] = len
      ci += 1
      start = pos
      i += 2
    else
      neg = c == 45
      i += 1 if neg
      return 0 if i >= last || data[i] < 49 || data[i] > 57 || pos >= cap_l
      v = data[i]-48 ## i64
      i += 1
      while i < last && data[i] != 32
        d = data[i]-48 ## i64
        return 0 if d < 0 || d > 9 || v > nv
        v = 10*v+d
        i += 1
      return 0 if v > nv || i == last
      if bits == 32
        small[pos] = neg ? -v : v
      elsif bits == 64
        lits[pos] = neg ? -v : v
      pos += 1
      i += 1
  return 0 if pos != start
  if bits == 0
    plan[slot+4] = ci
    plan[slot+5] = pos
  elsif ci != cap_c || pos != cap_l
    return 0
  plan[slot+14] = 1
  0

-> wassat_plain_start(data, nv, plan, slot, bits, lits, offs, lens, small, starts)
  Thread.new -> wassat_plain_chunk(data,nv,plan,slot,bits,lits,offs,lens,small,starts)

-> wassat_plain_pass(data, nv, plan, bits, lits, offs, lens, small, starts)
  workers = []
  slot = 0
  while slot < plan.size
    plan[slot+14] = 0
    workers.push(wassat_plain_start(data,nv,plan,slot,bits,lits,offs,lens,small,starts))
    slot += 16
  workers.each -> (worker) worker.join
  slot = 0
  while slot < plan.size
    return false unless plan[slot+14] == 1
    slot += 16
  true

-> wassat_plain_plan(data, count, hdr)
  start = wassat_plain_header(data,hdr)
  return nil if start == 0 || count < 2 || count > data.size
  plan = i64[16*count]
  i = 0
  while i < count
    pos = data.size*(i+1) / count
    # Avoid spending a pass searching for a newline in a single huge row.
    limit = pos+1048576
    while pos < data.size && data[pos-1] != 10
      pos += 1
      return nil if pos == limit
    return nil if pos <= start
    plan[i*16] = start
    plan[i*16+1] = pos
    plan[i*16+4] = hdr[1]
    plan[i*16+5] = data.size
    start = pos
    i += 1
  return nil unless wassat_plain_pass(data,hdr[0],plan,0,i64[0],i64[0],i64[0],i32[0],i32[0])
  slot = 0
  while slot < plan.size
    plan[slot+2] = hdr[2]
    plan[slot+3] = hdr[3]
    if hdr[13] == 0 && plan[slot+13] > 0
      hdr[13] = hdr[2]+plan[slot+13]
    hdr[2] += plan[slot+4]
    hdr[3] += plan[slot+5]
    plan[slot+4] = hdr[2]
    plan[slot+5] = hdr[3]
    hdr[6] = plan[slot+6] if plan[slot+6] > hdr[6]
    j = 7
    while j <= 12
      hdr[j] += plan[slot+j]
      j += 1
    slot += 16
  return nil if hdr[1] != hdr[2]
  plan

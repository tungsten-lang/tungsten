# Estimate the spacing between copies of a circuit from small clauses
# with the same signs and relative variable numbers. A collision can
# nominate a poor stride. No match here licenses a clause addition.
-> wassat_shift_stride(lits,offs,lens,nc,nv) (i64[] i64[] i64[] i64 i64) i64
  cap = 256
  while cap < nv
    cap = cap << 1
  last = i32[cap]
  count = i32[nv+1]
  best = 0
  votes = 0
  ci = 0
  while ci < nc
    n = lens[ci] ## i64
    if n >= 3 && n <= 6
      p = offs[ci] ## i64
      a = lits[p] ## i64
      v = a.abs
      h = a < 0 ? 1 : 2
      j = 1
      while j < n
        x = lits[p+j] ## i64
        h = ((h*1000003) ^ ((x.abs-v)*2 + (x < 0 ? 1 : 0))) & 2147483647
        j += 1
      h = (h ^ (h >> 15)) & (cap-1)
      prev = last[h] ## i64
      last[h] = v
      d = (v-prev).abs
      if prev > 0 && d >= 16 && d <= nv / 4
        votes += 1
        count[d] += 1
        best = d if count[d] > count[best]
    ci += 1
  best = 0 if count[best] < 32 || count[best]*8 < votes
  z = ccall("w_value_free_w",count)
  z = ccall("w_value_free_w",last)
  best

# Translate in the original numbering. Names lost to elimination have
# no image and make a candidate ineligible.
-> wassat_shift_map(names,nv,stride) (i32[] i64 i64) i32[]
  ids = i32[names.size]
  step = i32[2*nv+2]
  v = 1
  while v <= nv
    ids[names[v]] = v
    v += 1
  v = 1
  while v <= nv
    src = names[v] ## i64
    step[2*v] = ids[src-stride] if src > stride
    step[2*v+1] = ids[src+stride] if src+stride < names.size
    v += 1
  z = ccall("w_value_free_w",ids)
  step

-> wassat_shift_translate(src,p,n,step,dir,dest) (i32[] i64 i64 i32[] i64 i64[]) bool
  j = 0
  while j < n
    x = src[p+j] ## i64
    y = step[2*x.abs+dir] ## i64
    return false if y == 0
    dest[j] = x > 0 ? y : 0-y
    j += 1
  true

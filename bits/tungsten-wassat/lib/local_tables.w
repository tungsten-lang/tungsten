# Recover small gates even when clause, literal and variable order have
# all been shuffled. For a proposed output and up to three earlier wires,
# collect the rows on which an original clause forces each polarity. A
# total disjoint cover is a functional definition. All other constraints
# stay in the final check, including those involving a chosen input.
use small_circuit

-> wassat_local_table(lits,offs,lens,occ,start,finish,v,a,b,c) (i64[] i64[] i64[] i32[] i64 i64 i64 i64 i64 i64) i64
  ones = 0
  zeros = 0
  i = start
  while i < finish
    ci = occ[i]
    p = offs[ci]
    end_pos = p+lens[ci]
    rows = 255
    positive = false
    while p < end_pos
      x = lits[p]
      w = x < 0 ? 0-x : x
      if w == v
        positive = x > 0
      else
        if w != a && w != b && w != c
          rows = 0
          break
        mask = w == a ? 170 : (w == b ? 204 : 240)
        rows &= x > 0 ? 255 ^ mask : mask
      p += 1
    if positive
      ones |= rows
    else
      zeros |= rows
    i += 1
  (ones ^ zeros) == 255 ? ones : -1

# Expand the two cofactors and their selector into the two-input word
# operations of small_circuit. The four scratch wires are reused per gate.
-> wassat_local_define(lits,offs,lens,occ,start,finish,v,known,args,program,ng,tmp) (i64[] i64[] i64[] i32[] i64 i64 i64 i8[] i32[] i64[] i64 i64) i64
  n = 0
  i = start
  while i < finish
    ci = occ[i]
    p = offs[ci]
    end_pos = p+lens[ci]
    while p < end_pos
      w = lits[p]
      w = 0-w if w < 0
      if known[w] != 0
        j = 0
        while j < n && args[j] != w
          j += 1
        if j == n
          return ng if n == args.size
          args[n] = w
          n += 1
      p += 1
    i += 1
  return ng if n == 0
  while n < 3
    args[n] = 0
    n += 1
  i = 0
  while i < n-2
    j = i+1
    while j < n-1
      k = j+1
      while k < n
        a = args[i]; b = args[j]; c = args[k]
        tt = wassat_local_table(lits,offs,lens,occ,start,finish,v,a,b,c)
        if tt >= 0
          p = 4*ng
          program[p] = v; program[p+1] = a; program[p+2] = b; program[p+3] = tt & 15
          return ng+1 if (tt & 15) == (tt >> 4)
          program[p] = tmp
          program[p+4] = tmp+1; program[p+5] = a; program[p+6] = b; program[p+7] = tt >> 4
          program[p+8] = tmp+2; program[p+9] = tmp; program[p+10] = c; program[p+11] = 2
          program[p+12] = tmp+3; program[p+13] = tmp+1; program[p+14] = c; program[p+15] = 8
          program[p+16] = v; program[p+17] = tmp+2; program[p+18] = tmp+3; program[p+19] = 14
          return ng+5
        k += 1
      j += 1
    i += 1
  ng

-> wassat_local_tables(formula,deadline,meta,sources = nil)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return false if nv < 4 || nv > 256 || nc < nv || nc > 4096
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  head = i32[nv+2]
  occ = i32[4*nc]
  rank = i32[nv+1]
  assertions = i64[nc]
  last = i32[nv+1]
  i = 0
  while i < nc
    n = lens[i]
    return false if n < 2 || n > 4
    assertions[i] = i
    j = 0
    while j < n
      v = lits[offs[i]+j].abs
      return false if v < 1 || v > nv || last[v] == i+1
      last[v] = i+1
      head[v] += 1
      # Prefer variables shared by many wide constraints when stuck.
      rank[v] += n == 4 ? 4*nc+1 : 1
      j += 1
    i += 1
  v = 1
  while v <= nv+1
    head[v] += head[v-1]
    v += 1
  i = 0
  while i < nc
    j = 0
    while j < lens[i]
      v = lits[offs[i]+j].abs
      head[v] -= 1
      occ[head[v]] = i
      j += 1
    i += 1
  known = i8[nv+1]
  plan_deadline = clock_ms()+1500
  args = i32[64]
  inputs = i64[24]
  program = i64[20*nv]
  np = 0
  ng = 0
  left = nv
  while left > 0
    best = 0
    prev = left
    v = 1
    while v <= nv
      if known[v] == 0
        return false if clock_ms() >= deadline || clock_ms() >= plan_deadline
        next_ng = wassat_local_define(lits,offs,lens,occ,head[v],head[v+1],v,known,args,program,ng,nv+1)
        if next_ng != ng
          ng = next_ng
          known[v] = 1
          left -= 1
        elsif best == 0 || rank[v] > rank[best]
          best = v
      v += 1
    if left == prev
      return false if np == inputs.size
      inputs[np] = best
      np += 1
      known[best] = 1
      left -= 1
  meta[1] = np; meta[2] = ng; meta[3] = nc
  meta[5] = np <= 6 ? 1 : 1 << (np-6)
  if sources != nil
    np.times -> (i) sources.push(inputs[i])
  wassat_small_circuit_eval(lits,offs,lens,program,inputs,assertions,meta,i64[nv+5],i64[4],deadline) == 1

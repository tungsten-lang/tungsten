# Input-derived candidate generation and checked model completion.

-> wassat_xorshift32(rng) (i64[]) i64
  x = rng[0] ## i64
  x ^= (x << 13) & 4294967295
  x ^= x >> 17
  x ^= (x << 5) & 4294967295
  rng[0] = x
  x

# Every all-positive clause needs at least one true variable. Greedily
# cover these rows with a sparse seed for the negative dive. A row owns
# one bit, so repeated literals cannot inflate a variable's coverage.
# This is a heuristic only. A conflict or an exhausted cap is a miss.
-> wassat_positive_cover(lits, offs, lens, ncl, nv) (i64[] i64[] i64[] i64 i64)
  rows = i64[nv + 1]
  left = 0 ## i64
  count = 0
  ci = 0
  while ci < ncl
    off = offs[ci]
    n = lens[ci]
    return [] if n == 0
    j = 0
    while j < n && lits[off + j] > 0
      j += 1
    if j == n
      return [] if count == 63
      bit = 1 << count
      left = left | bit
      count += 1
      j = 0
      while j < n
        v = lits[off + j]
        rows[v] = rows[v] | bit
        j += 1
    ci += 1
  seed = []
  while left != 0
    return [] if seed.size == 32
    best = 0
    score = 0
    v = 1
    while v <= nv
      hits = ccall_nobox("__w_bit_ctpop_u64", rows[v] & left) ## i64
      if hits > score
        best = v
        score = hits
      v += 1
    return [] if best == 0
    seed.push(best)
    left = left ^ (left & rows[best])
  seed

-> wassat_backdoor_search(formula, result)
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  return result if nv > 40000 || ncl > 300000 || formula["flat_nlits"] > 2000000
  seed = wassat_positive_cover(
    formula["flat_lits"], formula["flat_offs"], formula["flat_lens"], ncl, nv
  )
  return result if seed.empty?
  wassat_pos_backdoor_finish(formula, result, seed, 0, 2000000)

-> wassat_pos_backdoor_finish(formula, result, trues, neg_cap, watch_limit = 0)
  fla = formula["flat_lits"] ## i64[]
  fcs = formula["flat_offs"] ## i64[]
  fcl = formula["flat_lens"] ## i64[]
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  nlits = formula.has_key?("flat_nlits") ? formula["flat_nlits"] : fla.size
  slits = i64[nlits]
  i = 0
  while i < nlits
    slits[i] = fla[i]
    i += 1
  sign = i8[nv + 1]
  trail = i32[nv + 2]
  whead = i32[2 * nv + 4]
  wnext = i32[2 * ncl]
  st = i64[16]
  st[14] = watch_limit
  rc = wassat_flat_lucky_init(slits, fcs, fcl, whead, wnext, sign, trail, st, ncl, nv)
  return result if rc != 0
  tsize = st[1]
  if neg_cap > 0
    target = i8[neg_cap + 1]
    v = 1
    while v <= neg_cap
      target[v] = -1
      v += 1
    ti = 0
    while ti < trues.size
      tv = trues[ti]
      target[tv] = 1
      ti += 1
    v = 1
    while v <= neg_cap
      want = target[v]
      sv = sign[v]
      if sv == 0
        sign[v] = want
        trail[tsize] = want > 0 ? v : 0 - v
        tsize += 1
      elsif sv != want
        return result
      v += 1
  else
    ti = 0
    while ti < trues.size
      tv = trues[ti]
      sv = sign[tv]
      if sv == 0
        sign[tv] = 1
        trail[tsize] = tv
        tsize += 1
      elsif sv < 0
        return result
      ti += 1
  st[1] = tsize
  rc = wassat_flat_lucky_prop(slits, fcs, fcl, whead, wnext, sign, trail, st)
  return result if rc < 0
  st[2] = st[1]
  rc = wassat_flat_lucky_dive(slits, fcs, fcl, whead, wnext, sign, trail, st, nv, 0 - 1, 0)
  return result if rc != 1
  model = i64[nv]
  v = 1
  while v <= nv
    model[v - 1] = sign[v] >= 0 ? v : 0 - v
    v += 1
  return result unless wassat_model_satisfies?(formula, model)
  result["recognized"] = true
  result["bits"] = trues.size
  result["samples"] = nv
  result["trials"] = 1
  result["status"] = 1
  result["model"] = model
  result

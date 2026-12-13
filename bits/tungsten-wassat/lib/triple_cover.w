# SAT-only exact cover proposal. Each literal can cover three rows, as
# in Latin square completion (cell, row-symbol and column-symbol). The
# binary exclusions are counted here and checked by the final replay.
use model_proposal
use xorshift

-> wassat_triple_rows(lits, offs, lens, nc, rows, hits, phase) (i64[] i64[] i64[] i64 i32[] i32[] i8[]) i64
  degree = i8[phase.size]
  count = 0 ## i64
  expected = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    return 0 if n < 2 || n > 64
    if n > 2
      return 0 if count >= rows.size
      rows[count] = ci
      expected += 1+n*(n-1) / 2
      return 0 if expected > nc
      j = offs[ci] ## i64
      while j < offs[ci]+n
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        d = degree[v] ## i64
        return 0 if d == 3 || phase[v]*x < 0
        return 0 if d > 0 && hits[3*v+d-1] == count
        hits[3*v+d] = count
        phase[v] = x < 0 ? -1 : 1
        degree[v] += 1
        j += 1
      count += 1
    ci += 1
  return 0 if count%3 != 0 || expected != nc
  v = 1 ## i64
  while v < phase.size
    return 0 if degree[v] != 3
    v += 1
  count

# Maintain a partial packing. A move covers one open row and displaces
# at most two other triples. Near completion, compare moves across a
# sample of open rows. Break ties uniformly and discourage immediate
# reversals unless the move fits without displacing anything.
-> wassat_triple_walk(lits, offs, lens, rows, hits, owner, rng, deadline) (i64[] i64[] i64[] i32[] i32[] i32[] i64[] i64) i64
  count = owner.size ## i64
  open = i32[count]
  index = i32[count]
  tabu = i32[hits.size / 3]
  i = 0 ## i64
  while i < count
    owner[i] = 0
    open[i] = i
    index[i] = i
    i += 1
  step = 0 ## i64
  while count > 0 && step < 512+32*owner.size
    return 0 if (step & 255) == 0 && clock_ms() >= deadline
    step += 1
    start = wassat_xorshift32(rng)%count ## i64
    sample = count > 96 ? 1 : (count < 8 ? count : 8) ## i64
    best = 4 ## i64
    choice = 0 ## i64
    ties = 0 ## i64
    i = 0
    while i < sample && best > 0
      ci = rows[open[(start+i)%count]] ## i64
      j = offs[ci] ## i64
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        score = 0 ## i64
        k = 3*v ## i64
        while k < 3*v+3
          score += 1 if owner[hits[k]] != 0
          k += 1
        score = 3 if score > 0 && tabu[v] > step
        if score <= best
          ties = 0 if score < best
          best = score
          ties += 1
          choice = v if wassat_xorshift32(rng)%ties == 0
        j += 1
      i += 1

    # Removing a triple returns its three rows to the open set. Swap
    # each newly covered row with the tail for constant-time deletion.
    i = 3*choice
    while i < 3*choice+3
      old = owner[hits[i]] ## i64
      if old != 0
        tabu[old] = step+1+wassat_xorshift32(rng)%3
        j = 3*old
        while j < 3*old+3
          row = hits[j] ## i64
          owner[row] = 0
          open[count] = row
          index[row] = count
          count += 1
          j += 1
      i += 1
    i = 3*choice
    while i < 3*choice+3
      row = hits[i]
      owner[row] = choice
      count -= 1
      last = open[count] ## i64
      open[index[row]] = last
      index[last] = index[row]
      i += 1
  count == 0 ? step : 0

-> wassat_triple_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 3 || nv > 150000 || nc < 3*nv || nc > 4000000
  return nil if formula["flat_lits_bits"] == 32 || clock_ms() >= deadline
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  rows = i32[nv]
  hits = i32[3*(nv+1)]
  phase = i8[nv+1]
  count = wassat_triple_rows(lits,offs,lens,nc,rows,hits,phase)
  return nil if count == 0
  owner = i32[count]
  rng = i64[1]
  rng[0] = 1
  trial = 0
  while trial < 3 && clock_ms() < deadline
    trial += 1
    steps = wassat_triple_walk(lits,offs,lens,rows,hits,owner,rng,deadline)
    if steps > 0
      v = 1
      while v <= nv
        phase[v] = -phase[v] if owner[hits[3*v]] != v
        v += 1
      model = wassat_proposal_complete(formula,phase,deadline)
      return nil if model == nil
      return {"lane": "triple_cover", "model": model, "meta": [count,trial,steps]}
  nil

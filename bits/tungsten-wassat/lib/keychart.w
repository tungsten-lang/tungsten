# A model-only heuristic for a four-depth key/lock incidence encoding.
# Infer domains and OR supports from input clauses, then walk the smaller
# finite-domain problem and repair near models under key-level assumptions.
# Recognition is deliberately only a heuristic: additional input constraints
# are allowed. Every candidate is checked against ALL original clauses. This
# lane never publishes UNSAT, including after an empty failed-assumption core.
#
# Two regimes share the same input-derived incidence decoder:
#   1. Dense/compact systems (nk <= 64, nl <= 64, nv <= 50000): incremental
#      multi-restart pin-depth local search with CDCL assumption repair.
#   2. Large sparse systems (nk <= 1024, nl <= 1024, nv <= 5000000): model-only
#      32-bit bitmask whole-key weighted tabu search with zero CDCL memory.

use atomic_stop

# Bounds cap both recognition memory and one complete move scan. No filename,
# digest, expected verdict, or stored assignment participates in recognition.
-> wassat_keychart_detect(lits, offs, lens, nv, nc, meta, allowed, defs, wkey, wlock, limit) (i64[] i64[] i64[] i64 i64 i64[] i8[] i64[] i32[] i32[] i64) i64
  primary = 0 ## i64
  ci = 0 ## i64
  while ci < nc && lens[ci] == 4
    j = 0 ## i64
    good = 1 ## i64
    while j < 4
      if lits[offs[ci] + j] != primary + j + 1
        good = 0
      j += 1
    break if good == 0
    primary += 4
    ci += 1
  return 0 if primary < 8 || primary > 64 * limit || primary > nv
  stride = 0 ## i64
  ndefs = 0 ## i64
  ci = 0
  while ci < nc
    n = lens[ci] ## i64
    o = offs[ci] ## i64
    if n > 2 && lits[o] < 0
      v = 0 - lits[o] ## i64
      good = 0 ## i64
      if v > primary && v <= nv
        good = 1
      j = 1 ## i64
      while j < n && good == 1
        x = lits[o + j] ## i64
        if x < 1 || x > primary
          good = 0
        if j > 1 && x <= lits[o + j - 1]
          good = 0
        j += 1
      if good == 1
        return 0 if defs[v] != 0
        defs[v] = ci + 1
        ndefs += 1
        j = 2
        while j < n
          a = stride ## i64
          b = lits[o + j] - lits[o + j - 1] ## i64
          while b != 0
            t = a % b ## i64
            a = b
            b = t
          stride = a
          j += 1
    ci += 1
  return 0 if stride < 8 || stride > 64 || stride % 4 != 0
  return 0 if primary % stride != 0 || ndefs == 0 || ndefs % stride != 0
  nk = primary / stride ## i64
  nl = ndefs / stride ## i64
  return 0 if nk < 2 || nk > limit || nl > limit || primary + ndefs > nv
  base = primary + ndefs ## i64
  l = 0 ## i64
  while l < nl
    v = primary + l * stride + 1 ## i64
    return 0 if defs[v] == 0
    ci = defs[v] - 1
    j = 1
    while j < lens[ci]
      x = lits[offs[ci] + j] - 1 ## i64
      return 0 if x % stride != 0
      allowed[l * nk + x / stride] = 1
      j += 1
    d = 0 ## i64
    while d < stride
      return 0 if defs[v + d] == 0
      ci = defs[v + d] - 1
      j = 1
      k = 0 ## i64
      while k < nk
        if allowed[l * nk + k] == 1
          return 0 if j >= lens[ci]
          return 0 if lits[offs[ci] + j] != k * stride + d + 1
          j += 1
        k += 1
      return 0 if j != lens[ci]
      d += 1
    l += 1
  # Witness implications provide phases for auxiliary variables. Ambiguous
  # or incomplete pairs are rejected; all remaining variables default false.
  ci = 0
  while ci < nc
    if lens[ci] == 2
      a = lits[offs[ci]] ## i64
      b = lits[offs[ci] + 1] ## i64
      if a < 0 - base
        v = 0 - a ## i64
        return 0 if v > nv
        if b > 0 && b <= primary
          return 0 if wkey[v] != 0
          wkey[v] = b
        elsif b < 0 - primary && b >= 0 - base
          return 0 if wlock[v] != 0
          wlock[v] = 0 - b
    ci += 1
  witnesses = 0 ## i64
  v = base + 1 ## i64
  while v <= nv
    if wkey[v] != 0 || wlock[v] != 0
      return 0 if wkey[v] == 0 || wlock[v] == 0
      a = wkey[v] - 1 ## i64
      b = wlock[v] - primary - 1 ## i64
      return 0 if a % stride != b % stride
      return 0 if allowed[(b / stride) * nk + a / stride] != 0
      witnesses += 1
    v += 1
  return 0 if witnesses == 0
  meta[0] = nk
  meta[1] = nl
  meta[2] = stride / 4
  meta[3] = primary
  meta[4] = base
  1

-> wassat_keychart_plan(formula, whole_keys = false)
  return nil if formula == nil || formula["flat_lits"] == nil
  nv = formula["nvars"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  nc = formula["flat_ncl"]
  return nil if nv < 16 || nc < 2 || nc > lens.size
  # The stand-alone word walk can use larger charts. Keep the original
  # bounds on the portfolio worker, which also allocates a CDCL arena.
  if whole_keys
    return nil if nv > 3000000 || nc > 6000000
  else
    return nil if nv > 50000 || nc > 100000
  return nil if lens[0] != 4
  return nil if lits[offs[0]] != 1 || lits[offs[0] + 1] != 2 || lits[offs[0] + 2] != 3 || lits[offs[0] + 3] != 4
  meta = i64[5]
  limit = whole_keys ? 384 : 64
  allowed = i8[limit*limit]
  defs = i64[nv + 1]
  wkey = i32[nv + 1]
  wlock = i32[nv + 1]
  return nil if wassat_keychart_detect(lits, offs, lens, nv, nc, meta, allowed, defs, wkey, wlock, limit) == 0
  nk = meta[0]
  nl = meta[1]
  np = meta[2]
  { "meta": meta, "allowed": allowed, "wkey": wkey, "wlock": wlock,
    "value": i64[nk * np], "best_value": i64[nk * np], "count": i64[nl * np * 4],
    "other": i64[nl * nk * np], "dist": i64[nl * nk],
    "weight": i64[nl * nk], "gain": i64[nl * np * 8], "state": i64[19], "mutable": i8[nk],
    "phases": i64[nv], "sign": i64[nv + 1],
    "assumptions": i64[nk * np] }

-> wassat_keychart_rebuild(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, nd) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64) i64
  i = 0 ## i64
  total_lpd = nl * np * nd ## i64
  while i < total_lpd
    count[i] = 0
    gain[i * 2] = 0
    gain[i * 2 + 1] = 0
    i += 1
  l = 0 ## i64
  while l < nl
    k = 0 ## i64
    while k < nk
      if allowed[l * nk + k] == 1
        p = 0 ## i64
        while p < np
          at = (l * np + p) * nd + value[k * np + p] ## i64
          count[at] += 1
          p += 1
      k += 1
    l += 1
  bad = 0 ## i64
  score = 0 ## i64
  l = 0
  while l < nl
    k = 0
    while k < nk
      pair = l * nk + k ## i64
      if allowed[pair] == 0
        low = nk + 1 ## i64
        second = nk + 1 ## i64
        ties = 0 ## i64
        p = 0 ## i64
        while p < np
          n = count[(l * np + p) * nd + value[k * np + p]] ## i64
          if n < low
            second = low
            low = n
            ties = 1
          elsif n == low
            ties += 1
          elsif n < second
            second = n
          p += 1
        dist[pair] = low
        if low > 0
          bad += 1
        w = weight[pair] ## i64
        score += low * w
        p = 0
        while p < np
          d = value[k * np + p] ## i64
          n = count[(l * np + p) * nd + d] ## i64
          m = low ## i64
          if n == low && ties == 1
            m = second
          other[pair * np + p] = m
          # Exact effect on this forbidden key of removing/adding one
          # authorized key from its current depth bucket. Different buckets
          # are disjoint, so a move's two effects add without approximation.
          at = ((l * np + p) * nd + d) * 2 ## i64
          if n <= m
            gain[at] -= w
          if n < m
            gain[at + 1] += w
          p += 1
      k += 1
    l += 1
  st[2] = bad
  st[3] = score
  if bad < st[4]
    st[4] = bad
  bad

# Exact incremental update for changing `value[bk * np + bp]` from `old_d` to `bc`.
# Maintains `count`, `dist`, `other`, `gain`, `st[2]` (bad), `st[3]` (score),
# and `st[4]` (best_bad) identically to a full `wassat_keychart_rebuild`, while
# touching only lock-key pairs whose bucket count or depth actually changed.
-> wassat_keychart_apply_move(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, nd, bk, bp, old_d, bc) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64 i64) i64
  value[bk * np + bp] = bc
  bad = st[2] ## i64
  score = st[3] ## i64
  l = 0 ## i64
  while l < nl
    pair_bk = l * nk + bk ## i64
    if allowed[pair_bk] == 0
      w = weight[pair_bk] ## i64
      old_low = dist[pair_bk] ## i64
      if old_low > 0
        bad -= 1
      score -= old_low * w
      p = 0 ## i64
      while p < np
        d = value[bk * np + p] ## i64
        if p == bp
          d = old_d
        n = count[(l * np + p) * nd + d] ## i64
        m = other[pair_bk * np + p] ## i64
        at = ((l * np + p) * nd + d) * 2 ## i64
        if n <= m
          gain[at] += w
        if n < m
          gain[at + 1] -= w
        p += 1
      low = nk + 1 ## i64
      second = nk + 1 ## i64
      ties = 0 ## i64
      p = 0
      while p < np
        n = count[(l * np + p) * nd + value[bk * np + p]] ## i64
        if n < low
          second = low
          low = n
          ties = 1
        elsif n == low
          ties += 1
        elsif n < second
          second = n
        p += 1
      dist[pair_bk] = low
      if low > 0
        bad += 1
      score += low * w
      p = 0
      while p < np
        d = value[bk * np + p] ## i64
        n = count[(l * np + p) * nd + d] ## i64
        m = low ## i64
        if n == low && ties == 1
          m = second
        other[pair_bk * np + p] = m
        at = ((l * np + p) * nd + d) * 2 ## i64
        if n <= m
          gain[at] -= w
        if n < m
          gain[at + 1] += w
        p += 1
    else
      base_lp = (l * np + bp) * nd ## i64
      old_n_old = count[base_lp + old_d] ## i64
      old_n_new = count[base_lp + bc] ## i64
      count[base_lp + old_d] = old_n_old - 1
      count[base_lp + bc] = old_n_new + 1
      k = 0 ## i64
      while k < nk
        pair = l * nk + k ## i64
        if allowed[pair] == 0
          kv = value[k * np + bp] ## i64
          if kv == old_d || kv == bc
            w = weight[pair] ## i64
            old_low = dist[pair] ## i64
            if old_low > 0
              bad -= 1
            score -= old_low * w
            p = 0 ## i64
            while p < np
              d = value[k * np + p] ## i64
              n = count[(l * np + p) * nd + d] ## i64
              if p == bp
                if d == old_d
                  n = old_n_old
                else
                  n = old_n_new
              m = other[pair * np + p] ## i64
              at = ((l * np + p) * nd + d) * 2 ## i64
              if n <= m
                gain[at] += w
              if n < m
                gain[at + 1] -= w
              p += 1
            low = nk + 1 ## i64
            second = nk + 1 ## i64
            ties = 0 ## i64
            p = 0
            while p < np
              n = count[(l * np + p) * nd + value[k * np + p]] ## i64
              if n < low
                second = low
                low = n
                ties = 1
              elsif n == low
                ties += 1
              elsif n < second
                second = n
              p += 1
            dist[pair] = low
            if low > 0
              bad += 1
            score += low * w
            p = 0
            while p < np
              d = value[k * np + p] ## i64
              n = count[(l * np + p) * nd + d] ## i64
              m = low ## i64
              if n == low && ties == 1
                m = second
              other[pair * np + p] = m
              at = ((l * np + p) * nd + d) * 2 ## i64
              if n <= m
                gain[at] -= w
              if n < m
                gain[at + 1] += w
              p += 1
        k += 1
    l += 1
  st[2] = bad
  st[3] = score
  if bad < st[4]
    st[4] = bad
  bad

-> wassat_keychart_delta(allowed, value, count, other, dist, weight, gain, nk, nl, np, nd, key, pos, cand) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64) i64
  old = value[key * np + pos] ## i64
  delta = 0 ## i64
  l = 0 ## i64
  while l < nl
    pair = l * nk + key ## i64
    base = (l * np + pos) * nd ## i64
    if allowed[pair] == 0
      cost = count[base + cand] ## i64
      rest = other[pair * np + pos] ## i64
      if rest < cost
        cost = rest
      delta += weight[pair] * (cost - dist[pair])
    else
      delta += gain[(base + old) * 2] + gain[(base + cand) * 2 + 1]
    l += 1
  delta

-> wassat_keychart_copy_values(src, dst, n) (i64[] i64[] i64)
  i = 0 ## i64
  while i < n
    dst[i] = src[i]
    i += 1
  0

# Core incremental walk kernel. When `save_best == 1`, snapshots `value` into
# `best_value` whenever `st[2]` improves below `best_bad_box[0]`.
-> wassat_keychart_walk_core(allowed, value, best_value, count, other, dist, weight, gain, st, nk, nl, np, nd, jump, steps, stop, save_best, best_bad_box) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64[] i64 i64[]) i64
  seed = st[0] ## i64
  stride_lpd = np * nd ## i64
  nk_np = nk * np ## i64
  iter = 0 ## i64
  while iter < steps && st[2] > st[8]
    if (iter & 15) == 0 && wassat_stop_load(stop) != 0
      st[9] = 1
      break
    best = 0 ## i64
    ties = 0 ## i64
    bk = 0 ## i64
    bp = 0 ## i64
    bc = 0 ## i64
    k = 0 ## i64
    while k < nk
      kp = k * np ## i64
      p = 0 ## i64
      while p < np
        old = value[kp + p] ## i64
        lo = 0 ## i64
        hi = nd - 1 ## i64
        if p > 0
          pv = value[kp + p - 1] ## i64
          a = pv - jump ## i64
          b = pv + jump ## i64
          if a > lo
            lo = a
          if b < hi
            hi = b
        if p + 1 < np
          nv_ = value[kp + p + 1] ## i64
          a = nv_ - jump ## i64
          b = nv_ + jump ## i64
          if a > lo
            lo = a
          if b < hi
            hi = b
        base_p = p * nd ## i64
        d = lo ## i64
        while d <= hi
          if d != old
            delta = 0 ## i64
            l = 0 ## i64
            pair = k ## i64
            base_l = base_p ## i64
            other_idx = kp + p ## i64
            while l < nl
              if allowed[pair] == 0
                cost = count[base_l + d] ## i64
                rest = other[other_idx] ## i64
                if rest < cost
                  cost = rest
                delta += weight[pair] * (cost - dist[pair])
              else
                delta += gain[(base_l + old) * 2] + gain[(base_l + d) * 2 + 1]
              pair += nk
              base_l += stride_lpd
              other_idx += nk_np
              l += 1
            st[5] += 1
            if ties == 0 || delta < best
              best = delta
              ties = 1
              bk = k
              bp = p
              bc = d
            elsif delta == best
              ties += 1
              seed = (seed * 1103515245 + 12345) & 2147483647
              if (seed >> 8) % ties == 0
                bk = k
                bp = p
                bc = d
          d += 1
        p += 1
      k += 1
    if best >= 0
      l = 0 ## i64
      while l < nl
        k = 0 ## i64
        while k < nk
          pair = l * nk + k ## i64
          if allowed[pair] == 0 && dist[pair] > 0
            weight[pair] += 1
            st[3] += dist[pair]
            p = 0 ## i64
            while p < np
              d = value[k * np + p] ## i64
              n = count[(l * np + p) * nd + d] ## i64
              m = other[pair * np + p] ## i64
              at = ((l * np + p) * nd + d) * 2 ## i64
              if n <= m
                gain[at] -= 1
              if n < m
                gain[at + 1] += 1
              p += 1
          k += 1
        l += 1
      st[7] += 1
    seed = (seed * 1103515245 + 12345) & 2147483647
    if best > 0 || (seed >> 8) % 100 < 3
      tries = 0 ## i64
      done = 0 ## i64
      while tries < 100 && done == 0
        seed = (seed * 1103515245 + 12345) & 2147483647
        k = (seed >> 8) % nk
        seed = (seed * 1103515245 + 12345) & 2147483647
        p = (seed >> 8) % np
        seed = (seed * 1103515245 + 12345) & 2147483647
        d = (seed >> 8) % nd
        if d != value[k * np + p]
          valid = 1 ## i64
          if p > 0
            diff = d - value[k * np + p - 1] ## i64
            if diff < 0
              diff = 0 - diff
            if diff > jump
              valid = 0
          if valid == 1 && p + 1 < np
            diff = d - value[k * np + p + 1] ## i64
            if diff < 0
              diff = 0 - diff
            if diff > jump
              valid = 0
          if valid == 1
            bk = k
            bp = p
            bc = d
            done = 1
        tries += 1
    old_d = value[bk * np + bp] ## i64
    st[1] += 1
    st[6] += 1
    nbad = wassat_keychart_apply_move(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, nd, bk, bp, old_d, bc)
    if save_best == 1 && nbad < best_bad_box[0]
      best_bad_box[0] = nbad
      z = wassat_keychart_copy_values(value, best_value, nk * np)
      st[16] += 1
    iter += 1
  st[0] = seed
  st[2]

-> wassat_keychart_walk(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, nd, jump, steps, stop) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64[]) i64
  dummy_best = i64[1]
  dummy_box = i64[1]
  wassat_keychart_walk_core(allowed, value, dummy_best, count, other, dist, weight, gain, st, nk, nl, np, nd, jump, steps, stop, 0, dummy_box)

# All scratch belongs to this plan and is reused across the walk and queries.
# state: RNG, moves, bad pairs, score, best bad, move evaluations, rebuilds,
# weight bumps, target bad, cancelled, repair rounds, repair conflicts,
# relaxed keys, local-search ms, repair ms, verified result, snapshots,
# repair stop (1 refuted, 2 non-resumable miss), refinement attempts.
-> wassat_keychart_seed_with(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, init_seed) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64)
  seed = init_seed ## i64
  i = 0 ## i64
  while i < nk * nl
    weight[i] = 1
    i += 1
  k = 0 ## i64
  while k < nk
    p = 0 ## i64
    while p < np
      lo = 0 ## i64
      hi = 3 ## i64
      if p > 0
        lo = value[k * np + p - 1] - 1
        hi = value[k * np + p - 1] + 1
        if lo < 0
          lo = 0
        if hi > 3
          hi = 3
      seed = (seed * 1103515245 + 12345) & 2147483647
      value[k * np + p] = lo + ((seed >> 8) % (hi - lo + 1))
      p += 1
    k += 1
  st[0] = seed
  if st[4] == 0 || st[4] > nk * nl
    st[4] = nk * nl
  st[8] = 0
  wassat_keychart_rebuild(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, 4)
  0

-> wassat_keychart_seed(allowed, value, count, other, dist, weight, gain, st, nk, nl, np) (i8[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64)
  st[4] = nk * nl
  wassat_keychart_seed_with(allowed, value, count, other, dist, weight, gain, st, nk, nl, np, 1)
  st[8] = 2
  0

-> wassat_keychart_phases(value, count, allowed, dist, mutable, wkey, wlock, phases, sign, nk, nl, np, nv) (i64[] i64[] i8[] i64[] i8[] i32[] i32[] i64[] i64[] i64 i64 i64 i64)
  k = 0 ## i64
  while k < nk
    mutable[k] = 0
    k += 1
  primary = nk * np * 4 ## i64
  base = primary + nl * np * 4 ## i64
  v = 1 ## i64
  while v <= nv
    yes = 0 ## i64
    if v <= primary
      a = v - 1 ## i64
      if value[a / 4] == a % 4
        yes = 1
    elsif v <= base
      if count[v - primary - 1] > 0
        yes = 1
    elsif wkey[v] > 0
      if sign[wkey[v]] == 1 && sign[wlock[v]] == -1
        yes = 1
    if yes == 1
      sign[v] = 1
      phases[v - 1] = v
    else
      sign[v] = -1
      phases[v - 1] = 0 - v
    v += 1
  l = 0 ## i64
  while l < nl
    k = 0 ## i64
    while k < nk
      if allowed[l * nk + k] == 0 && dist[l * nk + k] > 0
        mutable[k] = 1
        a = 0 ## i64
        while a < nk
          if allowed[l * nk + a] == 1
            mutable[a] = 1
          a += 1
      k += 1
    l += 1
  0

-> wassat_keychart_prepare(plan, art, stop)
  # Construct the full arena before any race workers start. Search and phase
  # setup stay in the additional worker; baseline configurations are untouched.
  nv = plan["phases"].size
  solver = Wassat.from_flat(nv, art, 0)
  solver.enable_shrink
  solver.enable_chrono
  primary = plan["meta"][3]
  vars = i64[primary]
  i = 0
  while i < primary
    vars[i] = i + 1
    i += 1
  solver.set_primary_decision_vars(vars)
  solver.prepare_inprocessing
  solver.enable_fixed_caps
  solver.set_stop_cell(stop)
  plan["solver"] = solver
  0

# Prepare a new candidate without replacing the solver or its learned clauses.
-> wassat_keychart_set_candidate(plan, formula)
  st = plan["state"]
  m = plan["meta"]
  phases = plan["phases"]
  wassat_keychart_phases(plan["value"], plan["count"], plan["allowed"], plan["dist"], plan["mutable"], plan["wkey"], plan["wlock"], phases, plan["sign"], m[0], m[1], m[2], formula["nvars"])
  if st[2] == 0 && wassat_model_satisfies?(formula, phases)
    st[15] = 1
    return phases
  plan["solver"].set_phases(phases)
  []

-> wassat_keychart_repair_until(plan, formula, stop, ceiling)
  st = plan["state"]
  m = plan["meta"]
  np = m[2]
  phases = plan["phases"]
  mutable = plan["mutable"]
  solver = plan["solver"]
  assumptions = plan["assumptions"]
  before_ms = st[14]
  t0 = ccall("__w_clock_ms")
  while st[10] < 100 && st[11] < ceiling && !wassat_stop_requested?(stop)
    assumptions.clear
    i = 0
    while i < m[3]
      l = phases[i]
      assumptions.push(l) if l > 0 && mutable[i / (np * 4)] == 0
      i += 1
    cap = ceiling - st[11]
    cap = 5000 if cap > 5000
    r = solver.solve_assuming_budget(assumptions, cap)
    delta = r["conflicts"] - st[11]
    st[11] = r["conflicts"]
    st[10] += 1
    st[14] = before_ms + ccall("__w_clock_ms") - t0
    if r["sat"]
      if wassat_model_satisfies?(formula, r["model"])
        st[15] = 1
        return r["model"]
      st[17] = 2
      return []
    elsif r["unsat"]
      core = r["core"]
      if core.empty?
        st[17] = 1
        return []
      added = 0
      ci = 0
      while ci < core.size
        v = core[ci].abs
        if v < 1 || v > m[3]
          st[17] = 2
          return []
        k = (v - 1) / (np * 4)
        if mutable[k] == 0
          mutable[k] = 1
          added += 1
        ci += 1
      st[12] += added
      if added == 0
        st[17] = 2
        return []
    elsif delta == 0
      st[17] = 2
      return []
  st[17] = 2 if st[10] >= 100
  []

-> wassat_keychart_search(plan, formula, stop)
  st = plan["state"]
  return [] if wassat_stop_requested?(stop)
  m = plan["meta"]
  nk = m[0]
  nl = m[1]
  np = m[2]
  st[4] = nk * nl
  best_box = i64[1]
  max_restarts = 32
  attempt = 0
  while attempt < max_restarts && !wassat_stop_requested?(stop) && st[17] == 0 && st[11] < 50000
    init_seed = attempt == 0 ? 1 : (((attempt * 2654435761 + 17) & 2147483647) | 1)
    t0 = ccall("__w_clock_ms")
    wassat_keychart_seed_with(plan["allowed"], plan["value"], plan["count"], plan["other"], plan["dist"], plan["weight"], plan["gain"], st, nk, nl, np, init_seed)
    best_box[0] = st[2]
    wassat_keychart_copy_values(plan["value"], plan["best_value"], nk * np)
    st[8] = 0
    step_budget = attempt == 0 ? 28000 : 25000
    wassat_keychart_walk_core(plan["allowed"], plan["value"], plan["best_value"], plan["count"], plan["other"], plan["dist"], plan["weight"], plan["gain"], st, nk, nl, np, 4, 1, step_budget, stop, 1, best_box)
    st[13] += ccall("__w_clock_ms") - t0
    return [] if wassat_stop_requested?(stop)
    if best_box[0] < st[2]
      wassat_keychart_copy_values(plan["best_value"], plan["value"], nk * np)
      wassat_keychart_rebuild(plan["allowed"], plan["value"], plan["count"], plan["other"], plan["dist"], plan["weight"], plan["gain"], st, nk, nl, np, 4)
    if st[2] <= 2
      model = wassat_keychart_set_candidate(plan, formula)
      return model unless model.empty?
      slice = st[2] == 0 ? 50000 : (st[2] == 1 ? 10000 : 4096)
      ceiling = st[11] + slice
      ceiling = 50000 if ceiling > 50000
      model = wassat_keychart_repair_until(plan, formula, stop, ceiling)
      return model unless model.empty?
      return [] if wassat_stop_requested?(stop) || st[17] != 0 || st[11] >= 50000
      st[18] += 1
    attempt += 1
  []

-> wassat_keychart_arm(plan, formula, stop, res, base, nv)
  res[base + nv + 6] = ccall("__w_clock_ms")
  model = wassat_keychart_search(plan, formula, stop)
  st = plan["state"]
  st[9] = 1 if model.empty? && wassat_stop_requested?(stop)
  res[base + nv + 4] = st[11]
  res[base + nv + 5] = ccall("__w_clock_ms")
  if model.size == nv
    v = 1
    while v <= nv
      res[base + v] = model[v - 1] > 0 ? 1 : 0
      v += 1
    res[base] = 1
    z = wassat_stop_publish(stop, 1)
  0

# ---- Large sparse 32-bit bitmask whole-key keychart solver -------------------
# Targets large 4-depth jump-1 keychart systems (nk <= 1024, nl <= 1024,
# np <= 8, nv <= 5000000, nc <= 10000000) without allocating a CDCL arena.
# Pure model-only: returns a complete verified SAT model or empty array.

-> wassat_keychart_gen_bittings(bittings, bpin, np) (i64[] i8[] i64) i64
  # Enumerate all jump-1 4-depth bittings of length `np` (2 <= np <= 8).
  cur = i8[8]
  nb = 0 ## i64
  # Iterative DFS over pin positions 0..np-1.
  lo_st = i8[8]
  hi_st = i8[8]
  cur[0] = -1
  lo_st[0] = 0
  hi_st[0] = 3
  pos = 0 ## i64
  while pos >= 0
    nxt = cur[pos] + 1 ## i64
    if nxt > hi_st[pos]
      pos -= 1
      next
    cur[pos] = nxt
    if pos == np - 1
      mask = 0 ## i64
      p = 0 ## i64
      while p < np
        d = cur[p] ## i64
        mask = mask | (1 << (p * 4 + d))
        bpin[nb * np + p] = d
        p += 1
      bittings[nb] = mask
      nb += 1
    else
      pos += 1
      lo = nxt - 1 ## i64
      hi = nxt + 1 ## i64
      if lo < 0
        lo = 0
      if hi > 3
        hi = 3
      lo_st[pos] = lo
      hi_st[pos] = hi
      cur[pos] = lo - 1
  nb

-> wassat_keychart_sparse_detect(lits, offs, lens, nv, nc, meta) (i64[] i64[] i64[] i64 i64 i64[]) i64
  return 0 if nv < 16 || nv > 5000000 || nc < 2 || nc > 10000000
  return 0 if lens[0] != 4
  return 0 if lits[offs[0]] != 1 || lits[offs[0] + 1] != 2 || lits[offs[0] + 2] != 3 || lits[offs[0] + 3] != 4
  primary = 0 ## i64
  ci = 0 ## i64
  while ci < nc && lens[ci] == 4
    j = 0 ## i64
    good = 1 ## i64
    while j < 4
      if lits[offs[ci] + j] != primary + j + 1
        good = 0
      j += 1
    break if good == 0
    primary += 4
    ci += 1
  # Only handle systems beyond the compact dense lane (or large primary)
  return 0 if primary < 8 || primary > 32768 || primary > nv
  stride = 0 ## i64
  ndefs = 0 ## i64
  max_lock_v = primary ## i64
  ci = 0
  while ci < nc
    n = lens[ci] ## i64
    o = offs[ci] ## i64
    if n > 2 && lits[o] < 0
      v = 0 - lits[o] ## i64
      if v > primary && v <= primary + 32768 && v <= nv
        good = 1 ## i64
        j = 1 ## i64
        while j < n && good == 1
          x = lits[o + j] ## i64
          if x < 1 || x > primary
            good = 0
          if j > 1 && x <= lits[o + j - 1]
            good = 0
          j += 1
        if good == 1
          ndefs += 1
          if v > max_lock_v
            max_lock_v = v
          j = 2
          while j < n
            a = stride ## i64
            b = lits[o + j] - lits[o + j - 1] ## i64
            while b != 0
              t = a % b ## i64
              a = b
              b = t
            stride = a
            j += 1
    ci += 1
  return 0 if stride < 8 || stride > 32 || stride % 4 != 0
  return 0 if primary % stride != 0 || ndefs == 0 || ndefs % stride != 0
  nk = primary / stride ## i64
  nl = ndefs / stride ## i64
  return 0 if nk < 2 || nk > 1024 || nl < 2 || nl > 1024
  return 0 if max_lock_v != primary + ndefs || primary + ndefs > nv
  # Compact instances belong to the CDCL-backed race lane, unless huge nv/nc.
  return 0 if nk <= 64 && nl <= 64 && nv <= 50000 && nc <= 100000
  meta[0] = nk
  meta[1] = nl
  meta[2] = stride / 4
  meta[3] = primary
  meta[4] = primary + ndefs
  1

-> wassat_keychart_sparse_fill(lits, offs, lens, nv, nc, nk, nl, stride, primary, base, allowed, wkey, wlock) (i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64 i8[] i32[] i32[]) i64
  defs = i64[nl * stride + 1]
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    o = offs[ci] ## i64
    if n > 2 && lits[o] < 0
      v = 0 - lits[o] ## i64
      if v > primary && v <= base
        good = 1 ## i64
        j = 1 ## i64
        while j < n && good == 1
          x = lits[o + j] ## i64
          if x < 1 || x > primary
            good = 0
          if j > 1 && x <= lits[o + j - 1]
            good = 0
          j += 1
        if good == 1
          idx = v - primary ## i64
          return 0 if defs[idx] != 0
          defs[idx] = ci + 1
    elsif n == 2
      a = lits[o] ## i64
      b = lits[o + 1] ## i64
      if a < 0 - base
        v = 0 - a ## i64
        return 0 if v > nv
        if b > 0 && b <= primary
          return 0 if wkey[v] != 0
          wkey[v] = b
        elsif b < 0 - primary && b >= 0 - base
          return 0 if wlock[v] != 0
          wlock[v] = 0 - b
    ci += 1
  # Verify every lock OR definition and populate `allowed`.
  l = 0 ## i64
  while l < nl
    v0 = l * stride + 1 ## i64
    return 0 if defs[v0] == 0
    ci = defs[v0] - 1
    j = 1 ## i64
    while j < lens[ci]
      x = lits[offs[ci] + j] - 1 ## i64
      return 0 if x % stride != 0
      allowed[l * nk + x / stride] = 1
      j += 1
    d = 0 ## i64
    while d < stride
      return 0 if defs[v0 + d] == 0
      ci = defs[v0 + d] - 1
      j = 1
      k = 0 ## i64
      while k < nk
        if allowed[l * nk + k] == 1
          return 0 if j >= lens[ci]
          return 0 if lits[offs[ci] + j] != k * stride + d + 1
          j += 1
        k += 1
      return 0 if j != lens[ci]
      d += 1
    l += 1
  witnesses = 0 ## i64
  v = base + 1 ## i64
  while v <= nv
    if wkey[v] != 0 || wlock[v] != 0
      return 0 if wkey[v] == 0 || wlock[v] == 0
      a = wkey[v] - 1 ## i64
      b = wlock[v] - primary - 1 ## i64
      return 0 if a % stride != b % stride
      return 0 if allowed[(b / stride) * nk + a / stride] != 0
      witnesses += 1
    v += 1
  if witnesses > 0
    return 1
  0

-> wassat_keychart_sparse_walk(allowed, nk, nl, np, bittings, bpin, nb, k_idx, max_steps, deadline_ms) (i8[] i64 i64 i64 i64[] i8[] i64 i32[] i64 i64) i64
  # Build CSR adjacency for allowed locks per key and allowed keys per lock.
  al_off = i32[nk + 1]
  lal_off = i32[nl + 1]
  sum_al = 0 ## i64
  l = 0 ## i64
  while l < nl
    k = 0 ## i64
    while k < nk
      if allowed[l * nk + k] == 1
        al_off[k + 1] += 1
        lal_off[l + 1] += 1
        sum_al += 1
      k += 1
    l += 1
  return 0 if sum_al == 0
  k = 0 ## i64
  while k < nk
    al_off[k + 1] += al_off[k]
    k += 1
  l = 0
  while l < nl
    lal_off[l + 1] += lal_off[l]
    l += 1
  al_l = i32[sum_al]
  lal_k = i32[sum_al]
  t1 = i32[nk]
  t2 = i32[nl]
  l = 0
  while l < nl
    k = 0
    while k < nk
      if allowed[l * nk + k] == 1
        al_l[al_off[k] + t1[k]] = l
        t1[k] += 1
        lal_k[lal_off[l] + t2[l]] = k
        t2[l] += 1
      k += 1
    l += 1

  # Order keys by descending degree (master keys first).
  order = i32[nk]
  k = 0
  while k < nk
    order[k] = k
    k += 1
  i = 0 ## i64
  while i < nk
    best_j = i ## i64
    best_deg = al_off[order[i] + 1] - al_off[order[i]] ## i64
    j = i + 1 ## i64
    while j < nk
      dj = al_off[order[j] + 1] - al_off[order[j]] ## i64
      if dj > best_deg
        best_deg = dj
        best_j = j
      j += 1
    if best_j != i
      tmp = order[i] ## i64
      order[i] = order[best_j]
      order[best_j] = tmp
    i += 1

  k_mask = i64[nk]
  cnt = i32[nl * 32]
  l_mask = i64[nl]
  wt = i32[nl * nk]
  tabu = i32[nk]
  bad_l = i32[nl * nk]
  bad_k = i32[nl * nk]
  req_m = i64[nl * nk]
  req_w = i32[nl * nk]

  rng = 42 ## i64
  i = 0
  total_pairs = nl * nk ## i64
  while i < total_pairs
    wt[i] = 1
    i += 1

  # Degree-ordered greedy initialization.
  oi = 0 ## i64
  while oi < nk
    k = order[oi] ## i64
    best_sc = 1000000000 ## i64
    rng = (rng * 1103515245 + 12345) & 2147483647
    best_bi = (rng >> 8) % nb ## i64
    ntry = 512 ## i64
    if oi == 0
      ntry = 1
    t = 0 ## i64
    while t < ntry
      rng = (rng * 1103515245 + 12345) & 2147483647
      bi = (rng >> 8) % nb ## i64
      bm = bittings[bi] ## i64
      sc = 0 ## i64
      l = 0
      while l < nl
        lm = l_mask[l] ## i64
        if allowed[l * nk + k] == 0
          if lm != 0 && (bm & lm) == bm
            sc += 500
        else
          diff = bm & (0 - 1 - lm) ## i64
          # Popcount of 32-bit diff (at most np = 8 bits set)
          pc = 0 ## i64
          while diff != 0
            diff = diff & (diff - 1)
            pc += 1
          sc += pc * 10
        l += 1
      if sc < best_sc
        best_sc = sc
        best_bi = bi
        break if sc == 0
      t += 1
    k_idx[k] = best_bi
    bm_sel = bittings[best_bi] ## i64
    k_mask[k] = bm_sel
    ii = al_off[k] ## i64
    ie = al_off[k + 1] ## i64
    while ii < ie
      l = al_l[ii] ## i64
      l_mask[l] = l_mask[l] | bm_sel
      p = 0 ## i64
      while p < np
        bit = p * 4 + bpin[best_bi * np + p] ## i64
        cnt[l * 32 + bit] += 1
        p += 1
      ii += 1
    oi += 1

  # Weighted whole-key tabu local search.
  step = 1 ## i64
  while step <= max_steps
    if (step & 31) == 0 && deadline_ms > 0
      if ccall("__w_clock_ms") >= deadline_ms
        return 0
    nbad = 0 ## i64
    l = 0
    while l < nl
      lm = l_mask[l] ## i64
      row_off = l * nk ## i64
      k = 0
      while k < nk
        if allowed[row_off + k] == 0
          km = k_mask[k] ## i64
          if (km & lm) == km
            bad_l[nbad] = l
            bad_k[nbad] = k
            nbad += 1
        k += 1
      l += 1
    if nbad == 0
      return 1
    rng = (rng * 1103515245 + 12345) & 2147483647
    pick = (rng >> 8) % nbad ## i64
    l0 = bad_l[pick] ## i64
    k0 = bad_k[pick] ## i64
    l0_start = lal_off[l0] ## i64
    ncands = 1 + (lal_off[l0 + 1] - l0_start) ## i64
    best_delta = 1000000000 ## i64
    best_k = -1 ## i64
    best_bi = -1 ## i64
    ties = 0 ## i64
    ci = 0 ## i64
    while ci < ncands
      k = k0 ## i64
      if ci > 0
        k = lal_k[l0_start + ci - 1]
      kdeg = al_off[k + 1] - al_off[k] ## i64
      skip = 0 ## i64
      if kdeg > nl / 2 && nbad > 10
        skip = 1
      if tabu[k] > step && nbad > 2
        skip = 1
      if skip == 0
        obm = k_mask[k] ## i64
        ob = k_idx[k] ## i64
        old_c = 0 ## i64
        l = 0
        while l < nl
          if allowed[l * nk + k] == 0
            if (obm & l_mask[l]) == obm
              old_c += wt[l * nk + k]
          l += 1
        nreq = 0 ## i64
        ii = al_off[k] ## i64
        ie = al_off[k + 1] ## i64
        while ii < ie
          l = al_l[ii] ## i64
          blm = l_mask[l] ## i64
          cl_off = l * 32 ## i64
          p = 0 ## i64
          while p < np
            bit = p * 4 + bpin[ob * np + p] ## i64
            if cnt[cl_off + bit] == 1
              blm = blm & (0 - 1 - (1 << bit))
            p += 1
          nblm = 0 - 1 - blm ## i64
          row_off = l * nk ## i64
          k2 = 0 ## i64
          while k2 < nk
            if allowed[row_off + k2] == 0
              req = k_mask[k2] & nblm ## i64
              if req != 0
                w_lk2 = wt[row_off + k2] ## i64
                if (obm & req) == req
                  old_c += w_lk2
                req_m[nreq] = req
                req_w[nreq] = w_lk2
                nreq += 1
            k2 += 1
          ii += 1
        step_b = 1 ## i64
        if nreq > 3000
          step_b = 16
        elsif nreq > 600
          step_b = 4
        rng = (rng * 1103515245 + 12345) & 2147483647
        bi = (rng >> 8) % step_b ## i64
        while bi < nb
          if bi != ob
            nbm = bittings[bi] ## i64
            c = 0 ## i64
            limit_c = old_c + best_delta ## i64
            pruned = 0 ## i64
            l = 0
            while l < nl
              if allowed[l * nk + k] == 0
                if (nbm & l_mask[l]) == nbm
                  c += wt[l * nk + k]
                  if c > limit_c
                    pruned = 1
                    break
              l += 1
            if pruned == 0
              r = 0 ## i64
              while r < nreq
                rm = req_m[r] ## i64
                if (nbm & rm) == rm
                  c += req_w[r]
                  if c > limit_c
                    pruned = 1
                    break
                r += 1
            if pruned == 0
              delta = c - old_c ## i64
              if delta < best_delta
                best_delta = delta
                best_k = k
                best_bi = bi
                ties = 1
              elsif delta == best_delta
                ties += 1
                rng = (rng * 1103515245 + 12345) & 2147483647
                if (rng >> 8) % ties == 0
                  best_k = k
                  best_bi = bi
          bi += step_b
      ci += 1
    if best_k < 0
      best_k = k0
      rng = (rng * 1103515245 + 12345) & 2147483647
      best_bi = (rng >> 8) % nb
    if best_delta >= 0
      bi_i = 0 ## i64
      while bi_i < nbad
        wt[bad_l[bi_i] * nk + bad_k[bi_i]] += 1
        bi_i += 1
    ob = k_idx[best_k] ## i64
    nb_ = best_bi ## i64
    ii = al_off[best_k] ## i64
    ie = al_off[best_k + 1] ## i64
    while ii < ie
      l = al_l[ii] ## i64
      cl_off = l * 32 ## i64
      lm = l_mask[l] ## i64
      p = 0 ## i64
      while p < np
        obit = p * 4 + bpin[ob * np + p] ## i64
        cnt[cl_off + obit] -= 1
        if cnt[cl_off + obit] == 0
          lm = lm & (0 - 1 - (1 << obit))
        nbit = p * 4 + bpin[nb_ * np + p] ## i64
        if cnt[cl_off + nbit] == 0
          lm = lm | (1 << nbit)
        cnt[cl_off + nbit] += 1
        p += 1
      l_mask[l] = lm
      ii += 1
    k_idx[best_k] = nb_
    k_mask[best_k] = bittings[nb_]
    rng = (rng * 1103515245 + 12345) & 2147483647
    tabu[best_k] = step + 2 + ((rng >> 8) % 4)
    step += 1
  0

-> wassat_keychart_sparse_build_model(bpin, k_idx, allowed, wkey, wlock, nk, nl, np, nv, model) (i8[] i32[] i8[] i32[] i32[] i64 i64 i64 i64 i64[]) i64
  primary = nk * np * 4 ## i64
  base = primary + nl * np * 4 ## i64
  sign = i8[nv + 1]
  # Primary key bits
  k = 0 ## i64
  while k < nk
    bi = k_idx[k] ## i64
    p = 0 ## i64
    while p < np
      d_sel = bpin[bi * np + p] ## i64
      d = 0 ## i64
      while d < 4
        v = k * np * 4 + p * 4 + d + 1 ## i64
        if d == d_sel
          sign[v] = 1
          model[v - 1] = v
        else
          sign[v] = -1
          model[v - 1] = 0 - v
        d += 1
      p += 1
    k += 1
  # Lock OR-support bits
  l_cnt = i32[32]
  l = 0 ## i64
  while l < nl
    zi = 0 ## i64
    while zi < 32
      l_cnt[zi] = 0
      zi += 1
    k = 0
    while k < nk
      if allowed[l * nk + k] == 1
        bi = k_idx[k] ## i64
        p = 0 ## i64
        while p < np
          l_cnt[p * 4 + bpin[bi * np + p]] += 1
          p += 1
      k += 1
    bit = 0 ## i64
    stride = np * 4 ## i64
    while bit < stride
      v = primary + l * stride + bit + 1 ## i64
      if l_cnt[bit] > 0
        sign[v] = 1
        model[v - 1] = v
      else
        sign[v] = -1
        model[v - 1] = 0 - v
      bit += 1
    l += 1
  # Witness variables
  v = base + 1 ## i64
  while v <= nv
    wk = wkey[v] ## i64
    wl = wlock[v] ## i64
    if wk > 0 && sign[wk] == 1 && sign[wl] == -1
      sign[v] = 1
      model[v - 1] = v
    else
      sign[v] = -1
      model[v - 1] = 0 - v
    v += 1
  1

# Model-only entry point for large sparse keychart systems (safe in --fast and
# --proof/--drat). Returns `{ "status": 1, "model": ..., "nk": ..., "nl": ...,
# "np": ... }` on verified SAT, or `{ "status": 0 }` on miss.
-> wassat_keychart_sparse_solve(formula, max_ms = 2500)
  miss = { "status": 0, "model": [], "nk": 0, "nl": 0, "np": 0 }
  return miss if formula == nil || !formula.has_key?("flat_lits")
  return miss if formula.has_key?("flat_lits_bits") && formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  meta = i64[5]
  return miss if wassat_keychart_sparse_detect(lits, offs, lens, nv, nc, meta) == 0
  nk = meta[0]
  nl = meta[1]
  np = meta[2]
  primary = meta[3]
  base = meta[4]
  stride = np * 4
  allowed = i8[nl * nk]
  wkey = i32[nv + 1]
  wlock = i32[nv + 1]
  if wassat_keychart_sparse_fill(lits, offs, lens, nv, nc, nk, nl, stride, primary, base, allowed, wkey, wlock) == 0
    return miss
  bittings = i64[4096]
  bpin = i8[4096 * np]
  nb = wassat_keychart_gen_bittings(bittings, bpin, np)
  return miss if nb <= 0
  k_idx = i32[nk]
  deadline = max_ms > 0 ? ccall("__w_clock_ms") + max_ms : 0
  ok = wassat_keychart_sparse_walk(allowed, nk, nl, np, bittings, bpin, nb, k_idx, 4000, deadline)
  return miss if ok == 0
  model = i64[nv]
  wassat_keychart_sparse_build_model(bpin, k_idx, allowed, wkey, wlock, nk, nl, np, nv, model)
  return miss unless wassat_model_satisfies?(formula, model)
  { "status": 1, "model": model, "nk": nk, "nl": nl, "np": np }

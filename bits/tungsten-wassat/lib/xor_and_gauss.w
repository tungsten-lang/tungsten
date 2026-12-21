# General XOR+AND GF(2) Gaussian-elimination and direct-substitution solver.
#
# Recognizes CNF formulas built from unit clauses, exact GF(2) XOR constraints
# (widths 2..6), AND/NAND/OR/NOR gates (arities 2..4, arbitrary polarities),
# and optional residual clauses (encoded exactly as k-ary zero-gates up to
# width 8, or relaxed with mandatory SAT replay above that).
#
# Architecture:
#   1. Stage A O(nclauses) histogram + Tseitin var-set collision filter rejects
#      unrelated formulas in microseconds.
#   2. Stage B normalizes clauses (deduplicating literals, dropping tautologies,
#      deduplicating clauses via dual-parity bitmasks) and extracts units, XORs,
#      unified AND/OR gates, and residual zero-gates.
#   3. Root GF(2) RREF over active variables projects all gates into the compact
#      F-dimensional quotient space (63 vars/word; constant bit at bit 62 of
#      the top word so every word stays non-negative in signed i64 on both
#      compiled and interpreted engines).
#   4. Basis-free direct-substitution search with Batch-RREF simultaneous
#      elimination, complete 13-row single-gate rules, dedicated 2W zero-gate
#      slab, Word-0 prefilter, safe width narrowing (guarding bit 62 of W-2),
#      zero-copy GF(2)-linear span-kill scoring, and lock-free multi-thread
#      cube splitting.
#
# Soundness:
#   - SAT models are reconstructed by reverse trail unwinding + root RREF
#     lifting and ALWAYS checked against every original CNF clause by the
#     caller before reporting SAT.
#   - UNSAT is fast-only (proof_mode == WASSAT_PROOF_NONE) and requires every
#     split cube to refute with zero timeouts, cancellations, or spurious SATs.

use atomic_stop

WASSAT_XA_CONST_BIT    = 4611686018427387904
WASSAT_XA_MASK62       = 4611686018427387903
WASSAT_XA_MASK63       = 9223372036854775807
WASSAT_XA_MAX_VARS     = 50000
WASSAT_XA_MAX_CLAUSES  = 250000
WASSAT_XA_MAX_NONUNIT  = 65536
WASSAT_XA_MAX_ACTIVE   = 4096
WASSAT_XA_MAX_F        = 503
WASSAT_XA_MAX_W        = 8
WASSAT_XA_MAX_GATES    = 1024
WASSAT_XA_MAX_ZP       = 2048
WASSAT_XA_MAX_KG       = 256
WASSAT_XA_MAX_KZ       = 512
WASSAT_XA_MAX_DEPTH    = 48
WASSAT_XA_MAX_BATCH    = 512
WASSAT_XA_DEFAULT_MS   = 10000

# ---- Bit & hash helpers (strictly 63-bit non-negative, compiled/interp parity) ----

-> wassat_xa_rotl63(x, k) (i64 i64) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  ((x << k) & m63) | (x >> (63 - k))

-> wassat_xa_fp_flat(arr, off, fw) (i64[] i64 i64) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  h = arr[off]
  if fw == 1
    h = h & m62
  if fw >= 2
    v1 = arr[off + 1]
    if fw == 2
      v1 = v1 & m62
    h = h ^ wassat_xa_rotl63(v1, 17)
  if fw >= 3
    v2 = arr[off + 2]
    if fw == 3
      v2 = v2 & m62
    h = h ^ wassat_xa_rotl63(v2, 41)
  w = 3
  while w < fw
    vw = arr[off + w]
    if w == fw - 1
      vw = vw & m62
    sh = (w * 13) & 63
    if sh == 0 || sh == 63
      sh = 1
    h = h ^ wassat_xa_rotl63(vw, sh)
    w += 1
  h

-> wassat_xa_slot1024(fp) (i64) i64
  u = (fp ^ (fp >> 31)) & 2147483647
  ((u * 2654435761) >> 21) & 1023

# ---- Stage A: fast O(nclauses) admission gate + Tseitin collision probe ----
# Returns: 1 = admit to Stage B, 0 = reject, -1 = empty clause (instant UNSAT).
-> wassat_xa_stage_a(lits, offs, lens, nv, ncl, forced, out_stats) (i64[] i64[] i64[] i64 i64 i64 i64[]) i64
  return 0 if nv < 1 || nv > 50000 || ncl < 1 || ncl > 250000
  n_unit = 0
  n_len2 = 0
  n_3_6 = 0
  n_gt6 = 0
  ci = 0
  while ci < ncl
    k = lens[ci]
    return 0 - 1 if k == 0
    if k == 1
      n_unit += 1
    elsif k == 2
      n_len2 += 1
    elsif k <= 6
      n_3_6 += 1
    else
      n_gt6 += 1
    ci += 1
  non_unit = ncl - n_unit
  out_stats[0] = n_unit
  out_stats[1] = non_unit
  return 1 if forced == 1
  max_res = ncl / 50
  max_res = 32 if max_res < 32
  return 0 if non_unit > 65536 || n_3_6 < 16 || n_len2 == 0 || n_gt6 > max_res

  # Tseitin AND/OR circuit guard: XORs of width 3..6 place >=4 clauses on the
  # exact same sorted variable set, whereas Tseitin gates place 1 ternary.
  if non_unit > 4096
    tab_sz = 4096
    tab_mask = tab_sz - 1
    htab = i64[tab_sz]
    hcnt = i64[tab_sz]
    tmp = i64[6]
    sample_mask = non_unit > 8192 ? 7 : 0
    collisions = 0
    sampled = 0
    ci = 0
    while ci < ncl && collisions < 2 && sampled < 2048
      k = lens[ci]
      if k >= 3 && k <= 6
        off = offs[ci]
        j = 0
        while j < k
          l = lits[off + j]
          v = l < 0 ? 0 - l : l
          p = j
          while p > 0 && tmp[p - 1] > v
            tmp[p] = tmp[p - 1]
            p -= 1
          tmp[p] = v
          j += 1
        h = k ## i64
        j = 0
        while j < k
          h = ((h * 1000003) + tmp[j]) & 2147483647
          j += 1
        if (h & sample_mask) == 0
          sampled += 1
          # Secondary 62-bit tag to distinguish real var-set collisions
          tag = k ## i64
          j = 0
          while j < k
            tag = ((tag * 1315423911) ^ (tmp[j] * 2654435761)) & (((1 ## i64) << 62) - 1)
            j += 1
          tag = 1 if tag == 0
          sl = h & tab_mask
          steps = 0
          while htab[sl] != 0 && htab[sl] != tag && steps < 32
            sl = (sl + 1) & tab_mask
            steps += 1
          if htab[sl] == tag
            hcnt[sl] += 1
            collisions += 1 if hcnt[sl] == 2
          elsif htab[sl] == 0
            htab[sl] = tag
            hcnt[sl] = 1
      ci += 1
    return 0 if collisions < 2
  1

# ---- Stage B: Sound clause normalization, dual-parity XOR, unified AND/OR, residuals ----

# Normalize clause ci into norm_lits[0..k-1] sorted by abs(lit), deduplicated.
# Returns: -2 = tautology (drop), -3 = out-of-range literal (abort), 0 = empty (UNSAT), else normalized len.
-> wassat_xa_norm_clause(lits, off, raw_k, nv, out_lits) (i64[] i64 i64 i64 i64[]) i64
  return 0 if raw_k == 0
  # Insertion sort by abs(lit) for small clauses (<= 16), fallback reject if > 64
  return 0 - 3 if raw_k > 64
  n = 0
  j = 0
  while j < raw_k
    l = lits[off + j]
    v = l < 0 ? 0 - l : l
    return 0 - 3 if v < 1 || v > nv
    # Insert sorted by v
    p = n
    dup = 0
    while p > 0
      prev = out_lits[p - 1]
      pv = prev < 0 ? 0 - prev : prev
      if pv == v
        return 0 - 2 if prev != l # tautology (v and -v)
        dup = 1
        p = 0
      elsif pv > v
        p -= 1
      else
        break
    if dup == 0
      # Find insertion point cleanly
      q = n
      while q > 0
        prev = out_lits[q - 1]
        pv = prev < 0 ? 0 - prev : prev
        if pv > v
          out_lits[q] = prev
          q -= 1
        else
          break
      out_lits[q] = l
      n += 1
    j += 1
  n

-> wassat_xa_bin_lookup(btab, ba, bb, bmask, l0, l1) (i64[] i64[] i64[] i64 i64 i64) i64
  a = l0 < l1 ? l0 : l1
  b = l0 < l1 ? l1 : l0
  h = (((a + 1000003) * 2654435761) ^ ((b + 1000033) * 1000003)) & 2147483647
  sl = h & bmask
  while btab[sl] != 0
    idx = btab[sl] - 1
    return idx if ba[idx] == a && bb[idx] == b
    sl = (sl + 1) & bmask
  0 - 1

-> wassat_xa_bin_insert(btab, ba, bb, bci, bmask, nb_arr, l0, l1, ci) (i64[] i64[] i64[] i64[] i64 i64[] i64 i64 i64) i64
  a = l0 < l1 ? l0 : l1
  b = l0 < l1 ? l1 : l0
  h = (((a + 1000003) * 2654435761) ^ ((b + 1000033) * 1000003)) & 2147483647
  sl = h & bmask
  while btab[sl] != 0
    idx = btab[sl] - 1
    return 1 if ba[idx] == a && bb[idx] == b
    sl = (sl + 1) & bmask
  idx = nb_arr[0]
  nb_arr[0] = idx + 1
  ba[idx] = a
  bb[idx] = b
  bci[idx] = ci
  btab[sl] = idx + 1
  0

# Extract units, XORs (widths 2..6, dual parity), unified AND/OR gates (k=2..4),
# and residual zero-gates (k=2..8).
# Returns hash with "status": -1 (immediate UNSAT), 0 (declined), 1 (extracted).
-> wassat_xa_extract(formula, forced)
  nv = formula["nvars"] ## i64
  ncl = formula["flat_ncl"] ## i64
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]

  stage_stats = i64[4]
  sa = wassat_xa_stage_a(lits, offs, lens, nv, ncl, forced ? 1 : 0, stage_stats)
  return { "status": 0 - 1, "reason": "empty_clause" } if sa == 0 - 1
  return { "status": 0, "reason": "stage_a" } if sa == 0

  # Normalize all clauses into flat arrays
  norm_lits = i64[formula["flat_nlits"] + 8]
  norm_offs = i64[ncl + 1]
  norm_lens = i64[ncl + 1]
  clause_used = i8[ncl + 1]
  unit_val = i8[nv + 1]
  v = 0
  while v <= nv
    unit_val[v] = 0 - 1
    v += 1

  # Hash table for var-set groups (widths 2..6)
  non_unit = stage_stats[1]
  gtab_sz = 1024
  while gtab_sz < non_unit * 2 + 16
    gtab_sz = gtab_sz << 1
  gmask = gtab_sz - 1
  gtab = i64[gtab_sz]
  max_g = non_unit + 8
  g_k = i8[max_g]
  g_vs = i64[max_g * 6]
  g_even = i64[max_g]
  g_odd = i64[max_g]
  g_head = i64[max_g]
  g_next = i64[ncl + 1]
  g_par = i8[ncl + 1]
  ng = 0

  # Binary hash table
  btab_sz = 1024
  while btab_sz < non_unit * 2 + 16
    btab_sz = btab_sz << 1
  bmask = btab_sz - 1
  btab = i64[btab_sz]
  ba = i64[non_unit + 8]
  bb = i64[non_unit + 8]
  bci = i64[non_unit + 8]
  nb_arr = i64[1]

  tmp = i64[64]
  np = 0
  ci = 0
  while ci < ncl
    k = wassat_xa_norm_clause(lits, offs[ci], lens[ci], nv, tmp)
    return { "status": 0 - 1, "reason": "empty_clause" } if k == 0
    return { "status": 0, "reason": "bad_literal" } if k == 0 - 3
    if k == 0 - 2
      # Tautology: always satisfied
      norm_offs[ci] = np
      norm_lens[ci] = 0
      clause_used[ci] = 1
    elsif k == 1
      l = tmp[0]
      uv = l < 0 ? 0 - l : l
      uval = l > 0 ? 1 : 0
      if unit_val[uv] >= 0 && unit_val[uv] != uval
        return { "status": 0 - 1, "reason": "contradictory_units" }
      unit_val[uv] = uval
      norm_offs[ci] = np
      norm_lens[ci] = 1
      norm_lits[np] = l
      np += 1
      clause_used[ci] = 1
    else
      norm_offs[ci] = np
      norm_lens[ci] = k
      j = 0
      while j < k
        norm_lits[np + j] = tmp[j]
        j += 1
      np += k
      if k == 2
        if wassat_xa_bin_insert(btab, ba, bb, bci, bmask, nb_arr, tmp[0], tmp[1], ci) == 1
          clause_used[ci] = 1
      if k >= 2 && k <= 6
        h = k ## i64
        pat = 0 ## i64
        negs = 0
        j = 0
        while j < k
          lj = tmp[j]
          vj = lj < 0 ? 0 - lj : lj
          h = ((h * 1000003) + vj) & 2147483647
          if lj < 0
            pat = pat | (1 << j)
            negs += 1
          j += 1
        sl = h & gmask
        found = 0 - 1
        while gtab[sl] != 0
          gi = gtab[sl] - 1
          if g_k[gi] == k
            same = 1
            j = 0
            while j < k
              lj = tmp[j]
              vj = lj < 0 ? 0 - lj : lj
              if g_vs[gi * 6 + j] != vj
                same = 0
                break
              j += 1
            if same == 1
              found = gi
              break
          sl = (sl + 1) & gmask
        if found < 0
          found = ng
          ng += 1
          g_k[found] = k
          j = 0
          while j < k
            lj = tmp[j]
            g_vs[found * 6 + j] = lj < 0 ? 0 - lj : lj
            j += 1
          g_head[found] = 0 - 1
          gtab[sl] = found + 1
        bit = (1 ## i64) << (pat >> 1)
        if (negs & 1) == 0
          g_even[found] = g_even[found] | bit
          g_par[ci] = 0
        else
          g_odd[found] = g_odd[found] | bit
          g_par[ci] = 1
        g_next[ci] = g_head[found]
        g_head[found] = ci
    ci += 1

  # Extract complete XORs (dual-parity checked per group)
  xor_k = i8[ng + 8]
  xor_vs = i64[(ng + 8) * 6]
  xor_rhs = i8[ng + 8]
  n_xors = 0
  gi = 0
  while gi < ng
    k = g_k[gi] ## i64
    need = ((1 ## i64) << (1 << (k - 1))) - 1
    ev_ok = g_even[gi] == need
    od_ok = g_odd[gi] == need
    return { "status": 0 - 1, "reason": "full_var_set_unsat" } if ev_ok && od_ok
    if ev_ok || od_ok
      xor_k[n_xors] = k
      j = 0
      while j < k
        xor_vs[n_xors * 6 + j] = g_vs[gi * 6 + j]
        j += 1
      xor_rhs[n_xors] = ev_ok ? 1 : 0
      n_xors += 1
      want_p = ev_ok ? 0 : 1
      c = g_head[gi]
      while c >= 0
        clause_used[c] = 1 if g_par[c] == want_p
        c = g_next[c]
    gi += 1

  # Extract unified AND/NAND/OR/NOR gates (arities 2..4)
  and_y = i64[WASSAT_XA_MAX_GATES + WASSAT_XA_MAX_KG + 8]
  and_k = i8[WASSAT_XA_MAX_GATES + WASSAT_XA_MAX_KG + 8]
  and_in = i64[(WASSAT_XA_MAX_GATES + WASSAT_XA_MAX_KG + 8) * 4]
  n_and2 = 0
  n_andk = 0
  n_ands = 0
  sup_b = i64[4]

  ci = 0
  while ci < ncl
    k = norm_lens[ci]
    if clause_used[ci] == 0 && k >= 3 && k <= 5
      off = norm_offs[ci]
      matched = 0
      oi = 0
      while oi < k && matched == 0
        o = norm_lits[off + oi]
        ok = 1
        pos = 0
        ji = 0
        while ji < k
          if ji != oi
            a = 0 - norm_lits[off + ji]
            bi = wassat_xa_bin_lookup(btab, ba, bb, bmask, 0 - o, a)
            if bi < 0
              ok = 0
              break
            sup_b[pos] = bi
            pos += 1
          ji += 1
        if ok == 1
          if (k == 3 && n_and2 < WASSAT_XA_MAX_GATES) || (k > 3 && n_andk < WASSAT_XA_MAX_KG)
            and_y[n_ands] = o
            and_k[n_ands] = k - 1
            pos = 0
            ji = 0
            while ji < k
              if ji != oi
                and_in[n_ands * 4 + pos] = 0 - norm_lits[off + ji]
                pos += 1
              ji += 1
            n_ands += 1
            if k == 3
              n_and2 += 1
            else
              n_andk += 1
            clause_used[ci] = 1
            pi = 0
            while pi < k - 1
              clause_used[bci[sup_b[pi]]] = 1
              pi += 1
            matched = 1
        oi += 1
    ci += 1

  # Residual uncovered clauses: encode k=2 as 2-zero-gates, k=3..8 as k-zero-gates!
  res2_u = i64[WASSAT_XA_MAX_ZP + 8]
  res2_v = i64[WASSAT_XA_MAX_ZP + 8]
  n_res2 = 0
  resk_k = i8[WASSAT_XA_MAX_KZ + 8]
  resk_lits = i64[(WASSAT_XA_MAX_KZ + 8) * 8]
  n_resk = 0
  n_relaxed = 0
  ci = 0
  while ci < ncl
    if clause_used[ci] == 0
      k = norm_lens[ci]
      off = norm_offs[ci]
      if k == 2 && n_res2 < WASSAT_XA_MAX_ZP
        # (l0 | l1) <=> 0 = (~l0) & (~l1)
        res2_u[n_res2] = 0 - norm_lits[off]
        res2_v[n_res2] = 0 - norm_lits[off + 1]
        n_res2 += 1
      elsif k >= 3 && k <= 8 && n_resk < WASSAT_XA_MAX_KZ
        resk_k[n_resk] = k
        j = 0
        while j < k
          resk_lits[n_resk * 8 + j] = 0 - norm_lits[off + j]
          j += 1
        n_resk += 1
      else
        n_relaxed += 1
    ci += 1

  unless forced
    return { "status": 0, "reason": "too_few_xors_or_ands" } if n_xors < 8 || (n_and2 + n_andk) < 1
    max_res = ncl / 50
    max_res = 32 if max_res < 32
    return { "status": 0, "reason": "too_many_residuals" } if (n_res2 + n_resk + n_relaxed) > max_res

  return { "status": 0, "reason": "no_structure" } if n_xors == 0 && n_ands == 0

  # Collect active variables occurring in XORs, ANDs, or encoded residuals
  active_mark = i8[nv + 1]
  xi = 0
  while xi < n_xors
    k = xor_k[xi] ## i64
    j = 0
    while j < k
      active_mark[xor_vs[xi * 6 + j]] = 1
      j += 1
    xi += 1
  ai = 0
  while ai < n_ands
    yl = and_y[ai]
    active_mark[yl < 0 ? 0 - yl : yl] = 1
    k = and_k[ai] ## i64
    j = 0
    while j < k
      al = and_in[ai * 4 + j]
      active_mark[al < 0 ? 0 - al : al] = 1
      j += 1
    ai += 1
  ri = 0
  while ri < n_res2
    lu = res2_u[ri]; lv = res2_v[ri]
    active_mark[lu < 0 ? 0 - lu : lu] = 1
    active_mark[lv < 0 ? 0 - lv : lv] = 1
    ri += 1
  ri = 0
  while ri < n_resk
    k = resk_k[ri] ## i64
    j = 0
    while j < k
      lj = resk_lits[ri * 8 + j]
      active_mark[lj < 0 ? 0 - lj : lj] = 1
      j += 1
    ri += 1

  vid_of = i64[nv + 1]
  orig_of = i64[WASSAT_XA_MAX_ACTIVE + 8]
  n_act = 0
  v = 1
  while v <= nv
    if active_mark[v] == 1
      return { "status": 0, "reason": "too_many_active" } if n_act >= WASSAT_XA_MAX_ACTIVE
      vid_of[v] = n_act
      orig_of[n_act] = v
      n_act += 1
    else
      vid_of[v] = 0 - 1
    v += 1

  {
    "status": 1, "nv": nv, "n_act": n_act,
    "vid_of": vid_of, "orig_of": orig_of, "unit_val": unit_val,
    "n_xors": n_xors, "xor_k": xor_k, "xor_vs": xor_vs, "xor_rhs": xor_rhs,
    "n_ands": n_ands, "n_and2": n_and2, "n_andk": n_andk,
    "and_y": and_y, "and_k": and_k, "and_in": and_in,
    "n_res2": n_res2, "res2_u": res2_u, "res2_v": res2_v,
    "n_resk": n_resk, "resk_k": resk_k, "resk_lits": resk_lits,
    "n_relaxed": n_relaxed
  }

# ---- Root GF(2) RREF over active variables (63 bits/word, exact) ----
# Returns: 1 = OK (populates piv_mask, rref_rows, rref_rhs), -1 = linear UNSAT, 0 = budget exceeded.
-> wassat_xa_root_rref(n_act, w_act, n_rows, row_buf, row_rhs, piv_mask, rref_rows, rref_rhs) (i64 i64 i64 i64[] i8[] i64[] i64[] i8[]) i64
  m_buf = i64[w_act]
  ri = 0
  while ri < n_rows
    r = row_rhs[ri] ## i64
    w = 0
    while w < w_act
      m_buf[w] = row_buf[ri * w_act + w]
      w += 1
    # Reduce by existing pivots
    w = 0
    while w < w_act
      c = m_buf[w] & piv_mask[w]
      while c != 0
        b = BitOps.trailing_zeros_u64(c)
        p = w * 63 + b
        pbase = p * w_act
        k = 0
        while k < w_act
          m_buf[k] = m_buf[k] ^ rref_rows[pbase + k]
          k += 1
        r = r ^ rref_rhs[p]
        c = c & (c - 1)
      w += 1
    # Pick highest set bit
    p = 0 - 1
    w = w_act - 1
    while w >= 0
      if m_buf[w] != 0
        p = w * 63 + (63 - BitOps.leading_zeros_u64(m_buf[w]))
        break
      w -= 1
    if p < 0
      return 0 - 1 if r != 0
    else
      pw = p / 63
      pbit = (1 ## i64) << (p % 63)
      # Back-substitute into existing pivot rows containing bit p
      w = 0
      while w < w_act
        pm = piv_mask[w]
        while pm != 0
          b = BitOps.trailing_zeros_u64(pm)
          q = w * 63 + b
          qbase = q * w_act
          if (rref_rows[qbase + pw] & pbit) != 0
            k = 0
            while k < w_act
              rref_rows[qbase + k] = rref_rows[qbase + k] ^ m_buf[k]
              k += 1
            rref_rhs[q] = rref_rhs[q] ^ r
          pm = pm & (pm - 1)
        w += 1
      pbase = p * w_act
      k = 0
      while k < w_act
        rref_rows[pbase + k] = m_buf[k]
        k += 1
      rref_rhs[p] = r
      piv_mask[pw] = piv_mask[pw] | pbit
    ri += 1
  1

# ---- Batch-RREF on m queued equations (highest-bit pivot, mutually independent) ----
# Returns: -1 = UNSAT (0 == 1), else m' <= m independent pivot equations in q[0..m'-1].
-> wassat_xa_batch_rref(fw, q, m, piv_w, piv_b, piv_m) (i64 i64[] i64 i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  out = 0
  i = 0
  while i < m
    ibase = i * 8
    # Reduce q[i] by existing out rows
    j = 0
    while j < out
      if (q[ibase + piv_w[j]] & piv_m[j]) != 0
        jbase = j * 8
        w = 0
        while w < fw
          q[ibase + w] = q[ibase + w] ^ q[jbase + w]
          w += 1
      j += 1
    # Highest set non-constant variable bit
    pw = 0 - 1
    pb = 0
    w = fw - 1
    while w >= 0
      v = q[ibase + w]
      if w == fw - 1
        v = v & m62
      if v != 0
        pw = w
        pb = 63 - BitOps.leading_zeros_u64(v)
        break
      w -= 1
    if pw < 0
      return 0 - 1 if (q[ibase + fw - 1] & cbit) != 0
    else
      pm = (1 ## i64) << pb
      # Back-substitute into earlier out rows so all out rows are mutually independent
      j = 0
      while j < out
        jbase = j * 8
        if (q[jbase + pw] & pm) != 0
          w = 0
          while w < fw
            q[jbase + w] = q[jbase + w] ^ q[ibase + w]
            w += 1
        j += 1
      if out != i
        obase = out * 8
        w = 0
        while w < fw
          q[obase + w] = q[ibase + w]
          w += 1
      piv_w[out] = pw
      piv_b[out] = pb
      piv_m[out] = pm
      out += 1
    i += 1
  out

# Push one normalized trail entry (mapped from current fw back to w_root layout)
-> wassat_xa_push_trail(tr_pw, tr_pb, tr_eq, tr_len_arr, w_root, fw, pw, pb, q, qbase) (i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64[] i64) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  idx = tr_len_arr[0]
  return 0 if idx >= 503
  tr_len_arr[0] = idx + 1
  tr_pw[idx] = pw
  tr_pb[idx] = pb
  tbase = idx * w_root
  w = 0
  while w < w_root
    tr_eq[tbase + w] = 0
    w += 1
  w = 0
  while w < fw
    tr_eq[tbase + w] = q[qbase + w]
    w += 1
  if fw < w_root
    cbit = q[qbase + fw - 1] & cbit
    tr_eq[tbase + fw - 1] = tr_eq[tbase + fw - 1] & m62
    tr_eq[tbase + w_root - 1] = tr_eq[tbase + w_root - 1] | cbit
  0

# Copy frame src_d -> dst_d inside worker SoA buffers (unrolled flat loops for W=3 and W=2)
-> wassat_xa_copy_frame(src_d, dst_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz) (i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64) i64
  fw = f_w[src_d]
  n2 = f_n2[src_d]
  nzp = f_nzp[src_d]
  nk = f_nk[src_d]
  nkz = f_nkz[src_d]
  f_w[dst_d] = fw
  f_n2[dst_d] = n2
  f_nzp[dst_d] = nzp
  f_nk[dst_d] = nk
  f_nkz[dst_d] = nkz
  f_elim[dst_d] = f_elim[src_d]
  s2 = src_d * w_root * cap2
  d2 = dst_d * w_root * cap2
  sz = src_d * w_root * capz
  dz = dst_d * w_root * capz
  if fw == 3
    s0 = s2; s1 = s2 + cap2; s2b = s2 + 2 * cap2
    d0 = d2; d1 = d2 + cap2; d2b = d2 + 2 * cap2
    g = 0
    while g < n2
      y_buf[d0 + g] = y_buf[s0 + g]; y_buf[d1 + g] = y_buf[s1 + g]; y_buf[d2b + g] = y_buf[s2b + g]
      a_buf[d0 + g] = a_buf[s0 + g]; a_buf[d1 + g] = a_buf[s1 + g]; a_buf[d2b + g] = a_buf[s2b + g]
      b_buf[d0 + g] = b_buf[s0 + g]; b_buf[d1 + g] = b_buf[s1 + g]; b_buf[d2b + g] = b_buf[s2b + g]
      g += 1
    z0s = sz; z1s = sz + capz; z2s = sz + 2 * capz
    z0d = dz; z1d = dz + capz; z2d = dz + 2 * capz
    g = 0
    while g < nzp
      zu_buf[z0d + g] = zu_buf[z0s + g]; zu_buf[z1d + g] = zu_buf[z1s + g]; zu_buf[z2d + g] = zu_buf[z2s + g]
      zv_buf[z0d + g] = zv_buf[z0s + g]; zv_buf[z1d + g] = zv_buf[z1s + g]; zv_buf[z2d + g] = zv_buf[z2s + g]
      g += 1
  elsif fw == 2
    s0 = s2; s1 = s2 + cap2
    d0 = d2; d1 = d2 + cap2
    g = 0
    while g < n2
      y_buf[d0 + g] = y_buf[s0 + g]; y_buf[d1 + g] = y_buf[s1 + g]
      a_buf[d0 + g] = a_buf[s0 + g]; a_buf[d1 + g] = a_buf[s1 + g]
      b_buf[d0 + g] = b_buf[s0 + g]; b_buf[d1 + g] = b_buf[s1 + g]
      g += 1
    z0s = sz; z1s = sz + capz
    z0d = dz; z1d = dz + capz
    g = 0
    while g < nzp
      zu_buf[z0d + g] = zu_buf[z0s + g]; zu_buf[z1d + g] = zu_buf[z1s + g]
      zv_buf[z0d + g] = zv_buf[z0s + g]; zv_buf[z1d + g] = zv_buf[z1s + g]
      g += 1
  else
    w = 0
    while w < fw
      off_s2 = s2 + w * cap2
      off_d2 = d2 + w * cap2
      g = 0
      while g < n2
        y_buf[off_d2 + g] = y_buf[off_s2 + g]
        a_buf[off_d2 + g] = a_buf[off_s2 + g]
        b_buf[off_d2 + g] = b_buf[off_s2 + g]
        g += 1
      off_sz = sz + w * capz
      off_dz = dz + w * capz
      g = 0
      while g < nzp
        zu_buf[off_dz + g] = zu_buf[off_sz + g]
        zv_buf[off_dz + g] = zv_buf[off_sz + g]
        g += 1
      w += 1
  if nk > 0
    sk = src_d * capk
    dk = dst_d * capk
    g = 0
    while g < nk
      k = kk_buf[sk + g]
      kk_buf[dk + g] = k
      sy = (sk + g) * w_root
      dy = (dk + g) * w_root
      w = 0
      while w < fw
        ky_buf[dy + w] = ky_buf[sy + w]
        w += 1
      t = 0
      while t < k
        si = ((sk + g) * 4 + t) * w_root
        di = ((dk + g) * 4 + t) * w_root
        w = 0
        while w < fw
          kin_buf[di + w] = kin_buf[si + w]
          w += 1
        t += 1
      g += 1
  if nkz > 0
    skz = src_d * capkz
    dkz = dst_d * capkz
    g = 0
    while g < nkz
      k = kzk_buf[skz + g]
      kzk_buf[dkz + g] = k
      t = 0
      while t < k
        si = ((skz + g) * 8 + t) * w_root
        di = ((dkz + g) * 8 + t) * w_root
        w = 0
        while w < fw
          kz_buf[di + w] = kz_buf[si + w]
          w += 1
        t += 1
      g += 1
  0

# ---- Specialized branchless W=3 / W=2 inner prop kernels (small IR for register retention!) ----
# State exchange via ws[265]=nzp, ws[266]=nm, ws[267]=or_top, ws[268]=or_prev.
-> wassat_xa_prop_and2_w3(y_buf, a_buf, b_buf, zu_buf, zv_buf, q, nq, piv_w, piv_b, n2, mp, b2, bz, cap2, capz, ws) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  off0 = b2
  off1 = b2 + cap2
  off2 = b2 + 2 * cap2
  z0 = bz
  z1 = bz + capz
  z2 = bz + 2 * capz
  nzp = ws[265]
  nm = ws[266]
  or_top = ws[267]
  or_prev = ws[268]
  pw0 = 0; pb0 = 0; e0 = 0; e1 = 0; e2 = 0
  if mp == 1
    pw0 = piv_w[0]; pb0 = piv_b[0]; e0 = q[0]; e1 = q[1]; e2 = q[2]
  out2 = 0
  g = 0
  while g < n2
    gy0 = y_buf[off0 + g]; gy1 = y_buf[off1 + g]; gy2 = y_buf[off2 + g]
    ga0 = a_buf[off0 + g]; ga1 = a_buf[off1 + g]; ga2 = a_buf[off2 + g]
    gb0 = b_buf[off0 + g]; gb1 = b_buf[off1 + g]; gb2 = b_buf[off2 + g]
    if mp == 1
      wy = gy2; wa = ga2; wb = gb2
      if pw0 == 0
        wy = gy0; wa = ga0; wb = gb0
      elsif pw0 == 1
        wy = gy1; wa = ga1; wb = gb1
      my = 0 - ((wy >> pb0) & 1)
      ma = 0 - ((wa >> pb0) & 1)
      mb = 0 - ((wb >> pb0) & 1)
      gy0 = gy0 ^ (e0 & my); gy1 = gy1 ^ (e1 & my); gy2 = gy2 ^ (e2 & my)
      ga0 = ga0 ^ (e0 & ma); ga1 = ga1 ^ (e1 & ma); ga2 = ga2 ^ (e2 & ma)
      gb0 = gb0 ^ (e0 & mb); gb1 = gb1 ^ (e1 & mb); gb2 = gb2 ^ (e2 & mb)
    elsif mp > 1
      oy0 = gy0; oy1 = gy1; oy2 = gy2
      oa0 = ga0; oa1 = ga1; oa2 = ga2
      ob0 = gb0; ob1 = gb1; ob2 = gb2
      j = 0
      while j < mp
        pw = piv_w[j]; pb = piv_b[j]; jb = j * 8
        je0 = q[jb]; je1 = q[jb + 1]; je2 = q[jb + 2]
        wy = oy2; wa = oa2; wb = ob2
        if pw == 0
          wy = oy0; wa = oa0; wb = ob0
        elsif pw == 1
          wy = oy1; wa = oa1; wb = ob1
        my = 0 - ((wy >> pb) & 1)
        ma = 0 - ((wa >> pb) & 1)
        mb = 0 - ((wb >> pb) & 1)
        gy0 = gy0 ^ (je0 & my); gy1 = gy1 ^ (je1 & my); gy2 = gy2 ^ (je2 & my)
        ga0 = ga0 ^ (je0 & ma); ga1 = ga1 ^ (je1 & ma); ga2 = ga2 ^ (je2 & ma)
        gb0 = gb0 ^ (je0 & mb); gb1 = gb1 ^ (je1 & mb); gb2 = gb2 ^ (je2 & mb)
        j += 1
    if ga0 != 0 && gb0 != 0 && ga0 != gb0 && gy0 != 0 && gy0 != ga0 && gy0 != gb0 && gy0 != (ga0 ^ gb0)
      y_buf[off0 + out2] = gy0; y_buf[off1 + out2] = gy1; y_buf[off2 + out2] = gy2
      a_buf[off0 + out2] = ga0; a_buf[off1 + out2] = ga1; a_buf[off2 + out2] = ga2
      b_buf[off0 + out2] = gb0; b_buf[off1 + out2] = gb1; b_buf[off2 + out2] = gb2
      or_top = or_top | gy2 | ga2 | gb2
      or_prev = or_prev | gy1 | ga1 | gb1
      out2 += 1
    else
      handled = 0
      ac = (ga0 | ga1 | (ga2 & m62)) == 0
      bc = (gb0 | gb1 | (gb2 & m62)) == 0
      if ac || bc
        if nm < 512
          nb = nm * 8
          if (ac && (ga2 & cbit) == 0) || (bc && (gb2 & cbit) == 0)
            nq[nb] = gy0; nq[nb + 1] = gy1; nq[nb + 2] = gy2
          elsif ac && bc
            nq[nb] = gy0; nq[nb + 1] = gy1; nq[nb + 2] = gy2 ^ cbit
          elsif ac
            nq[nb] = gy0 ^ gb0; nq[nb + 1] = gy1 ^ gb1; nq[nb + 2] = gy2 ^ gb2
          else
            nq[nb] = gy0 ^ ga0; nq[nb + 1] = gy1 ^ ga1; nq[nb + 2] = gy2 ^ ga2
          nm += 1
          handled = 1
      elsif ((ga0 ^ gb0) | (ga1 ^ gb1) | ((ga2 ^ gb2) & m62)) == 0
        if nm < 512
          nb = nm * 8
          if ((ga2 ^ gb2) & cbit) != 0
            nq[nb] = gy0; nq[nb + 1] = gy1; nq[nb + 2] = gy2
          else
            nq[nb] = gy0 ^ ga0; nq[nb + 1] = gy1 ^ ga1; nq[nb + 2] = gy2 ^ ga2
          nm += 1
          handled = 1
      elsif (gy0 | gy1 | (gy2 & m62)) == 0
        if (gy2 & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1; nq[nb + 2] = ga2 ^ cbit
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1; nq[nb + 2] = gb2 ^ cbit
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1; zu_buf[z2 + nzp] = ga2
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1; zv_buf[z2 + nzp] = gb2
          nzp += 1
          handled = 1
      elsif ((gy0 ^ ga0) | (gy1 ^ ga1) | ((gy2 ^ ga2) & m62)) == 0
        if ((gy2 ^ ga2) & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = gy0; nq[nb + 1] = gy1; nq[nb + 2] = gy2
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1; nq[nb + 2] = gb2
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1; zu_buf[z2 + nzp] = ga2
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1; zv_buf[z2 + nzp] = gb2 ^ cbit
          nzp += 1
          handled = 1
      elsif ((gy0 ^ gb0) | (gy1 ^ gb1) | ((gy2 ^ gb2) & m62)) == 0
        if ((gy2 ^ gb2) & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = gy0; nq[nb + 1] = gy1; nq[nb + 2] = gy2
            nm += 1
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1; nq[nb + 2] = ga2
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1; zu_buf[z2 + nzp] = ga2 ^ cbit
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1; zv_buf[z2 + nzp] = gb2
          nzp += 1
          handled = 1
      elsif ((gy0 ^ ga0 ^ gb0) | (gy1 ^ ga1 ^ gb1) | ((gy2 ^ ga2 ^ gb2) & m62)) == 0
        if ((gy2 ^ ga2 ^ gb2) & cbit) == 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1; nq[nb + 2] = ga2
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1; nq[nb + 2] = gb2
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1; zu_buf[z2 + nzp] = ga2 ^ cbit
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1; zv_buf[z2 + nzp] = gb2 ^ cbit
          nzp += 1
          handled = 1
      if handled == 0
        y_buf[off0 + out2] = gy0; y_buf[off1 + out2] = gy1; y_buf[off2 + out2] = gy2
        a_buf[off0 + out2] = ga0; a_buf[off1 + out2] = ga1; a_buf[off2 + out2] = ga2
        b_buf[off0 + out2] = gb0; b_buf[off1 + out2] = gb1; b_buf[off2 + out2] = gb2
        or_top = or_top | gy2 | ga2 | gb2
        or_prev = or_prev | gy1 | ga1 | gb1
        out2 += 1
    g += 1
  ws[265] = nzp; ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
  out2

-> wassat_xa_prop_and2_w2(y_buf, a_buf, b_buf, zu_buf, zv_buf, q, nq, piv_w, piv_b, n2, mp, b2, bz, cap2, capz, ws) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64 i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  off0 = b2
  off1 = b2 + cap2
  z0 = bz
  z1 = bz + capz
  nzp = ws[265]
  nm = ws[266]
  or_top = ws[267]
  or_prev = ws[268]
  pw0 = 0; pb0 = 0; e0 = 0; e1 = 0
  if mp == 1
    pw0 = piv_w[0]; pb0 = piv_b[0]; e0 = q[0]; e1 = q[1]
  out2 = 0
  g = 0
  while g < n2
    gy0 = y_buf[off0 + g]; gy1 = y_buf[off1 + g]
    ga0 = a_buf[off0 + g]; ga1 = a_buf[off1 + g]
    gb0 = b_buf[off0 + g]; gb1 = b_buf[off1 + g]
    if mp == 1
      wy = gy1; wa = ga1; wb = gb1
      if pw0 == 0
        wy = gy0; wa = ga0; wb = gb0
      my = 0 - ((wy >> pb0) & 1)
      ma = 0 - ((wa >> pb0) & 1)
      mb = 0 - ((wb >> pb0) & 1)
      gy0 = gy0 ^ (e0 & my); gy1 = gy1 ^ (e1 & my)
      ga0 = ga0 ^ (e0 & ma); ga1 = ga1 ^ (e1 & ma)
      gb0 = gb0 ^ (e0 & mb); gb1 = gb1 ^ (e1 & mb)
    elsif mp > 1
      oy0 = gy0; oy1 = gy1; oa0 = ga0; oa1 = ga1; ob0 = gb0; ob1 = gb1
      j = 0
      while j < mp
        pw = piv_w[j]; pb = piv_b[j]; jb = j * 8
        je0 = q[jb]; je1 = q[jb + 1]
        wy = oy1; wa = oa1; wb = ob1
        if pw == 0
          wy = oy0; wa = oa0; wb = ob0
        my = 0 - ((wy >> pb) & 1)
        ma = 0 - ((wa >> pb) & 1)
        mb = 0 - ((wb >> pb) & 1)
        gy0 = gy0 ^ (je0 & my); gy1 = gy1 ^ (je1 & my)
        ga0 = ga0 ^ (je0 & ma); ga1 = ga1 ^ (je1 & ma)
        gb0 = gb0 ^ (je0 & mb); gb1 = gb1 ^ (je1 & mb)
        j += 1
    if ga0 != 0 && gb0 != 0 && ga0 != gb0 && gy0 != 0 && gy0 != ga0 && gy0 != gb0 && gy0 != (ga0 ^ gb0)
      y_buf[off0 + out2] = gy0; y_buf[off1 + out2] = gy1
      a_buf[off0 + out2] = ga0; a_buf[off1 + out2] = ga1
      b_buf[off0 + out2] = gb0; b_buf[off1 + out2] = gb1
      or_top = or_top | gy1 | ga1 | gb1
      or_prev = or_prev | gy0 | ga0 | gb0
      out2 += 1
    else
      handled = 0
      ac = (ga0 | (ga1 & m62)) == 0
      bc = (gb0 | (gb1 & m62)) == 0
      if ac || bc
        if nm < 512
          nb = nm * 8
          if (ac && (ga1 & cbit) == 0) || (bc && (gb1 & cbit) == 0)
            nq[nb] = gy0; nq[nb + 1] = gy1
          elsif ac && bc
            nq[nb] = gy0; nq[nb + 1] = gy1 ^ cbit
          elsif ac
            nq[nb] = gy0 ^ gb0; nq[nb + 1] = gy1 ^ gb1
          else
            nq[nb] = gy0 ^ ga0; nq[nb + 1] = gy1 ^ ga1
          nm += 1
          handled = 1
      elsif ((ga0 ^ gb0) | ((ga1 ^ gb1) & m62)) == 0
        if nm < 512
          nb = nm * 8
          if ((ga1 ^ gb1) & cbit) != 0
            nq[nb] = gy0; nq[nb + 1] = gy1
          else
            nq[nb] = gy0 ^ ga0; nq[nb + 1] = gy1 ^ ga1
          nm += 1
          handled = 1
      elsif (gy0 | (gy1 & m62)) == 0
        if (gy1 & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1 ^ cbit
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1 ^ cbit
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1
          nzp += 1
          handled = 1
      elsif ((gy0 ^ ga0) | ((gy1 ^ ga1) & m62)) == 0
        if ((gy1 ^ ga1) & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = gy0; nq[nb + 1] = gy1
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1 ^ cbit
          nzp += 1
          handled = 1
      elsif ((gy0 ^ gb0) | ((gy1 ^ gb1) & m62)) == 0
        if ((gy1 ^ gb1) & cbit) != 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = gy0; nq[nb + 1] = gy1
            nm += 1
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1 ^ cbit
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1
          nzp += 1
          handled = 1
      elsif ((gy0 ^ ga0 ^ gb0) | ((gy1 ^ ga1 ^ gb1) & m62)) == 0
        if ((gy1 ^ ga1 ^ gb1) & cbit) == 0
          if nm + 2 <= 512
            nb = nm * 8
            nq[nb] = ga0; nq[nb + 1] = ga1
            nm += 1
            nb = nm * 8
            nq[nb] = gb0; nq[nb + 1] = gb1
            nm += 1
            handled = 1
        elsif nzp < capz
          zu_buf[z0 + nzp] = ga0; zu_buf[z1 + nzp] = ga1 ^ cbit
          zv_buf[z0 + nzp] = gb0; zv_buf[z1 + nzp] = gb1 ^ cbit
          nzp += 1
          handled = 1
      if handled == 0
        y_buf[off0 + out2] = gy0; y_buf[off1 + out2] = gy1
        a_buf[off0 + out2] = ga0; a_buf[off1 + out2] = ga1
        b_buf[off0 + out2] = gb0; b_buf[off1 + out2] = gb1
        or_top = or_top | gy1 | ga1 | gb1
        or_prev = or_prev | gy0 | ga0 | gb0
        out2 += 1
    g += 1
  ws[265] = nzp; ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
  out2

-> wassat_xa_prop_zp_w3(zu_buf, zv_buf, q, nq, piv_w, piv_b, nzp, orig_nzp, mp, bz, capz, ws) (i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  z0 = bz; z1 = bz + capz; z2 = bz + 2 * capz
  nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
  pw0 = 0; pb0 = 0; e0 = 0; e1 = 0; e2 = 0
  if mp == 1
    pw0 = piv_w[0]; pb0 = piv_b[0]; e0 = q[0]; e1 = q[1]; e2 = q[2]
  outz = 0
  g = 0
  while g < nzp
    u0 = zu_buf[z0 + g]; u1 = zu_buf[z1 + g]; u2 = zu_buf[z2 + g]
    v0 = zv_buf[z0 + g]; v1 = zv_buf[z1 + g]; v2 = zv_buf[z2 + g]
    if g < orig_nzp
      if mp == 1
        wu = u2; wv = v2
        if pw0 == 0
          wu = u0; wv = v0
        elsif pw0 == 1
          wu = u1; wv = v1
        mu = 0 - ((wu >> pb0) & 1)
        mv = 0 - ((wv >> pb0) & 1)
        u0 = u0 ^ (e0 & mu); u1 = u1 ^ (e1 & mu); u2 = u2 ^ (e2 & mu)
        v0 = v0 ^ (e0 & mv); v1 = v1 ^ (e1 & mv); v2 = v2 ^ (e2 & mv)
      elsif mp > 1
        ou0 = u0; ou1 = u1; ou2 = u2; ov0 = v0; ov1 = v1; ov2 = v2
        j = 0
        while j < mp
          pw = piv_w[j]; pb = piv_b[j]; jb = j * 8
          je0 = q[jb]; je1 = q[jb + 1]; je2 = q[jb + 2]
          wu = ou2; wv = ov2
          if pw == 0
            wu = ou0; wv = ov0
          elsif pw == 1
            wu = ou1; wv = ov1
          mu = 0 - ((wu >> pb) & 1)
          mv = 0 - ((wv >> pb) & 1)
          u0 = u0 ^ (je0 & mu); u1 = u1 ^ (je1 & mu); u2 = u2 ^ (je2 & mu)
          v0 = v0 ^ (je0 & mv); v1 = v1 ^ (je1 & mv); v2 = v2 ^ (je2 & mv)
          j += 1
    if u0 != 0 && v0 != 0 && u0 != v0
      zu_buf[z0 + outz] = u0; zu_buf[z1 + outz] = u1; zu_buf[z2 + outz] = u2
      zv_buf[z0 + outz] = v0; zv_buf[z1 + outz] = v1; zv_buf[z2 + outz] = v2
      or_top = or_top | u2 | v2; or_prev = or_prev | u1 | v1
      outz += 1
    else
      keep_z = 0
      uc = (u0 | u1 | (u2 & m62)) == 0
      vc = (v0 | v1 | (v2 & m62)) == 0
      if uc || vc
        if (uc && (u2 & cbit) == 0) || (vc && (v2 & cbit) == 0)
          g += 1
          next
        return 0 - 1 if uc && vc
        if nm < 512
          nb = nm * 8
          if uc
            nq[nb] = v0; nq[nb + 1] = v1; nq[nb + 2] = v2
          else
            nq[nb] = u0; nq[nb + 1] = u1; nq[nb + 2] = u2
          nm += 1
        else
          keep_z = 1
      elsif ((u0 ^ v0) | (u1 ^ v1) | ((u2 ^ v2) & m62)) == 0
        if ((u2 ^ v2) & cbit) == 0
          if nm < 512
            nb = nm * 8
            nq[nb] = u0; nq[nb + 1] = u1; nq[nb + 2] = u2
            nm += 1
          else
            keep_z = 1
      else
        keep_z = 1
      if keep_z == 1
        zu_buf[z0 + outz] = u0; zu_buf[z1 + outz] = u1; zu_buf[z2 + outz] = u2
        zv_buf[z0 + outz] = v0; zv_buf[z1 + outz] = v1; zv_buf[z2 + outz] = v2
        or_top = or_top | u2 | v2; or_prev = or_prev | u1 | v1
        outz += 1
    g += 1
  ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
  outz

-> wassat_xa_prop_zp_w2(zu_buf, zv_buf, q, nq, piv_w, piv_b, nzp, orig_nzp, mp, bz, capz, ws) (i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  z0 = bz; z1 = bz + capz
  nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
  pw0 = 0; pb0 = 0; e0 = 0; e1 = 0
  if mp == 1
    pw0 = piv_w[0]; pb0 = piv_b[0]; e0 = q[0]; e1 = q[1]
  outz = 0
  g = 0
  while g < nzp
    u0 = zu_buf[z0 + g]; u1 = zu_buf[z1 + g]
    v0 = zv_buf[z0 + g]; v1 = zv_buf[z1 + g]
    if g < orig_nzp
      if mp == 1
        wu = u1; wv = v1
        if pw0 == 0
          wu = u0; wv = v0
        mu = 0 - ((wu >> pb0) & 1)
        mv = 0 - ((wv >> pb0) & 1)
        u0 = u0 ^ (e0 & mu); u1 = u1 ^ (e1 & mu)
        v0 = v0 ^ (e0 & mv); v1 = v1 ^ (e1 & mv)
      elsif mp > 1
        ou0 = u0; ou1 = u1; ov0 = v0; ov1 = v1
        j = 0
        while j < mp
          pw = piv_w[j]; pb = piv_b[j]; jb = j * 8
          je0 = q[jb]; je1 = q[jb + 1]
          wu = ou1; wv = ov1
          if pw == 0
            wu = ou0; wv = ov0
          mu = 0 - ((wu >> pb) & 1)
          mv = 0 - ((wv >> pb) & 1)
          u0 = u0 ^ (je0 & mu); u1 = u1 ^ (je1 & mu)
          v0 = v0 ^ (je0 & mv); v1 = v1 ^ (je1 & mv)
          j += 1
    if u0 != 0 && v0 != 0 && u0 != v0
      zu_buf[z0 + outz] = u0; zu_buf[z1 + outz] = u1
      zv_buf[z0 + outz] = v0; zv_buf[z1 + outz] = v1
      or_top = or_top | u1 | v1; or_prev = or_prev | u0 | v0
      outz += 1
    else
      keep_z = 0
      uc = (u0 | (u1 & m62)) == 0
      vc = (v0 | (v1 & m62)) == 0
      if uc || vc
        if (uc && (u1 & cbit) == 0) || (vc && (v1 & cbit) == 0)
          g += 1
          next
        return 0 - 1 if uc && vc
        if nm < 512
          nb = nm * 8
          if uc
            nq[nb] = v0; nq[nb + 1] = v1
          else
            nq[nb] = u0; nq[nb + 1] = u1
          nm += 1
        else
          keep_z = 1
      elsif ((u0 ^ v0) | ((u1 ^ v1) & m62)) == 0
        if ((u1 ^ v1) & cbit) == 0
          if nm < 512
            nb = nm * 8
            nq[nb] = u0; nq[nb + 1] = u1
            nm += 1
          else
            keep_z = 1
      else
        keep_z = 1
      if keep_z == 1
        zu_buf[z0 + outz] = u0; zu_buf[z1 + outz] = u1
        zv_buf[z0 + outz] = v0; zv_buf[z1 + outz] = v1
        or_top = or_top | u1 | v1; or_prev = or_prev | u0 | v0
        outz += 1
    g += 1
  ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
  outz

# ---- Fused Batch-RREF substitution + complete 13-row classifier + zero-slab + k-gates + safe narrowing ----
# Mutates frame d in place; init_m >= 0 equations in q (if init_m == 0, runs one root classify pass).
# Scratch layout in ws (i64[272]): 0:gy, 8:ga, 16:gb, 24:oy, 32:oa, 40:ob, 48:kins(64), 112:okins(64), 176:krem(64).
# Returns 1 = consistent, 0 = UNSAT!
-> wassat_xa_batch_prop(d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, init_m, record_tr, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) (i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[] i64[] i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  m = init_m
  first_pass = 0
  if init_m == 0
    first_pass = 1

  while m > 0 || first_pass == 1
    fw = f_w[d]
    mp = 0
    if m > 0
      mp = wassat_xa_batch_rref(fw, q, m, piv_w, piv_b, piv_m)
      return 0 if mp < 0
      if mp == 0 && first_pass == 0
        break
      if record_tr == 1
        j = 0
        while j < mp
          wassat_xa_push_trail(tr_pw, tr_pb, tr_eq, tr_len_arr, w_root, fw, piv_w[j], piv_b[j], q, j * 8)
          j += 1
      f_elim[d] += mp
    first_pass = 0
    nm = 0
    demoted = 0
    or_top = 0 ## i64
    or_prev = 0 ## i64
    b2 = d * w_root * cap2
    bz = d * w_root * capz
    orig_nzp = f_nzp[d]

    # 1. Fused pass over 2-AND SoA slab!
    n2 = f_n2[d]
    out2 = 0
    if fw == 3
      ws[265] = orig_nzp; ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
      out2 = wassat_xa_prop_and2_w3(y_buf, a_buf, b_buf, zu_buf, zv_buf, q, nq, piv_w, piv_b, n2, mp, b2, bz, cap2, capz, ws)
      f_nzp[d] = ws[265]; nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
    elsif fw == 2
      ws[265] = orig_nzp; ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
      out2 = wassat_xa_prop_and2_w2(y_buf, a_buf, b_buf, zu_buf, zv_buf, q, nq, piv_w, piv_b, n2, mp, b2, bz, cap2, capz, ws)
      f_nzp[d] = ws[265]; nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
    else
      # Generic fw (covers fw == 1 and fw == 4..8 cleanly)
      top = fw - 1
      g = 0
      while g < n2
        w = 0
        while w < fw
          v = y_buf[b2 + w * cap2 + g]; ws[w] = v; ws[24 + w] = v
          v = a_buf[b2 + w * cap2 + g]; ws[8 + w] = v; ws[32 + w] = v
          v = b_buf[b2 + w * cap2 + g]; ws[16 + w] = v; ws[40 + w] = v
          w += 1
        j = 0
        while j < mp
          pw = piv_w[j]; pm = piv_m[j]; jb = j * 8
          if (ws[24 + pw] & pm) != 0
            w = 0
            while w < fw
              ws[w] = ws[w] ^ q[jb + w]
              w += 1
          if (ws[32 + pw] & pm) != 0
            w = 0
            while w < fw
              ws[8 + w] = ws[8 + w] ^ q[jb + w]
              w += 1
          if (ws[40 + pw] & pm) != 0
            w = 0
            while w < fw
              ws[16 + w] = ws[16 + w] ^ q[jb + w]
              w += 1
          j += 1
        da = 0; db = 0; dab = 0; dy = 0; dya = 0; dyb = 0; dyab = 0
        w = 0
        while w < fw
          mk = m63
          if w == top
            mk = m62
          da = da | (ws[8 + w] & mk)
          db = db | (ws[16 + w] & mk)
          dab = dab | ((ws[8 + w] ^ ws[16 + w]) & mk)
          dy = dy | (ws[w] & mk)
          dya = dya | ((ws[w] ^ ws[8 + w]) & mk)
          dyb = dyb | ((ws[w] ^ ws[16 + w]) & mk)
          dyab = dyab | ((ws[w] ^ ws[8 + w] ^ ws[16 + w]) & mk)
          w += 1
        handled = 0
        if da == 0 || db == 0
          if nm < 512
            nb = nm * 8
            if (da == 0 && (ws[8 + top] & cbit) == 0) || (db == 0 && (ws[16 + top] & cbit) == 0)
              w = 0
              while w < fw
                nq[nb + w] = ws[w]
                w += 1
            elsif da == 0 && db == 0
              w = 0
              while w < fw
                nq[nb + w] = ws[w]
                w += 1
              nq[nb + top] = nq[nb + top] ^ cbit
            elsif da == 0
              w = 0
              while w < fw
                nq[nb + w] = ws[w] ^ ws[16 + w]
                w += 1
            else
              w = 0
              while w < fw
                nq[nb + w] = ws[w] ^ ws[8 + w]
                w += 1
            nm += 1
            handled = 1
        elsif dab == 0
          if nm < 512
            nb = nm * 8
            if ((ws[8 + top] ^ ws[16 + top]) & cbit) != 0
              w = 0
              while w < fw
                nq[nb + w] = ws[w]
                w += 1
            else
              w = 0
              while w < fw
                nq[nb + w] = ws[w] ^ ws[8 + w]
                w += 1
            nm += 1
            handled = 1
        elsif dy == 0
          if (ws[top] & cbit) != 0
            if nm + 2 <= 512
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[8 + w]
                w += 1
              nq[nb + top] = nq[nb + top] ^ cbit
              nm += 1
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[16 + w]
                w += 1
              nq[nb + top] = nq[nb + top] ^ cbit
              nm += 1
              handled = 1
          elsif f_nzp[d] < capz
            zi = f_nzp[d]; f_nzp[d] = zi + 1
            w = 0
            while w < fw
              zu_buf[bz + w * capz + zi] = ws[8 + w]
              zv_buf[bz + w * capz + zi] = ws[16 + w]
              w += 1
            handled = 1
        elsif dya == 0
          if ((ws[top] ^ ws[8 + top]) & cbit) != 0
            if nm + 2 <= 512
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[w]
                w += 1
              nm += 1
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[16 + w]
                w += 1
              nm += 1
              handled = 1
          elsif f_nzp[d] < capz
            zi = f_nzp[d]; f_nzp[d] = zi + 1
            w = 0
            while w < fw
              zu_buf[bz + w * capz + zi] = ws[8 + w]
              zv_buf[bz + w * capz + zi] = ws[16 + w]
              w += 1
            zv_buf[bz + top * capz + zi] = zv_buf[bz + top * capz + zi] ^ cbit
            handled = 1
        elsif dyb == 0
          if ((ws[top] ^ ws[16 + top]) & cbit) != 0
            if nm + 2 <= 512
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[w]
                w += 1
              nm += 1
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[8 + w]
                w += 1
              nm += 1
              handled = 1
          elsif f_nzp[d] < capz
            zi = f_nzp[d]; f_nzp[d] = zi + 1
            w = 0
            while w < fw
              zu_buf[bz + w * capz + zi] = ws[8 + w]
              zv_buf[bz + w * capz + zi] = ws[16 + w]
              w += 1
            zu_buf[bz + top * capz + zi] = zu_buf[bz + top * capz + zi] ^ cbit
            handled = 1
        elsif dyab == 0
          if ((ws[top] ^ ws[8 + top] ^ ws[16 + top]) & cbit) == 0
            if nm + 2 <= 512
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[8 + w]
                w += 1
              nm += 1
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[16 + w]
                w += 1
              nm += 1
              handled = 1
          elsif f_nzp[d] < capz
            zi = f_nzp[d]; f_nzp[d] = zi + 1
            w = 0
            while w < fw
              zu_buf[bz + w * capz + zi] = ws[8 + w]
              zv_buf[bz + w * capz + zi] = ws[16 + w]
              w += 1
            zu_buf[bz + top * capz + zi] = zu_buf[bz + top * capz + zi] ^ cbit
            zv_buf[bz + top * capz + zi] = zv_buf[bz + top * capz + zi] ^ cbit
            handled = 1
        if handled == 0
          w = 0
          while w < fw
            y_buf[b2 + w * cap2 + out2] = ws[w]
            a_buf[b2 + w * cap2 + out2] = ws[8 + w]
            b_buf[b2 + w * cap2 + out2] = ws[16 + w]
            w += 1
          or_top = or_top | ws[top] | ws[8 + top] | ws[16 + top]
          or_prev = or_prev | ws[top - 1] | ws[8 + top - 1] | ws[16 + top - 1] if fw >= 2
          out2 += 1
        g += 1
    f_n2[d] = out2

    # 2. Fused pass over dedicated 2W zero-gate slab (0 = u & v)
    # Zero-gates at g >= orig_nzp were appended in Step 1 already reduced by q[0..mp-1].
    nzp = f_nzp[d]
    outz = 0
    top = fw - 1
    if fw == 3
      ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
      outz = wassat_xa_prop_zp_w3(zu_buf, zv_buf, q, nq, piv_w, piv_b, nzp, orig_nzp, mp, bz, capz, ws)
      return 0 if outz < 0
      nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
    elsif fw == 2
      ws[266] = nm; ws[267] = or_top; ws[268] = or_prev
      outz = wassat_xa_prop_zp_w2(zu_buf, zv_buf, q, nq, piv_w, piv_b, nzp, orig_nzp, mp, bz, capz, ws)
      return 0 if outz < 0
      nm = ws[266]; or_top = ws[267]; or_prev = ws[268]
    else
      g = 0
      while g < nzp
        w = 0
        while w < fw
          v = zu_buf[bz + w * capz + g]; ws[8 + w] = v; ws[32 + w] = v
          v = zv_buf[bz + w * capz + g]; ws[16 + w] = v; ws[40 + w] = v
          w += 1
        if g < orig_nzp
          j = 0
          while j < mp
            pw = piv_w[j]; pm = piv_m[j]; jb = j * 8
            if (ws[32 + pw] & pm) != 0
              w = 0
              while w < fw
                ws[8 + w] = ws[8 + w] ^ q[jb + w]
                w += 1
            if (ws[40 + pw] & pm) != 0
              w = 0
              while w < fw
                ws[16 + w] = ws[16 + w] ^ q[jb + w]
                w += 1
            j += 1
        du = 0; dv = 0; duv = 0
        w = 0
        while w < fw
          mk = m63
          if w == top
            mk = m62
          du = du | (ws[8 + w] & mk)
          dv = dv | (ws[16 + w] & mk)
          duv = duv | ((ws[8 + w] ^ ws[16 + w]) & mk)
          w += 1
        keep_z = 0
        if du == 0 || dv == 0
          if (du == 0 && (ws[8 + top] & cbit) == 0) || (dv == 0 && (ws[16 + top] & cbit) == 0)
            g += 1
            next
          return 0 if du == 0 && dv == 0 # 1 & 1 = 0 UNSAT!
          if nm < 512
            nb = nm * 8
            if du == 0
              w = 0
              while w < fw
                nq[nb + w] = ws[16 + w]
                w += 1
            else
              w = 0
              while w < fw
                nq[nb + w] = ws[8 + w]
                w += 1
            nm += 1
          else
            keep_z = 1
        elsif duv == 0
          if ((ws[8 + top] ^ ws[16 + top]) & cbit) == 0
            if nm < 512
              nb = nm * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[8 + w]
                w += 1
              nm += 1
            else
              keep_z = 1
        else
          keep_z = 1
        if keep_z == 1
          w = 0
          while w < fw
            zu_buf[bz + w * capz + outz] = ws[8 + w]
            zv_buf[bz + w * capz + outz] = ws[16 + w]
            w += 1
          or_top = or_top | ws[8 + top] | ws[16 + top]
          or_prev = or_prev | ws[8 + top - 1] | ws[16 + top - 1] if fw >= 2
          outz += 1
        g += 1
    f_nzp[d] = outz

    # 3. Fused pass over k>=3 AND gates (with dedup, complement, Y==1, Y==l_i, Y==~l_i)
    orig_nkz = f_nkz[d]
    nk = f_nk[d]
    outk = 0
    bk = d * capk
    g = 0
    while g < nk
      k = kk_buf[bk + g]
      sy = (bk + g) * w_root
      w = 0
      while w < fw
        v = ky_buf[sy + w]; ws[w] = v; ws[24 + w] = v
        w += 1
      t = 0
      while t < k
        si = ((bk + g) * 4 + t) * w_root
        w = 0
        while w < fw
          v = kin_buf[si + w]; ws[48 + t * 8 + w] = v; ws[112 + t * 8 + w] = v
          w += 1
        t += 1
      j = 0
      while j < mp
        pw = piv_w[j]; pm = piv_m[j]; jb = j * 8
        if (ws[24 + pw] & pm) != 0
          w = 0
          while w < fw
            ws[w] = ws[w] ^ q[jb + w]
            w += 1
        t = 0
        while t < k
          tb = t * 8
          if (ws[112 + tb + pw] & pm) != 0
            w = 0
            while w < fw
              ws[48 + tb + w] = ws[48 + tb + w] ^ q[jb + w]
              w += 1
          t += 1
        j += 1
      has0 = 0
      nr = 0
      t = 0
      while t < k && has0 == 0
        tb = t * 8
        dt = 0
        w = 0
        while w < fw
          mk = m63
          if w == top
            mk = m62
          dt = dt | (ws[48 + tb + w] & mk)
          w += 1
        if dt == 0
          has0 = 1 if (ws[48 + tb + top] & cbit) == 0
        else
          dup = 0
          r = 0
          while r < nr
            rb = r * 8
            dd = 0
            w = 0
            while w < fw
              mk = m63
              if w == top
                mk = m62
              dd = dd | ((ws[48 + tb + w] ^ ws[176 + rb + w]) & mk)
              w += 1
            if dd == 0
              has0 = 1 if ((ws[48 + tb + top] ^ ws[176 + rb + top]) & cbit) != 0
              dup = 1
              break
            r += 1
          if dup == 0 && has0 == 0
            rb = nr * 8
            w = 0
            while w < fw
              ws[176 + rb + w] = ws[48 + tb + w]
              w += 1
            nr += 1
        t += 1
      keep_k = 0
      if has0 == 1
        if nm < 512
          nb = nm * 8
          w = 0
          while w < fw
            nq[nb + w] = ws[w]
            w += 1
          nm += 1
        else
          keep_k = 1
      elsif nr == 0
        if nm < 512
          nb = nm * 8
          w = 0
          while w < fw
            nq[nb + w] = ws[w]
            w += 1
          nq[nb + top] = nq[nb + top] ^ cbit
          nm += 1
        else
          keep_k = 1
      elsif nr == 1
        if nm < 512
          nb = nm * 8
          w = 0
          while w < fw
            nq[nb + w] = ws[w] ^ ws[176 + w]
            w += 1
          nm += 1
        else
          keep_k = 1
      elsif nr == 2 && f_n2[d] < cap2
        i2 = f_n2[d]; f_n2[d] = i2 + 1
        w = 0
        while w < fw
          y_buf[b2 + w * cap2 + i2] = ws[w]
          a_buf[b2 + w * cap2 + i2] = ws[176 + w]
          b_buf[b2 + w * cap2 + i2] = ws[176 + 8 + w]
          w += 1
        demoted = 1
      else
        dy = 0
        w = 0
        while w < fw
          mk = m63
          if w == top
            mk = m62
          dy = dy | (ws[w] & mk)
          w += 1
        if dy == 0 && (ws[top] & cbit) != 0
          if nm + nr <= 512
            r = 0
            while r < nr
              nb = nm * 8; rb = r * 8
              w = 0
              while w < fw
                nq[nb + w] = ws[176 + rb + w]
                w += 1
              nq[nb + top] = nq[nb + top] ^ cbit
              nm += 1
              r += 1
          else
            keep_k = 1
        elsif dy == 0 && f_nkz[d] < capkz
          zi = f_nkz[d]; f_nkz[d] = zi + 1
          kzk_buf[d * capkz + zi] = nr
          r = 0
          while r < nr
            rb = r * 8; di = ((d * capkz + zi) * 8 + r) * w_root
            w = 0
            while w < fw
              kz_buf[di + w] = ws[176 + rb + w]
              w += 1
            r += 1
        else
          hit_y = 0 - 1
          hit_neg = 0
          r = 0
          while r < nr
            rb = r * 8
            dd = 0
            w = 0
            while w < fw
              mk = m63
              if w == top
                mk = m62
              dd = dd | ((ws[w] ^ ws[176 + rb + w]) & mk)
              w += 1
            if dd == 0
              hit_y = r
              hit_neg = 0
              if ((ws[top] ^ ws[176 + rb + top]) & cbit) != 0
                hit_neg = 1
              break
            r += 1
          has_cap_neg = 0
          if nr - 1 == 2
            if f_nzp[d] < capz
              has_cap_neg = 1
          else
            if f_nkz[d] < capkz
              has_cap_neg = 1
          if hit_y >= 0 && hit_neg == 0 && f_nzp[d] + (nr - 1) <= capz
            hb = hit_y * 8
            r = 0
            while r < nr
              if r != hit_y
                rb = r * 8
                zi = f_nzp[d]; f_nzp[d] = zi + 1
                w = 0
                while w < fw
                  zu_buf[bz + w * capz + zi] = ws[176 + hb + w]
                  zv_buf[bz + w * capz + zi] = ws[176 + rb + w]
                  w += 1
                zv_buf[bz + top * capz + zi] = zv_buf[bz + top * capz + zi] ^ cbit
              r += 1
            demoted = 1
          elsif hit_y >= 0 && hit_neg == 1 && nm < 512 && has_cap_neg == 1
            nb = nm * 8
            w = 0
            while w < fw
              nq[nb + w] = ws[w]
              w += 1
            nm += 1
            if nr - 1 == 2
              zi = f_nzp[d]; f_nzp[d] = zi + 1
              first_o = 0 - 1; second_o = 0 - 1
              r = 0
              while r < nr
                if r != hit_y
                  if first_o < 0
                    first_o = r
                  else
                    second_o = r
                r += 1
              fb = first_o * 8; sb = second_o * 8
              w = 0
              while w < fw
                zu_buf[bz + w * capz + zi] = ws[176 + fb + w]
                zv_buf[bz + w * capz + zi] = ws[176 + sb + w]
                w += 1
              demoted = 1
            else
              zi = f_nkz[d]; f_nkz[d] = zi + 1
              kzk_buf[d * capkz + zi] = nr - 1
              pos = 0
              r = 0
              while r < nr
                if r != hit_y
                  rb = r * 8; di = ((d * capkz + zi) * 8 + pos) * w_root
                  w = 0
                  while w < fw
                    kz_buf[di + w] = ws[176 + rb + w]
                    w += 1
                  pos += 1
                r += 1
          else
            keep_k = 1
      if keep_k == 1
        # If batch was full during has0/nr==0/nr==1, preserve original reduced k-gate safely
        save_nr = k
        src_off = 48
        if nr >= 2
          save_nr = nr
          src_off = 176
        kk_buf[bk + outk] = save_nr
        dy_off = (bk + outk) * w_root
        w = 0
        while w < fw
          ky_buf[dy_off + w] = ws[w]
          w += 1
        or_top = or_top | ws[top]
        or_prev = or_prev | ws[top - 1] if fw >= 2
        r = 0
        while r < save_nr
          rb = r * 8; di = ((bk + outk) * 4 + r) * w_root
          w = 0
          while w < fw
            kin_buf[di + w] = ws[src_off + rb + w]
            w += 1
          or_top = or_top | ws[src_off + rb + top]
          or_prev = or_prev | ws[src_off + rb + top - 1] if fw >= 2
          r += 1
        outk += 1
      g += 1
    f_nk[d] = outk

    # 4. Fused pass over k>=3 zero-gates (0 = l_0 & ... & l_{k-1}, exact residuals!)
    nkz = f_nkz[d]
    outkz = 0
    bkz = d * capkz
    g = 0
    while g < nkz
      k = kzk_buf[bkz + g]
      t = 0
      while t < k
        si = ((bkz + g) * 8 + t) * w_root
        w = 0
        while w < fw
          v = kz_buf[si + w]; ws[48 + t * 8 + w] = v; ws[112 + t * 8 + w] = v
          w += 1
        t += 1
      if g < orig_nkz
        j = 0
        while j < mp
          pw = piv_w[j]; pm = piv_m[j]; jb = j * 8
          t = 0
          while t < k
            tb = t * 8
            if (ws[112 + tb + pw] & pm) != 0
              w = 0
              while w < fw
                ws[48 + tb + w] = ws[48 + tb + w] ^ q[jb + w]
                w += 1
            t += 1
          j += 1
      sat_z = 0
      nr = 0
      t = 0
      while t < k && sat_z == 0
        tb = t * 8
        dt = 0
        w = 0
        while w < fw
          mk = m63
          if w == top
            mk = m62
          dt = dt | (ws[48 + tb + w] & mk)
          w += 1
        if dt == 0
          sat_z = 1 if (ws[48 + tb + top] & cbit) == 0
        else
          dup = 0
          r = 0
          while r < nr
            rb = r * 8
            dd = 0
            w = 0
            while w < fw
              mk = m63
              if w == top
                mk = m62
              dd = dd | ((ws[48 + tb + w] ^ ws[176 + rb + w]) & mk)
              w += 1
            if dd == 0
              sat_z = 1 if ((ws[48 + tb + top] ^ ws[176 + rb + top]) & cbit) != 0
              dup = 1
              break
            r += 1
          if dup == 0 && sat_z == 0
            rb = nr * 8
            w = 0
            while w < fw
              ws[176 + rb + w] = ws[48 + tb + w]
              w += 1
            nr += 1
        t += 1
      if sat_z == 0
        return 0 if nr == 0 # all inputs == 1 -> 0 = 1 UNSAT!
        keep_kz = 0
        if nr == 1
          if nm < 512
            nb = nm * 8
            w = 0
            while w < fw
              nq[nb + w] = ws[176 + w]
              w += 1
            nm += 1
          else
            keep_kz = 1
        elsif nr == 2 && f_nzp[d] < capz
          zi = f_nzp[d]; f_nzp[d] = zi + 1
          w = 0
          while w < fw
            zu_buf[bz + w * capz + zi] = ws[176 + w]
            zv_buf[bz + w * capz + zi] = ws[176 + 8 + w]
            w += 1
          demoted = 1
        else
          keep_kz = 1
        if keep_kz == 1
          kzk_buf[bkz + outkz] = nr
          r = 0
          while r < nr
            rb = r * 8; di = ((bkz + outkz) * 8 + r) * w_root
            w = 0
            while w < fw
              kz_buf[di + w] = ws[176 + rb + w]
              w += 1
            or_top = or_top | ws[176 + rb + top]
            or_prev = or_prev | ws[176 + rb + top - 1] if fw >= 2
            r += 1
          outkz += 1
      g += 1
    f_nkz[d] = outkz

    if nm == 0 && demoted == 1
      m = 0
      first_pass = 1
      next

    if nm == 0
      # Safe width narrowing (guard non-empty frame + BOTH or_top var bits AND bit 62 of word W-2!)
      if f_n2[d] > 0 || f_nzp[d] > 0 || f_nk[d] > 0 || f_nkz[d] > 0
        while f_w[d] > 1 && (or_top & m62) == 0 && (or_prev & cbit) == 0
          old_w = f_w[d]
          new_w = old_w - 1
          stats[3] += 1 if old_w == 3
          stats[4] += 1 if old_w == 2
          g = 0
          while g < f_n2[d]
            y_buf[b2 + (new_w - 1) * cap2 + g] = y_buf[b2 + (new_w - 1) * cap2 + g] | y_buf[b2 + (old_w - 1) * cap2 + g]
            a_buf[b2 + (new_w - 1) * cap2 + g] = a_buf[b2 + (new_w - 1) * cap2 + g] | a_buf[b2 + (old_w - 1) * cap2 + g]
            b_buf[b2 + (new_w - 1) * cap2 + g] = b_buf[b2 + (new_w - 1) * cap2 + g] | b_buf[b2 + (old_w - 1) * cap2 + g]
            g += 1
          g = 0
          while g < f_nzp[d]
            zu_buf[bz + (new_w - 1) * capz + g] = zu_buf[bz + (new_w - 1) * capz + g] | zu_buf[bz + (old_w - 1) * capz + g]
            zv_buf[bz + (new_w - 1) * capz + g] = zv_buf[bz + (new_w - 1) * capz + g] | zv_buf[bz + (old_w - 1) * capz + g]
            g += 1
          g = 0
          while g < f_nk[d]
            sy = (bk + g) * w_root
            ky_buf[sy + new_w - 1] = ky_buf[sy + new_w - 1] | ky_buf[sy + old_w - 1]
            t = 0
            while t < kk_buf[bk + g]
              si = ((bk + g) * 4 + t) * w_root
              kin_buf[si + new_w - 1] = kin_buf[si + new_w - 1] | kin_buf[si + old_w - 1]
              t += 1
            g += 1
          g = 0
          while g < f_nkz[d]
            t = 0
            while t < kzk_buf[bkz + g]
              si = ((bkz + g) * 8 + t) * w_root
              kz_buf[si + new_w - 1] = kz_buf[si + new_w - 1] | kz_buf[si + old_w - 1]
              t += 1
            g += 1
          f_w[d] = new_w
          if new_w > 1
            or_top = 0; or_prev = 0
            g = 0
            while g < f_n2[d]
              or_top = or_top | y_buf[b2 + (new_w - 1) * cap2 + g] | a_buf[b2 + (new_w - 1) * cap2 + g] | b_buf[b2 + (new_w - 1) * cap2 + g]
              or_prev = or_prev | y_buf[b2 + (new_w - 2) * cap2 + g] | a_buf[b2 + (new_w - 2) * cap2 + g] | b_buf[b2 + (new_w - 2) * cap2 + g]
              g += 1
            g = 0
            while g < f_nzp[d]
              or_top = or_top | zu_buf[bz + (new_w - 1) * capz + g] | zv_buf[bz + (new_w - 1) * capz + g]
              or_prev = or_prev | zu_buf[bz + (new_w - 2) * capz + g] | zv_buf[bz + (new_w - 2) * capz + g]
              g += 1
            g = 0
            while g < f_nk[d]
              sy = (bk + g) * w_root
              or_top = or_top | ky_buf[sy + new_w - 1]
              or_prev = or_prev | ky_buf[sy + new_w - 2]
              t = 0
              while t < kk_buf[bk + g]
                si = ((bk + g) * 4 + t) * w_root
                or_top = or_top | kin_buf[si + new_w - 1]
                or_prev = or_prev | kin_buf[si + new_w - 2]
                t += 1
              g += 1
            g = 0
            while g < f_nkz[d]
              t = 0
              while t < kzk_buf[bkz + g]
                si = ((bkz + g) * 8 + t) * w_root
                or_top = or_top | kz_buf[si + new_w - 1]
                or_prev = or_prev | kz_buf[si + new_w - 2]
                t += 1
              g += 1
      break
    m = nm
    i = 0
    while i < m
      ib = i * 8
      w = 0
      while w < fw
        q[ib + w] = nq[ib + w]
        w += 1
      i += 1
  1

# ---- Zero-copy Span-Kill candidate collector (hA, hB, hA^hB + zero-slab + k-gates) ----
# Uses ws[240..247]:va, ws[248..255]:vb, ws[256..263]:vab, ws[264]:used_cnt (zero heap allocations).
-> wassat_xa_insert_cand(fp, ws, v_off, fw, wt, gen, hgen, htag, hcnt, hform, hslots) (i64 i64[] i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  nz = 0 ## i64
  w = 0
  while w < fw
    mk = m63
    if w == fw - 1
      mk = m62
    nz = nz | (ws[v_off + w] & mk)
    w += 1
  return 0 if nz == 0
  sl = wassat_xa_slot1024(fp)
  steps = 0
  while hgen[sl] == gen && htag[sl] != fp && steps < 64
    sl = (sl + 1) & 1023
    steps += 1
  return 0 if steps >= 64
  if hgen[sl] != gen
    idx = ws[264]
    return 0 if idx >= 1024
    hgen[sl] = gen
    htag[sl] = fp
    hcnt[sl] = wt
    ws[264] = idx + 1
    hslots[idx] = sl
    hb = sl * 8
    w = 0
    while w < fw
      hform[hb + w] = ws[v_off + w]
      w += 1
    hform[hb + fw - 1] = hform[hb + fw - 1] & m62
  else
    hcnt[sl] += wt
  0

-> wassat_xa_insert_cand3(fp, v0, v1, v2, wt, gen, hgen, htag, hcnt, hform, hslots, ws) (i64 i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  v2m = v2 & m62
  return 0 if (v0 | v1 | v2m) == 0
  u = (fp ^ (fp >> 31)) & 2147483647
  sl = ((u * 2654435761) >> 21) & 1023
  steps = 0
  while hgen[sl] == gen && htag[sl] != fp && steps < 64
    sl = (sl + 1) & 1023
    steps += 1
  return 0 if steps >= 64
  if hgen[sl] != gen
    idx = ws[264]
    return 0 if idx >= 1024
    hgen[sl] = gen
    htag[sl] = fp
    hcnt[sl] = wt
    ws[264] = idx + 1
    hslots[idx] = sl
    hb = sl * 8
    hform[hb] = v0
    hform[hb + 1] = v1
    hform[hb + 2] = v2m
  else
    hcnt[sl] += wt
  0

-> wassat_xa_insert_cand2(fp, v0, v1, wt, gen, hgen, htag, hcnt, hform, hslots, ws) (i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  v1m = v1 & m62
  return 0 if (v0 | v1m) == 0
  u = (fp ^ (fp >> 31)) & 2147483647
  sl = ((u * 2654435761) >> 21) & 1023
  steps = 0
  while hgen[sl] == gen && htag[sl] != fp && steps < 64
    sl = (sl + 1) & 1023
    steps += 1
  return 0 if steps >= 64
  if hgen[sl] != gen
    idx = ws[264]
    return 0 if idx >= 1024
    hgen[sl] = gen
    htag[sl] = fp
    hcnt[sl] = wt
    ws[264] = idx + 1
    hslots[idx] = sl
    hb = sl * 8
    hform[hb] = v0
    hform[hb + 1] = v1m
  else
    hcnt[sl] += wt
  0

-> wassat_xa_collect_cands(d, f_w, f_n2, f_nzp, f_nk, f_nkz, a_buf, b_buf, zu_buf, zv_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, gen_arr, hgen, htag, hcnt, hform, hslots, ws) (i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  gen = gen_arr[0] + 1
  gen_arr[0] = gen
  ws[264] = 0
  fw = f_w[d]
  b2 = d * w_root * cap2
  bz = d * w_root * capz
  n2 = f_n2[d]
  nzp = f_nzp[d]

  if fw == 3
    o0 = b2; o1 = b2 + cap2; o2 = b2 + 2 * cap2
    g = 0
    while g < n2
      a0 = a_buf[o0 + g]; a1 = a_buf[o1 + g]; a2 = a_buf[o2 + g] & m62
      b0 = b_buf[o0 + g]; b1 = b_buf[o1 + g]; b2w = b_buf[o2 + g] & m62
      fa = a0 ^ (((a1 << 17) & m63) | (a1 >> 46)) ^ (((a2 << 41) & m63) | (a2 >> 22))
      fb = b0 ^ (((b1 << 17) & m63) | (b1 >> 46)) ^ (((b2w << 41) & m63) | (b2w >> 22))
      wassat_xa_insert_cand3(fa, a0, a1, a2, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand3(fb, b0, b1, b2w, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand3(fa ^ fb, a0 ^ b0, a1 ^ b1, a2 ^ b2w, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      g += 1
    z0 = bz; z1 = bz + capz; z2 = bz + 2 * capz
    g = 0
    while g < nzp
      u0 = zu_buf[z0 + g]; u1 = zu_buf[z1 + g]; u2 = zu_buf[z2 + g] & m62
      v0 = zv_buf[z0 + g]; v1 = zv_buf[z1 + g]; v2 = zv_buf[z2 + g] & m62
      fa = u0 ^ (((u1 << 17) & m63) | (u1 >> 46)) ^ (((u2 << 41) & m63) | (u2 >> 22))
      fb = v0 ^ (((v1 << 17) & m63) | (v1 >> 46)) ^ (((v2 << 41) & m63) | (v2 >> 22))
      wassat_xa_insert_cand3(fa, u0, u1, u2, 1, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand3(fb, v0, v1, v2, 1, gen, hgen, htag, hcnt, hform, hslots, ws)
      g += 1
  elsif fw == 2
    o0 = b2; o1 = b2 + cap2
    g = 0
    while g < n2
      a0 = a_buf[o0 + g]; a1 = a_buf[o1 + g] & m62
      b0 = b_buf[o0 + g]; b1 = b_buf[o1 + g] & m62
      fa = a0 ^ (((a1 << 17) & m63) | (a1 >> 46))
      fb = b0 ^ (((b1 << 17) & m63) | (b1 >> 46))
      wassat_xa_insert_cand2(fa, a0, a1, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand2(fb, b0, b1, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand2(fa ^ fb, a0 ^ b0, a1 ^ b1, 2, gen, hgen, htag, hcnt, hform, hslots, ws)
      g += 1
    z0 = bz; z1 = bz + capz
    g = 0
    while g < nzp
      u0 = zu_buf[z0 + g]; u1 = zu_buf[z1 + g] & m62
      v0 = zv_buf[z0 + g]; v1 = zv_buf[z1 + g] & m62
      fa = u0 ^ (((u1 << 17) & m63) | (u1 >> 46))
      fb = v0 ^ (((v1 << 17) & m63) | (v1 >> 46))
      wassat_xa_insert_cand2(fa, u0, u1, 1, gen, hgen, htag, hcnt, hform, hslots, ws)
      wassat_xa_insert_cand2(fb, v0, v1, 1, gen, hgen, htag, hcnt, hform, hslots, ws)
      g += 1
  else
    g = 0
    while g < n2
      w = 0
      while w < fw
        va_w = a_buf[b2 + w * cap2 + g]
        vb_w = b_buf[b2 + w * cap2 + g]
        ws[240 + w] = va_w
        ws[248 + w] = vb_w
        ws[256 + w] = va_w ^ vb_w
        w += 1
      fa = wassat_xa_fp_flat(ws, 240, fw)
      fb = wassat_xa_fp_flat(ws, 248, fw)
      wassat_xa_insert_cand(fa, ws, 240, fw, 2, gen, hgen, htag, hcnt, hform, hslots)
      wassat_xa_insert_cand(fb, ws, 248, fw, 2, gen, hgen, htag, hcnt, hform, hslots)
      wassat_xa_insert_cand(fa ^ fb, ws, 256, fw, 2, gen, hgen, htag, hcnt, hform, hslots)
      g += 1
    g = 0
    while g < nzp
      w = 0
      while w < fw
        ws[240 + w] = zu_buf[bz + w * capz + g]
        ws[248 + w] = zv_buf[bz + w * capz + g]
        w += 1
      fa = wassat_xa_fp_flat(ws, 240, fw)
      fb = wassat_xa_fp_flat(ws, 248, fw)
      wassat_xa_insert_cand(fa, ws, 240, fw, 1, gen, hgen, htag, hcnt, hform, hslots)
      wassat_xa_insert_cand(fb, ws, 248, fw, 1, gen, hgen, htag, hcnt, hform, hslots)
      g += 1

  nk = f_nk[d]
  bk = d * capk
  g = 0
  while g < nk
    k = kk_buf[bk + g]
    t = 0
    while t < k
      si = ((bk + g) * 4 + t) * w_root
      w = 0
      while w < fw
        ws[240 + w] = kin_buf[si + w]
        w += 1
      fa = wassat_xa_fp_flat(ws, 240, fw)
      wassat_xa_insert_cand(fa, ws, 240, fw, 2, gen, hgen, htag, hcnt, hform, hslots)
      t += 1
    g += 1

  nkz = f_nkz[d]
  bkz = d * capkz
  g = 0
  while g < nkz
    k = kzk_buf[bkz + g]
    t = 0
    while t < k
      si = ((bkz + g) * 8 + t) * w_root
      w = 0
      while w < fw
        ws[240 + w] = kz_buf[si + w]
        w += 1
      fa = wassat_xa_fp_flat(ws, 240, fw)
      wassat_xa_insert_cand(fa, ws, 240, fw, 1, gen, hgen, htag, hcnt, hform, hslots)
      t += 1
    g += 1
  ws[264]

# ---- Zero-allocation DFS worker (returns 1 = SAT, 0 = UNSAT, 2 = ABORT/TIMEOUT) ----
-> wassat_xa_dfs(d, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves) (i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  stats[0] += 1
  if (stats[0] & 255) == 0
    return 2 if wassat_stop_load(stop) != 0
    return 2 if deadline > 0 && clock_ms() >= deadline
    return 2 if max_leaves > 0 && stats[1] >= max_leaves
  if f_n2[d] == 0 && f_nzp[d] == 0 && f_nk[d] == 0 && f_nkz[d] == 0
    return 1
  return 2 if d + 3 >= 48

  fw = f_w[d]
  nc = wassat_xa_collect_cands(d, f_w, f_n2, f_nzp, f_nk, f_nkz, a_buf, b_buf, zu_buf, zv_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, gen_arr, hgen, htag, hcnt, hform, hslots, ws)
  return 2 if nc == 0

  td = d + split_d
  k_la = 1
  if td < 3
    k_la = 4
  elsif td < 6
    k_la = 2
  k_la = nc if k_la > nc

  # Copy top k_la candidate forms into per-depth slice of top_f_buf (zero heap allocations)
  pgen = gen_arr[0]
  tbase = d * 4 * 8
  t = 0
  while t < k_la
    best = 0 - 1
    bsc = 0 - 1
    i = 0
    while i < nc
      if hpick[i] != pgen
        sc = hcnt[hslots[i]]
        if sc > bsc
          bsc = sc
          best = i
      i += 1
    hpick[best] = pgen
    sl = hslots[best]
    w = 0
    while w < fw
      top_f_buf[tbase + t * 8 + w] = hform[sl * 8 + w]
      w += 1
    t += 1

  saved_tlen = tr_len_arr[0]
  tmp0_d = 48 - 2
  tmp1_d = 48 - 1

  if k_la == 1
    # Branch 0
    wassat_xa_copy_frame(d, d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
    tr_len_arr[0] = saved_tlen
    w = 0
    while w < fw
      q[w] = top_f_buf[tbase + w]
      w += 1
    if wassat_xa_batch_prop(d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 1
      res = wassat_xa_dfs(d + 1, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
      return res if res != 0
    else
      stats[1] += 1

    # Branch 1
    wassat_xa_copy_frame(d, d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
    tr_len_arr[0] = saved_tlen
    w = 0
    while w < fw
      q[w] = top_f_buf[tbase + w]
      w += 1
    q[fw - 1] = q[fw - 1] ^ cbit
    if wassat_xa_batch_prop(d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 1
      res = wassat_xa_dfs(d + 1, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
      return res if res != 0
    else
      stats[1] += 1
    tr_len_arr[0] = saved_tlen
    return 0

  # Shallow lookahead (k_la = 2..4, zero trail recording on probes!)
  best_sc = 0 - 1
  best_t = 0
  best_first = 0
  t = 0
  while t < k_la
    tb = tbase + t * 8
    wassat_xa_copy_frame(d, tmp0_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
    w = 0
    while w < fw
      q[w] = top_f_buf[tb + w]
      w += 1
    ok0 = wassat_xa_batch_prop(tmp0_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 0, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats)

    wassat_xa_copy_frame(d, tmp1_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
    w = 0
    while w < fw
      q[w] = top_f_buf[tb + w]
      w += 1
    q[fw - 1] = q[fw - 1] ^ cbit
    ok1 = wassat_xa_batch_prop(tmp1_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 0, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats)

    if ok0 == 0 && ok1 == 0
      stats[1] += 1
      return 0
    if ok0 == 0 || ok1 == 0
      stats[2] += 1
      w = 0
      while w < fw
        q[w] = top_f_buf[tb + w]
        w += 1
      q[fw - 1] = q[fw - 1] ^ cbit if ok0 == 0
      if wassat_xa_batch_prop(d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 0
        tr_len_arr[0] = saved_tlen
        stats[1] += 1
        return 0
      res = wassat_xa_dfs(d, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
      tr_len_arr[0] = saved_tlen if res != 1
      return res
    r0 = (f_elim[tmp0_d] - f_elim[d]) + (f_n2[d] - f_n2[tmp0_d]) * 2 + (f_nzp[d] - f_nzp[tmp0_d])
    r1 = (f_elim[tmp1_d] - f_elim[d]) + (f_n2[d] - f_n2[tmp1_d]) * 2 + (f_nzp[d] - f_nzp[tmp1_d])
    sc = r0 * r1 * 10 + r0 + r1
    if sc > best_sc
      best_sc = sc
      best_t = t
      best_first = 0
      if r1 > r0
        best_first = 1
    t += 1

  bt = tbase + best_t * 8
  # First branch
  wassat_xa_copy_frame(d, d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
  tr_len_arr[0] = saved_tlen
  w = 0
  while w < fw
    q[w] = top_f_buf[bt + w]
    w += 1
  q[fw - 1] = q[fw - 1] ^ cbit if best_first == 1
  if wassat_xa_batch_prop(d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 1
    res = wassat_xa_dfs(d + 1, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
    return res if res != 0
  else
    stats[1] += 1

  # Second branch
  wassat_xa_copy_frame(d, d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
  tr_len_arr[0] = saved_tlen
  w = 0
  while w < fw
    q[w] = top_f_buf[bt + w]
    w += 1
  q[fw - 1] = q[fw - 1] ^ cbit if best_first == 0
  if wassat_xa_batch_prop(d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 1
    res = wassat_xa_dfs(d + 1, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
    return res if res != 0
  else
    stats[1] += 1
  tr_len_arr[0] = saved_tlen
  0

# ---- Split root into <= 2^max_d cubes (stored as normalized branch-equation lists) ----
# Returns: 1 = immediate SAT leaf found during split, 0 = split completed, 2 = aborted.
-> wassat_xa_split_cubes(d, max_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, cube_cnt, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq, cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim, cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf) (i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  return 2 if wassat_stop_load(stop) != 0 || (deadline > 0 && clock_ms() >= deadline)
  if f_n2[d] == 0 && f_nzp[d] == 0 && f_nk[d] == 0 && f_nkz[d] == 0
    return 1
  if d == max_d
    ci = cube_cnt[0]
    cube_cnt[0] = ci + 1
    fw = f_w[d]; n2 = f_n2[d]; nzp = f_nzp[d]; nk = f_nk[d]; nkz = f_nkz[d]
    cube_f_w[ci] = fw; cube_f_n2[ci] = n2; cube_f_nzp[ci] = nzp
    cube_f_nk[ci] = nk; cube_f_nkz[ci] = nkz; cube_f_elim[ci] = f_elim[d]
    s2 = d * w_root * cap2; d2 = ci * w_root * cap2
    sz = d * w_root * capz; dz = ci * w_root * capz
    w = 0
    while w < fw
      g = 0
      while g < n2
        cy_buf[d2 + w * cap2 + g] = y_buf[s2 + w * cap2 + g]
        ca_buf[d2 + w * cap2 + g] = a_buf[s2 + w * cap2 + g]
        cb_buf[d2 + w * cap2 + g] = b_buf[s2 + w * cap2 + g]
        g += 1
      g = 0
      while g < nzp
        czu_buf[dz + w * capz + g] = zu_buf[sz + w * capz + g]
        czv_buf[dz + w * capz + g] = zv_buf[sz + w * capz + g]
        g += 1
      w += 1
    sk = d * capk; dk = ci * capk
    g = 0
    while g < nk
      k = kk_buf[sk + g]; ckk_buf[dk + g] = k
      w = 0
      while w < fw
        cky_buf[(dk + g) * w_root + w] = ky_buf[(sk + g) * w_root + w]
        w += 1
      t = 0
      while t < k
        w = 0
        while w < fw
          ckin_buf[((dk + g) * 4 + t) * w_root + w] = kin_buf[((sk + g) * 4 + t) * w_root + w]
          w += 1
        t += 1
      g += 1
    skz = d * capkz; dkz = ci * capkz
    g = 0
    while g < nkz
      k = kzk_buf[skz + g]; ckzk_buf[dkz + g] = k
      t = 0
      while t < k
        w = 0
        while w < fw
          ckz_buf[((dkz + g) * 8 + t) * w_root + w] = kz_buf[((skz + g) * 8 + t) * w_root + w]
          w += 1
        t += 1
      g += 1
    tl = tr_len_arr[0]
    cube_tr_len[ci] = tl
    t = 0
    while t < tl
      cube_tr_pw[ci * 503 + t] = tr_pw[t]
      cube_tr_pb[ci * 503 + t] = tr_pb[t]
      w = 0
      while w < w_root
        cube_tr_eq[(ci * 503 + t) * w_root + w] = tr_eq[t * w_root + w]
        w += 1
      t += 1
    return 0

  fw = f_w[d]
  nc = wassat_xa_collect_cands(d, f_w, f_n2, f_nzp, f_nk, f_nkz, a_buf, b_buf, zu_buf, zv_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, gen_arr, hgen, htag, hcnt, hform, hslots, ws)
  return 2 if nc == 0
  k_la = 1
  if d < 3
    k_la = 4
  elsif d < 6
    k_la = 2
  k_la = nc if k_la > nc
  pgen = gen_arr[0]
  tbase = d * 4 * 8
  t = 0
  while t < k_la
    best = 0 - 1; bsc = 0 - 1; i = 0
    while i < nc
      if hpick[i] != pgen
        sc = hcnt[hslots[i]]
        if sc > bsc
          bsc = sc; best = i
      i += 1
    hpick[best] = pgen; sl = hslots[best]
    w = 0
    while w < fw
      top_f_buf[tbase + t * 8 + w] = hform[sl * 8 + w]
      w += 1
    t += 1

  saved_tlen = tr_len_arr[0]
  tmp0_d = 48 - 2
  tmp1_d = 48 - 1
  best_sc = 0 - 1; best_t = 0
  if k_la > 1
    t = 0
    while t < k_la
      tb = tbase + t * 8
      wassat_xa_copy_frame(d, tmp0_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
      w = 0
      while w < fw
        q[w] = top_f_buf[tb + w]; w += 1
      ok0 = wassat_xa_batch_prop(tmp0_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 0, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats)
      wassat_xa_copy_frame(d, tmp1_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
      w = 0
      while w < fw
        q[w] = top_f_buf[tb + w]; w += 1
      q[fw - 1] = q[fw - 1] ^ cbit
      ok1 = wassat_xa_batch_prop(tmp1_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 0, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats)
      if ok0 == 0 && ok1 == 0
        stats[1] += 1
        return 0
      if ok0 == 0 || ok1 == 0
        stats[2] += 1
        w = 0
        while w < fw
          q[w] = top_f_buf[tb + w]; w += 1
        q[fw - 1] = q[fw - 1] ^ cbit if ok0 == 0
        if wassat_xa_batch_prop(d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 0
          tr_len_arr[0] = saved_tlen
          return 0
        res = wassat_xa_split_cubes(d, max_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, cube_cnt, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq, cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim, cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf)
        tr_len_arr[0] = saved_tlen if res != 1
        return res
      r0 = (f_elim[tmp0_d] - f_elim[d]) + (f_n2[d] - f_n2[tmp0_d]) * 2 + (f_nzp[d] - f_nzp[tmp0_d])
      r1 = (f_elim[tmp1_d] - f_elim[d]) + (f_n2[d] - f_n2[tmp1_d]) * 2 + (f_nzp[d] - f_nzp[tmp1_d])
      sc = r0 * r1 * 10 + r0 + r1
      if sc > best_sc
        best_sc = sc; best_t = t
      t += 1

  bt = tbase + best_t * 8
  dir = 0
  while dir < 2
    wassat_xa_copy_frame(d, d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz)
    tr_len_arr[0] = saved_tlen
    w = 0
    while w < fw
      q[w] = top_f_buf[bt + w]; w += 1
    q[fw - 1] = q[fw - 1] ^ cbit if dir == 1
    if wassat_xa_batch_prop(d + 1, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 1, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats) == 1
      res = wassat_xa_split_cubes(d + 1, max_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, cube_cnt, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq, cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim, cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf)
      return res if res != 0
    else
      stats[1] += 1
    dir += 1
  tr_len_arr[0] = saved_tlen
  0

# ---- SAT Model Reconstruction (reverse trail unwind + root RREF lift + units) ----
-> wassat_xa_lift_model(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len)
  qv = i64[w_root]
  t = tr_len - 1
  while t >= 0
    tb = t * w_root
    p = (tr_eq[tb + w_root - 1] & WASSAT_XA_CONST_BIT) != 0 ? 1 : 0
    w = 0
    while w < w_root
      mk = w == w_root - 1 ? WASSAT_XA_MASK62 : WASSAT_XA_MASK63
      p = p ^ (BitOps.count_ones_u64((tr_eq[tb + w] & mk) & qv[w]) & 1)
      w += 1
    if p != 0
      pw = tr_pw[t]
      pb = tr_pb[t]
      qv[pw] = qv[pw] | ((1 ## i64) << pb)
    t -= 1

  vals = i8[nv + 1]
  v = 1
  while v <= nv
    vals[v] = unit_val[v] >= 0 ? unit_val[v] : 0
    v += 1
  i = 0
  while i < n_act
    vb = i * w_root
    p = (vform[vb + w_root - 1] & WASSAT_XA_CONST_BIT) != 0 ? 1 : 0
    w = 0
    while w < w_root
      mk = w == w_root - 1 ? WASSAT_XA_MASK62 : WASSAT_XA_MASK63
      p = p ^ (BitOps.count_ones_u64((vform[vb + w] & mk) & qv[w]) & 1)
      w += 1
    vals[orig_of[i]] = p
    i += 1
  model = []
  v = 1
  while v <= nv
    model.push(vals[v] == 1 ? v : 0 - v)
    v += 1
  model

# Verify a candidate model directly on the formula's flat arrays (thread-safe!)
-> wassat_xa_verify_model_flat(lits, offs, lens, ncl, model_vals) (i64[] i64[] i64[] i64 i8[]) i64
  ci = 0
  while ci < ncl
    k = lens[ci]
    off = offs[ci]
    sat = 0
    j = 0
    while j < k
      l = lits[off + j]
      v = l
      want = 1
      if l < 0
        v = 0 - l
        want = 0
      if model_vals[v] == want
        sat = 1
        break
      j += 1
    return 0 if sat == 0
    ci += 1
  1

-> wassat_xa_lift_vals_into(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len, vals) (i64 i64 i64 i64[] i8[] i64[] i64[] i64[] i64[] i64 i8[]) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  qv = i64[w_root]
  t = tr_len - 1
  while t >= 0
    tb = t * w_root
    p = 0
    if (tr_eq[tb + w_root - 1] & cbit) != 0
      p = 1
    w = 0
    while w < w_root
      mk = m63
      if w == w_root - 1
        mk = m62
      p = p ^ (BitOps.count_ones_u64((tr_eq[tb + w] & mk) & qv[w]) & 1)
      w += 1
    if p != 0
      qv[tr_pw[t]] = qv[tr_pw[t]] | ((1 ## i64) << tr_pb[t])
    t -= 1
  v = 1
  while v <= nv
    uv = unit_val[v]
    if uv >= 0
      vals[v] = uv
    else
      vals[v] = 0
    v += 1
  i = 0
  while i < n_act
    vb = i * w_root
    p = 0
    if (vform[vb + w_root - 1] & cbit) != 0
      p = 1
    w = 0
    while w < w_root
      mk = m63
      if w == w_root - 1
        mk = m62
      p = p ^ (BitOps.count_ones_u64((vform[vb + w] & mk) & qv[w]) & 1)
      w += 1
    vals[orig_of[i]] = p
    i += 1
  0

# Worker routine for parallel cube stealing (100% unboxed, zero boxed dispatch)!
-> wassat_xa_cube_worker(tid, nthreads, ncubes, split_d, w_root, cap2, capz, capk, capkz, claims, cube_out, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq, cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim, cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf, stop, deadline, max_leaves, w_stats, win_tr_len, win_tr_pw, win_tr_pb, win_tr_eq, nv, n_act, orig_of, unit_val, vform, fla, fcs, fcl, ncl) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i64[] i64[] i64 i64 i64[] i8[] i64[] i64[] i64[] i64[] i64) i64
  cbit = (1 ## i64) << 62
  m62 = cbit - 1
  m63 = cbit | m62
  f_w = i64[48]; f_n2 = i64[48]
  f_nzp = i64[48]; f_nk = i64[48]
  f_nkz = i64[48]; f_elim = i64[48]
  y_buf = i64[48 * w_root * cap2]
  a_buf = i64[48 * w_root * cap2]
  b_buf = i64[48 * w_root * cap2]
  zu_buf = i64[48 * w_root * capz]
  zv_buf = i64[48 * w_root * capz]
  ky_buf = i64[48 * capk * w_root]
  kin_buf = i64[48 * capk * 4 * w_root]
  kk_buf = i64[48 * capk]
  kz_buf = i64[48 * capkz * 8 * w_root]
  kzk_buf = i64[48 * capkz]
  q = i64[512 * 8]
  nq = i64[512 * 8]
  tr_pw = i64[503]; tr_pb = i64[503]
  tr_eq = i64[503 * w_root]; tr_len_arr = i64[1]
  piv_w = i64[512]; piv_b = i64[512]; piv_m = i64[512]
  gen_arr = i64[1]; hgen = i64[1024]; htag = i64[1024]; hcnt = i64[1024]
  hform = i64[1024 * 8]; hslots = i64[1024]; hpick = i64[1024]
  top_f_buf = i64[48 * 4 * 8]
  ws = i64[272]
  stats = i64[6]
  vals = i8[nv + 1]

  # Start scanning at tid to spread initial CAS contention
  step = 0
  while step < ncubes
    break if wassat_stop_load(stop) != 0
    ci = (tid + step) % ncubes
    if ccall("__w_arr_compare_exchange", claims, ci, 0, 1) == 1
      # Load cube ci into depth 0
      fw = cube_f_w[ci]; n2 = cube_f_n2[ci]; nzp = cube_f_nzp[ci]
      nk = cube_f_nk[ci]; nkz = cube_f_nkz[ci]
      f_w[0] = fw; f_n2[0] = n2; f_nzp[0] = nzp; f_nk[0] = nk; f_nkz[0] = nkz; f_elim[0] = cube_f_elim[ci]
      s2 = ci * w_root * cap2; sz = ci * w_root * capz
      w = 0
      while w < fw
        g = 0
        while g < n2
          y_buf[w * cap2 + g] = cy_buf[s2 + w * cap2 + g]
          a_buf[w * cap2 + g] = ca_buf[s2 + w * cap2 + g]
          b_buf[w * cap2 + g] = cb_buf[s2 + w * cap2 + g]
          g += 1
        g = 0
        while g < nzp
          zu_buf[w * capz + g] = czu_buf[sz + w * capz + g]
          zv_buf[w * capz + g] = czv_buf[sz + w * capz + g]
          g += 1
        w += 1
      sk = ci * capk
      g = 0
      while g < nk
        k = ckk_buf[sk + g]; kk_buf[g] = k
        w = 0
        while w < fw
          ky_buf[g * w_root + w] = cky_buf[(sk + g) * w_root + w]
          w += 1
        t = 0
        while t < k
          w = 0
          while w < fw
            kin_buf[(g * 4 + t) * w_root + w] = ckin_buf[((sk + g) * 4 + t) * w_root + w]
            w += 1
          t += 1
        g += 1
      skz = ci * capkz
      g = 0
      while g < nkz
        k = ckzk_buf[skz + g]; kzk_buf[g] = k
        t = 0
        while t < k
          w = 0
          while w < fw
            kz_buf[(g * 8 + t) * w_root + w] = ckz_buf[((skz + g) * 8 + t) * w_root + w]
            w += 1
          t += 1
        g += 1
      tl = cube_tr_len[ci]
      tr_len_arr[0] = tl
      t = 0
      while t < tl
        tr_pw[t] = cube_tr_pw[ci * 503 + t]
        tr_pb[t] = cube_tr_pb[ci * 503 + t]
        w = 0
        while w < w_root
          tr_eq[t * w_root + w] = cube_tr_eq[(ci * 503 + t) * w_root + w]
          w += 1
        t += 1

      res = wassat_xa_dfs(0, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
      if res == 1
        # Verify lifted model against all original clauses before publishing SAT!
        wassat_xa_lift_vals_into(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0], vals)
        if wassat_xa_verify_model_flat(fla, fcs, fcl, ncl, vals) == 1
          if ccall("__w_arr_compare_exchange", win_tr_len, 0, 0, tr_len_arr[0] + 1) == 1
            t = 0
            while t < tr_len_arr[0]
              win_tr_pw[t] = tr_pw[t]
              win_tr_pb[t] = tr_pb[t]
              w = 0
              while w < w_root
                win_tr_eq[t * w_root + w] = tr_eq[t * w_root + w]
                w += 1
              t += 1
          cube_out[ci] = 1
          wassat_stop_publish(stop, 1)
        else
          # Spurious SAT from relaxed clauses (>8 literals): signal UNKNOWN fallback
          cube_out[ci] = 3
          wassat_stop_cancel(stop)
      elsif res == 0
        cube_out[ci] = 0 - 1
      else
        cube_out[ci] = 2
    step += 1

  wbase = tid * 6
  i = 0
  while i < 6
    w_stats[wbase + i] = stats[i]
    i += 1
  0

# ---- Public entry point ----
# Returns Hash:
#   "status": 1 (SAT with verified "model"), -1 (UNSAT), 0 (not admitted / timeout / fallback)
#   "model": Array of signed ints (when status == 1)
#   "admitted": bool, "nodes", "leaves", "forced", "f_vars", "xors", "and2", "andk", "res2", "resk", "relaxed", "cubes", "nar32", "nar21", "ms"
-> wassat_xor_and_solve(formula, max_ms = WASSAT_XA_DEFAULT_MS, nthreads = 1, forced = false, max_leaves = 0)
  t0 = clock_ms()
  miss = {
    "status": 0, "admitted": false, "model": [], "reason": "none",
    "nodes": 0, "leaves": 0, "forced": 0, "f_vars": 0,
    "xors": 0, "and2": 0, "andk": 0, "res2": 0, "resk": 0, "relaxed": 0,
    "cubes": 0, "nar32": 0, "nar21": 0, "ms": 0
  }
  return miss if formula == nil || !formula.has_key?("flat_ncl")
  return miss if formula.has_key?("flat_lits_bits") && formula["flat_lits_bits"] == 32

  ext = wassat_xa_extract(formula, forced)
  if ext["status"] == 0 - 1
    miss["status"] = 0 - 1
    miss["admitted"] = true
    miss["reason"] = ext["reason"]
    miss["ms"] = clock_ms() - t0
    return miss
  if ext["status"] == 0
    miss["reason"] = ext["reason"]
    miss["ms"] = clock_ms() - t0
    return miss

  nv = ext["nv"] ## i64
  n_act = ext["n_act"] ## i64
  vid_of = ext["vid_of"] ## i64[]
  orig_of = ext["orig_of"] ## i64[]
  unit_val = ext["unit_val"] ## i8[]
  n_xors = ext["n_xors"] ## i64
  xor_k = ext["xor_k"] ## i8[]
  xor_vs = ext["xor_vs"] ## i64[]
  xor_rhs = ext["xor_rhs"] ## i8[]
  n_ands = ext["n_ands"] ## i64
  n_and2 = ext["n_and2"] ## i64
  n_andk = ext["n_andk"] ## i64
  and_y = ext["and_y"] ## i64[]
  and_k = ext["and_k"] ## i8[]
  and_in = ext["and_in"] ## i64[]
  n_res2 = ext["n_res2"] ## i64
  res2_u = ext["res2_u"] ## i64[]
  res2_v = ext["res2_v"] ## i64[]
  n_resk = ext["n_resk"] ## i64
  resk_k = ext["resk_k"] ## i8[]
  resk_lits = ext["resk_lits"] ## i64[]
  n_relaxed = ext["n_relaxed"] ## i64

  # Count connected unit rows
  n_conn_u = 0
  i = 0
  while i < n_act
    n_conn_u += 1 if unit_val[orig_of[i]] >= 0
    i += 1
  n_lin = n_conn_u + n_xors
  w_act = n_act == 0 ? 1 : (n_act + 62) / 63
  min_rc = n_lin < n_act ? n_lin : n_act
  if !forced && n_lin * min_rc * w_act > 50000000
    miss["reason"] = "rref_budget"
    miss["ms"] = clock_ms() - t0
    return miss

  # Build root linear matrix
  row_buf = i64[(n_lin + 1) * w_act]
  row_rhs = i8[n_lin + 1]
  ri = 0
  i = 0
  while i < n_act
    uv = unit_val[orig_of[i]]
    if uv >= 0
      row_buf[ri * w_act + (i / 63)] = (1 ## i64) << (i % 63)
      row_rhs[ri] = uv
      ri += 1
    i += 1
  xi = 0
  while xi < n_xors
    k = xor_k[xi] ## i64
    j = 0
    while j < k
      id = vid_of[xor_vs[xi * 6 + j]]
      row_buf[ri * w_act + (id / 63)] = row_buf[ri * w_act + (id / 63)] ^ ((1 ## i64) << (id % 63))
      j += 1
    row_rhs[ri] = xor_rhs[xi]
    ri += 1
    xi += 1

  piv_mask = i64[w_act]
  rref_rows = i64[(n_act + 1) * w_act]
  rref_rhs = i8[n_act + 1]
  rr = wassat_xa_root_rref(n_act, w_act, ri, row_buf, row_rhs, piv_mask, rref_rows, rref_rhs)
  if rr == 0 - 1
    return {
      "status": 0 - 1, "admitted": true, "model": [], "reason": "root_linear_unsat",
      "nodes": 0, "leaves": 1, "forced": 0, "f_vars": 0,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": 0, "nar32": 0, "nar21": 0, "ms": clock_ms() - t0
    }

  # Collect free variables in 0..F-1
  free_vid = i64[WASSAT_XA_MAX_F + 2]
  free_of = i64[n_act + 1]
  f_cnt = 0
  i = 0
  while i < n_act
    if (piv_mask[i / 63] & ((1 ## i64) << (i % 63))) == 0
      if f_cnt >= WASSAT_XA_MAX_F
        miss["reason"] = "f_too_large"
        miss["f_vars"] = f_cnt + 1
        miss["ms"] = clock_ms() - t0
        return miss
      free_of[i] = f_cnt
      free_vid[f_cnt] = i
      f_cnt += 1
    else
      free_of[i] = 0 - 1
    i += 1

  # W_root = (f_cnt + 63) / 63 guarantees bit 62 of word (W_root-1) is strictly CONST_BIT!
  w_root = (f_cnt + 63) / 63
  w_root = 1 if w_root < 1
  vform = i64[(n_act + 1) * w_root]
  i = 0
  while i < n_act
    vb = i * w_root
    if free_of[i] >= 0
      fi = free_of[i]
      vform[vb + (fi / 63)] = (1 ## i64) << (fi % 63)
    else
      rbase = i * w_act
      fi = 0
      while fi < f_cnt
        fv = free_vid[fi]
        if (rref_rows[rbase + (fv / 63)] & ((1 ## i64) << (fv % 63))) != 0
          vform[vb + (fi / 63)] = vform[vb + (fi / 63)] | ((1 ## i64) << (fi % 63))
        fi += 1
      vform[vb + w_root - 1] = vform[vb + w_root - 1] | WASSAT_XA_CONST_BIT if rref_rhs[i] != 0
    i += 1

  # Allocate tight per-frame capacities (minimal memory for small formulas, bounded for large)
  cap2 = n_and2 + n_andk + 8
  cap2 = 16 if cap2 < 16
  capz = n_and2 + n_res2 + n_andk * 4 + n_resk + 16
  capz = WASSAT_XA_MAX_ZP if capz > WASSAT_XA_MAX_ZP
  capk = n_andk + 4
  capk = 4 if capk < 4
  capkz = n_resk + n_andk + 4
  capkz = WASSAT_XA_MAX_KZ if capkz > WASSAT_XA_MAX_KZ

  f_w = i64[WASSAT_XA_MAX_DEPTH]; f_n2 = i64[WASSAT_XA_MAX_DEPTH]
  f_nzp = i64[WASSAT_XA_MAX_DEPTH]; f_nk = i64[WASSAT_XA_MAX_DEPTH]
  f_nkz = i64[WASSAT_XA_MAX_DEPTH]; f_elim = i64[WASSAT_XA_MAX_DEPTH]
  y_buf = i64[WASSAT_XA_MAX_DEPTH * w_root * cap2]
  a_buf = i64[WASSAT_XA_MAX_DEPTH * w_root * cap2]
  b_buf = i64[WASSAT_XA_MAX_DEPTH * w_root * cap2]
  zu_buf = i64[WASSAT_XA_MAX_DEPTH * w_root * capz]
  zv_buf = i64[WASSAT_XA_MAX_DEPTH * w_root * capz]
  ky_buf = i64[WASSAT_XA_MAX_DEPTH * capk * w_root]
  kin_buf = i64[WASSAT_XA_MAX_DEPTH * capk * 4 * w_root]
  kk_buf = i64[WASSAT_XA_MAX_DEPTH * capk]
  kz_buf = i64[WASSAT_XA_MAX_DEPTH * capkz * 8 * w_root]
  kzk_buf = i64[WASSAT_XA_MAX_DEPTH * capkz]

  # Populate root frame 0
  f_w[0] = w_root
  r_n2 = 0; r_nk = 0
  ai = 0
  while ai < n_ands
    yl = and_y[ai]; yv = vid_of[yl < 0 ? 0 - yl : yl]; yn = yl < 0 ? WASSAT_XA_CONST_BIT : 0
    k = and_k[ai] ## i64
    if k == 2
      l0 = and_in[ai * 4]; v0 = vid_of[l0 < 0 ? 0 - l0 : l0]; n0 = l0 < 0 ? WASSAT_XA_CONST_BIT : 0
      l1 = and_in[ai * 4 + 1]; v1 = vid_of[l1 < 0 ? 0 - l1 : l1]; n1 = l1 < 0 ? WASSAT_XA_CONST_BIT : 0
      w = 0
      while w < w_root
        y_buf[w * cap2 + r_n2] = vform[yv * w_root + w]
        a_buf[w * cap2 + r_n2] = vform[v0 * w_root + w]
        b_buf[w * cap2 + r_n2] = vform[v1 * w_root + w]
        w += 1
      y_buf[(w_root - 1) * cap2 + r_n2] = y_buf[(w_root - 1) * cap2 + r_n2] ^ yn
      a_buf[(w_root - 1) * cap2 + r_n2] = a_buf[(w_root - 1) * cap2 + r_n2] ^ n0
      b_buf[(w_root - 1) * cap2 + r_n2] = b_buf[(w_root - 1) * cap2 + r_n2] ^ n1
      r_n2 += 1
    else
      kk_buf[r_nk] = k
      w = 0
      while w < w_root
        ky_buf[r_nk * w_root + w] = vform[yv * w_root + w]
        w += 1
      ky_buf[r_nk * w_root + w_root - 1] = ky_buf[r_nk * w_root + w_root - 1] ^ yn
      t = 0
      while t < k
        lt = and_in[ai * 4 + t]; vt = vid_of[lt < 0 ? 0 - lt : lt]; nt = lt < 0 ? WASSAT_XA_CONST_BIT : 0
        w = 0
        while w < w_root
          kin_buf[(r_nk * 4 + t) * w_root + w] = vform[vt * w_root + w]
          w += 1
        kin_buf[(r_nk * 4 + t) * w_root + w_root - 1] = kin_buf[(r_nk * 4 + t) * w_root + w_root - 1] ^ nt
        t += 1
      r_nk += 1
    ai += 1
  f_n2[0] = r_n2; f_nk[0] = r_nk

  # Populate residual 2-zero-gates and k-zero-gates
  ri = 0
  while ri < n_res2
    lu = res2_u[ri]; vu = vid_of[lu < 0 ? 0 - lu : lu]; nu = lu < 0 ? WASSAT_XA_CONST_BIT : 0
    lv = res2_v[ri]; vv = vid_of[lv < 0 ? 0 - lv : lv]; nv_b = lv < 0 ? WASSAT_XA_CONST_BIT : 0
    w = 0
    while w < w_root
      zu_buf[w * capz + ri] = vform[vu * w_root + w]
      zv_buf[w * capz + ri] = vform[vv * w_root + w]
      w += 1
    zu_buf[(w_root - 1) * capz + ri] = zu_buf[(w_root - 1) * capz + ri] ^ nu
    zv_buf[(w_root - 1) * capz + ri] = zv_buf[(w_root - 1) * capz + ri] ^ nv_b
    ri += 1
  f_nzp[0] = n_res2

  ri = 0
  while ri < n_resk
    k = resk_k[ri] ## i64
    kzk_buf[ri] = k
    t = 0
    while t < k
      lt = resk_lits[ri * 8 + t]; vt = vid_of[lt < 0 ? 0 - lt : lt]; nt = lt < 0 ? WASSAT_XA_CONST_BIT : 0
      w = 0
      while w < w_root
        kz_buf[(ri * 8 + t) * w_root + w] = vform[vt * w_root + w]
        w += 1
      kz_buf[(ri * 8 + t) * w_root + w_root - 1] = kz_buf[(ri * 8 + t) * w_root + w_root - 1] ^ nt
      t += 1
    ri += 1
  f_nkz[0] = n_resk

  q = i64[WASSAT_XA_MAX_BATCH * WASSAT_XA_MAX_W]
  nq = i64[WASSAT_XA_MAX_BATCH * WASSAT_XA_MAX_W]
  tr_pw = i64[WASSAT_XA_MAX_F]; tr_pb = i64[WASSAT_XA_MAX_F]
  tr_eq = i64[WASSAT_XA_MAX_F * w_root]; tr_len_arr = i64[1]
  piv_w = i64[WASSAT_XA_MAX_BATCH]; piv_b = i64[WASSAT_XA_MAX_BATCH]; piv_m = i64[WASSAT_XA_MAX_BATCH]
  gen_arr = i64[1]; hgen = i64[1024]; htag = i64[1024]; hcnt = i64[1024]
  hform = i64[1024 * WASSAT_XA_MAX_W]; hslots = i64[1024]; hpick = i64[1024]
  top_f_buf = i64[WASSAT_XA_MAX_DEPTH * 4 * WASSAT_XA_MAX_W]
  ws = i64[272]
  stats = i64[6]
  stop = i64[4]
  deadline = max_ms > 0 ? t0 + max_ms : 0

  # Root propagation pass (init_m = 0 runs full single-gate + zero-gate + k-gate classification!)
  root_ok = wassat_xa_batch_prop(0, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, 0, 1, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, ws, stats)
  if root_ok == 0
    return {
      "status": 0 - 1, "admitted": true, "model": [], "reason": "root_prop_unsat",
      "nodes": 1, "leaves": 1, "forced": 0, "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": 0, "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }

  fla = formula["flat_lits"] ## i64[]
  fcs = formula["flat_offs"] ## i64[]
  fcl = formula["flat_lens"] ## i64[]
  ncl = formula["flat_ncl"] ## i64

  # Check immediate root SAT
  if f_n2[0] == 0 && f_nzp[0] == 0 && f_nk[0] == 0 && f_nkz[0] == 0
    model = wassat_xa_lift_model(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0])
    vals = i8[nv + 1]
    wassat_xa_lift_vals_into(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0], vals)
    if wassat_xa_verify_model_flat(fla, fcs, fcl, ncl, vals) == 1
      return {
        "status": 1, "admitted": true, "model": model, "reason": "root_sat",
        "nodes": 1, "leaves": 1, "forced": 0, "f_vars": f_cnt,
        "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
        "cubes": 0, "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
      }
    return {
      "status": 0, "admitted": true, "model": [], "reason": "spurious_sat",
      "nodes": 1, "leaves": 1, "forced": 0, "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": 0, "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }

  # Decide single-thread vs multi-thread cube splitting
  use_mt = nthreads > 1 && f_n2[0] >= 24 && (deadline == 0 || clock_ms() < deadline)
  if !use_mt
    res = wassat_xa_dfs(0, 0, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, max_leaves)
    status = 0
    model = []
    reason = "timeout"
    if res == 1
      vals = i8[nv + 1]
      wassat_xa_lift_vals_into(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0], vals)
      if wassat_xa_verify_model_flat(fla, fcs, fcl, ncl, vals) == 1
        model = wassat_xa_lift_model(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0])
        status = 1
        reason = "sat"
      else
        status = 0
        reason = "spurious_sat"
    elsif res == 0
      status = 0 - 1
      reason = "unsat"
    return {
      "status": status, "admitted": true, "model": model, "reason": reason,
      "nodes": stats[0], "leaves": stats[1], "forced": stats[2], "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": 1, "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }

  # Parallel cube split + lock-free work stealing
  nthreads = 8 if nthreads > 8
  split_d = nthreads >= 6 ? 6 : 5
  max_cubes = 1 << split_d
  cube_cnt = i64[1]
  cube_tr_len = i64[max_cubes]
  cube_tr_pw = i64[max_cubes * WASSAT_XA_MAX_F]
  cube_tr_pb = i64[max_cubes * WASSAT_XA_MAX_F]
  cube_tr_eq = i64[max_cubes * WASSAT_XA_MAX_F * w_root]
  cube_f_w = i64[max_cubes]; cube_f_n2 = i64[max_cubes]; cube_f_nzp = i64[max_cubes]
  cube_f_nk = i64[max_cubes]; cube_f_nkz = i64[max_cubes]; cube_f_elim = i64[max_cubes]
  cy_buf = i64[max_cubes * w_root * cap2]
  ca_buf = i64[max_cubes * w_root * cap2]
  cb_buf = i64[max_cubes * w_root * cap2]
  czu_buf = i64[max_cubes * w_root * capz]
  czv_buf = i64[max_cubes * w_root * capz]
  cky_buf = i64[max_cubes * capk * w_root]
  ckin_buf = i64[max_cubes * capk * 4 * w_root]
  ckk_buf = i64[max_cubes * capk]
  ckz_buf = i64[max_cubes * capkz * 8 * w_root]
  ckzk_buf = i64[max_cubes * capkz]

  sp_res = wassat_xa_split_cubes(0, split_d, f_w, f_n2, f_nzp, f_nk, f_nkz, f_elim, y_buf, a_buf, b_buf, zu_buf, zv_buf, ky_buf, kin_buf, kk_buf, kz_buf, kzk_buf, w_root, cap2, capz, capk, capkz, q, nq, tr_pw, tr_pb, tr_eq, tr_len_arr, piv_w, piv_b, piv_m, gen_arr, hgen, htag, hcnt, hform, hslots, hpick, top_f_buf, ws, stats, stop, deadline, cube_cnt, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq, cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim, cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf)
  if sp_res == 1
    vals = i8[nv + 1]
    wassat_xa_lift_vals_into(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0], vals)
    if wassat_xa_verify_model_flat(fla, fcs, fcl, ncl, vals) == 1
      model = wassat_xa_lift_model(nv, n_act, w_root, orig_of, unit_val, vform, tr_pw, tr_pb, tr_eq, tr_len_arr[0])
      return {
        "status": 1, "admitted": true, "model": model, "reason": "split_sat",
        "nodes": stats[0], "leaves": stats[1], "forced": stats[2], "f_vars": f_cnt,
        "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
        "cubes": cube_cnt[0], "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
      }
    return {
      "status": 0, "admitted": true, "model": [], "reason": "spurious_sat",
      "nodes": stats[0], "leaves": stats[1], "forced": stats[2], "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": cube_cnt[0], "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }
  if sp_res == 2
    return {
      "status": 0, "admitted": true, "model": [], "reason": "split_timeout",
      "nodes": stats[0], "leaves": stats[1], "forced": stats[2], "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": cube_cnt[0], "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }

  ncubes = cube_cnt[0]
  if ncubes == 0
    return {
      "status": 0 - 1, "admitted": true, "model": [], "reason": "split_unsat",
      "nodes": stats[0], "leaves": stats[1], "forced": stats[2], "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": 0, "nar32": stats[3], "nar21": stats[4], "ms": clock_ms() - t0
    }

  nthreads = ncubes if nthreads > ncubes
  claims = i64[ncubes + 1]
  cube_out = i64[ncubes + 1]
  w_stats = i64[nthreads * 6]
  win_tr_len = i64[1]
  win_tr_pw = i64[WASSAT_XA_MAX_F]
  win_tr_pb = i64[WASSAT_XA_MAX_F]
  win_tr_eq = i64[WASSAT_XA_MAX_F * w_root]

  handles = []
  tid = 0
  while tid < nthreads
    my_tid = tid
    handles.push(Thread.new -> wassat_xa_cube_worker(
      my_tid, nthreads, ncubes, split_d, w_root, cap2, capz, capk, capkz,
      claims, cube_out, cube_tr_len, cube_tr_pw, cube_tr_pb, cube_tr_eq,
      cube_f_w, cube_f_n2, cube_f_nzp, cube_f_nk, cube_f_nkz, cube_f_elim,
      cy_buf, ca_buf, cb_buf, czu_buf, czv_buf, cky_buf, ckin_buf, ckk_buf, ckz_buf, ckzk_buf,
      stop, deadline, max_leaves, w_stats, win_tr_len, win_tr_pw, win_tr_pb, win_tr_eq,
      nv, n_act, orig_of, unit_val, vform, fla, fcs, fcl, ncl
    ))
    tid += 1
  handles.each -> (h)
    z = h.join

  # Strict outcome precedence: VERIFIED_SAT > UNKNOWN (spurious/timeout) > UNSAT
  tot_nodes = stats[0]; tot_leaves = stats[1]; tot_forced = stats[2]
  tot_n32 = stats[3]; tot_n21 = stats[4]
  tid = 0
  while tid < nthreads
    wb = tid * 6
    tot_nodes += w_stats[wb]
    tot_leaves += w_stats[wb + 1]
    tot_forced += w_stats[wb + 2]
    tot_n32 += w_stats[wb + 3]
    tot_n21 += w_stats[wb + 4]
    tid += 1

  if win_tr_len[0] > 0
    model = wassat_xa_lift_model(nv, n_act, w_root, orig_of, unit_val, vform, win_tr_pw, win_tr_pb, win_tr_eq, win_tr_len[0] - 1)
    return {
      "status": 1, "admitted": true, "model": model, "reason": "sat",
      "nodes": tot_nodes, "leaves": tot_leaves, "forced": tot_forced, "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": ncubes, "nar32": tot_n32, "nar21": tot_n21, "ms": clock_ms() - t0
    }

  refuted = 0
  spurious = 0
  ci = 0
  while ci < ncubes
    co = cube_out[ci]
    refuted += 1 if co == 0 - 1
    spurious += 1 if co == 3
    ci += 1

  if refuted == ncubes && spurious == 0
    return {
      "status": 0 - 1, "admitted": true, "model": [], "reason": "unsat",
      "nodes": tot_nodes, "leaves": tot_leaves, "forced": tot_forced, "f_vars": f_cnt,
      "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
      "cubes": ncubes, "nar32": tot_n32, "nar21": tot_n21, "ms": clock_ms() - t0
    }

  {
    "status": 0, "admitted": true, "model": [], "reason": spurious > 0 ? "spurious_sat" : "timeout",
    "nodes": tot_nodes, "leaves": tot_leaves, "forced": tot_forced, "f_vars": f_cnt,
    "xors": n_xors, "and2": n_and2, "andk": n_andk, "res2": n_res2, "resk": n_resk, "relaxed": n_relaxed,
    "cubes": ncubes, "nar32": tot_n32, "nar21": tot_n21, "ms": clock_ms() - t0
  }

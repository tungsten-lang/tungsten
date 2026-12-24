# Fast PAWS dynamic-weight local search for k-color 3-uniform hypergraph
# coloring CNFs (disjoint all-positive k-clauses partitioning cells across
# 3 <= k <= 6 colors, optional positive/negative units, optional intra-cell
# AMO binaries, and monochromatic negative 3-clauses).
#
# Operates directly in color space {0..k-1} using (cell, color)-indexed CSR
# incidence with O(deg_color) incremental weighted make/break updates, and
# verifies every returned model against the original CNF.

use solver
use xorshift

-> wassat_kcolor_paws(nc, k, nhe, he0, he1, he2, hek, n_allow, allow_cols, off, adj_e, adj_o1, adj_o2, col, deadline, work) (i64 i64 i64 i32[] i32[] i32[] i8[] i8[] i8[] i32[] i32[] i32[] i32[] i8[] i64 i64[]) bool
  nslots = nc * k
  wbrk = i32[nslots]
  wmk = i32[nc]
  cw = i32[nhe]
  pos_b = i32[nhe]
  broken = i32[nhe]
  weighted = i32[nhe]
  bu = i32[64]
  bk = i8[64]
  cu = i32[18]
  ck = i8[18]
  rng = i64[1]

  # Smooth probability thresholds (out of 2^32) cycled across restarts:
  # {0.05, 0.12, 0.08, 0.18}
  smooth_thrs = i64[4]
  smooth_thrs[0] = 214748365
  smooth_thrs[1] = 515396076
  smooth_thrs[2] = 343597384
  smooth_thrs[3] = 773094113
  flat_thr = 3435973836 ## i64  (0.80 * 2^32)

  total_steps = 0 ## i64
  restart = 0
  while restart < 80
    return false if clock_ms() >= deadline
    seed = (2463534242 ^ (restart * 2654435761)) & 4294967295
    seed = 1 if seed == 0
    rng[0] = seed
    smooth_thr = smooth_thrs[restart & 3]
    # Luby-like restart length: 500K * luby(restart + 1)
    li = restart + 1
    luby = 1
    kpow = 2
    while true
      if li == kpow - 1
        luby = kpow >> 1
        break
      if li < kpow - 1
        li -= (kpow >> 1) - 1
        kpow = 2
      else
        kpow <<= 1
    max_step = luby * 500000
    max_step = 4000000 if max_step > 4000000

    i = 0
    while i < nslots
      wbrk[i] = 0
      i += 1
    i = 0
    while i < nc
      wmk[i] = 0
      na = n_allow[i]
      col[i] = na == 1 ? allow_cols[i * k] : allow_cols[i * k + ((wassat_xorshift32(rng) * na) >> 32)]
      i += 1
    n_weighted = 0
    nb = 0
    e = 0
    while e < nhe
      cw[e] = 1
      c0 = he0[e]; c1 = he1[e]; c2 = he2[e]; ek = hek[e]
      m0 = col[c0] == ek
      m1 = col[c1] == ek
      m2 = col[c2] == ek
      wbrk[c0 * k + ek] += 1 if m1 && m2
      wbrk[c1 * k + ek] += 1 if m0 && m2
      wbrk[c2 * k + ek] += 1 if m0 && m1
      if m0 && m1 && m2
        pos_b[e] = nb
        broken[nb] = e
        nb += 1
        wmk[c0] += 1
        wmk[c1] += 1
        wmk[c2] += 1
      else
        pos_b[e] = -1
      e += 1

    step = 0
    while step < max_step
      if nb == 0
        work[0] = total_steps + step
        work[1] = restart + 1
        return true
      return false if (step & 4095) == 0 && clock_ms() >= deadline

      best_sc = -1000000000
      nbest = 0
      scan_lim = nb <= 24 ? nb : 12
      bi = 0
      while bi < scan_lim
        e = nb <= 24 ? broken[bi] : broken[(wassat_xorshift32(rng) * nb) >> 32]
        ek = hek[e]
        ci = 0
        while ci < 3
          u = ci == 0 ? he0[e] : (ci == 1 ? he1[e] : he2[e])
          na = n_allow[u]
          if na > 1
            mu = wmk[u]
            uk = u * k
            ti = 0
            while ti < na
              nk = allow_cols[uk + ti]
              if nk != ek
                sc = mu - wbrk[uk + nk]
                if sc > best_sc
                  best_sc = sc
                  bu[0] = u
                  bk[0] = nk
                  nbest = 1
                elsif sc == best_sc && nbest < 64
                  bu[nbest] = u
                  bk[nbest] = nk
                  nbest += 1
              ti += 1
          ci += 1
        bi += 1
      return false if nbest == 0

      u = 0
      newk = 0
      if best_sc > 0 || (best_sc == 0 && wassat_xorshift32(rng) < flat_thr)
        pick = (wassat_xorshift32(rng) * nbest) >> 32
        u = bu[pick]
        newk = bk[pick]
      else
        # Local minimum: smooth or increment broken clause weights (PAWS).
        if wassat_xorshift32(rng) < smooth_thr
          nw = 0
          wi = 0
          while wi < n_weighted
            we = weighted[wi]
            if cw[we] > 1
              cw[we] -= 1
              c0 = he0[we]; c1 = he1[we]; c2 = he2[we]; ek = hek[we]
              m0 = col[c0] == ek
              m1 = col[c1] == ek
              m2 = col[c2] == ek
              wbrk[c0 * k + ek] -= 1 if m1 && m2
              wbrk[c1 * k + ek] -= 1 if m0 && m2
              wbrk[c2 * k + ek] -= 1 if m0 && m1
              if m0 && m1 && m2
                wmk[c0] -= 1; wmk[c1] -= 1; wmk[c2] -= 1
              if cw[we] > 1
                weighted[nw] = we
                nw += 1
            wi += 1
          n_weighted = nw
        else
          bi = 0
          while bi < nb
            we = broken[bi]
            if cw[we] < 10000
              if cw[we] == 1
                weighted[n_weighted] = we
                n_weighted += 1
              cw[we] += 1
              c0 = he0[we]; c1 = he1[we]; c2 = he2[we]; ek = hek[we]
              wbrk[c0 * k + ek] += 1
              wbrk[c1 * k + ek] += 1
              wbrk[c2 * k + ek] += 1
              wmk[c0] += 1; wmk[c1] += 1; wmk[c2] += 1
            bi += 1

        # Escape move: pick a random allowed recoloring from a broken clause.
        e = broken[(wassat_xorshift32(rng) * nb) >> 32]
        ek = hek[e]
        nc2 = 0
        ci = 0
        while ci < 3
          cu_i = ci == 0 ? he0[e] : (ci == 1 ? he1[e] : he2[e])
          na = n_allow[cu_i]
          if na > 1
            ti = 0
            while ti < na
              nk = allow_cols[cu_i * k + ti]
              if nk != ek
                cu[nc2] = cu_i
                ck[nc2] = nk
                nc2 += 1
              ti += 1
          ci += 1
        return false if nc2 == 0
        pick = (wassat_xorshift32(rng) * nc2) >> 32
        u = cu[pick]
        newk = ck[pick]

      oldk = col[u]
      s0 = u * k + oldk
      p = off[s0]
      pend = off[s0 + 1]
      while p < pend
        o1 = adj_o1[p]; o2 = adj_o2[p]
        m1 = col[o1] == oldk
        m2 = col[o2] == oldk
        e2 = adj_e[p]
        w = cw[e2]
        wbrk[o2 * k + oldk] -= w if m1
        wbrk[o1 * k + oldk] -= w if m2
        if m1 && m2
          idx = pos_b[e2]
          nb -= 1
          last = broken[nb]
          broken[idx] = last
          pos_b[last] = idx
          pos_b[e2] = -1
          wmk[u] -= w; wmk[o1] -= w; wmk[o2] -= w
        p += 1
      s1 = u * k + newk
      p = off[s1]
      pend = off[s1 + 1]
      while p < pend
        o1 = adj_o1[p]; o2 = adj_o2[p]
        m1 = col[o1] == newk
        m2 = col[o2] == newk
        e2 = adj_e[p]
        w = cw[e2]
        wbrk[o2 * k + newk] += w if m1
        wbrk[o1 * k + newk] += w if m2
        if m1 && m2
          pos_b[e2] = nb
          broken[nb] = e2
          nb += 1
          wmk[u] += w; wmk[o1] += w; wmk[o2] += w
        p += 1
      col[u] = newk
      step += 1
    total_steps += step
    restart += 1
  work[0] = total_steps
  work[1] = restart
  false

-> wassat_kcolor_walk_model(formula, deadline, work)
  return nil if work.size < 4 || !formula.has_key?("flat_ncl") || formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  ncl = formula["flat_ncl"]
  return nil if nv < 9 || nv > 200000 || ncl < 4 || ncl > 1000000 || clock_ms() >= deadline
  ls = formula["flat_lits"] ## i64[]
  cs = formula["flat_offs"] ## i64[]
  cl = formula["flat_lens"] ## i64[]

  # Pass 1: discover common color count k in 3..6 from all-positive clauses
  # and validate that all clauses are units, positive k-clauses, intra-cell
  # negative binaries, or negative 3-clauses.
  k = 0
  n_cells = 0
  n_neg3 = 0
  c = 0
  while c < ncl
    w = cl[c]
    off = cs[c]
    if w == 2
      return nil unless ls[off] < 0 && ls[off + 1] < 0
    elsif w >= 3 && w <= 6
      if ls[off] > 0
        return nil if k != 0 && k != w
        k = w
        j = 1
        while j < w
          return nil if ls[off + j] <= 0
          j += 1
        n_cells += 1
      else
        return nil if w != 3
        return nil if ls[off + 1] >= 0 || ls[off + 2] >= 0
        n_neg3 += 1
    elsif w != 1
      return nil
    c += 1
  return nil if k < 3 || n_cells < 3 || n_neg3 < 3 || n_cells > 50000

  # Pass 2: assign disjoint (cell, color) to each variable in positive k-clauses.
  vcell = i32[nv + 1]
  vcol = i8[nv + 1]
  v = 0
  while v <= nv
    vcell[v] = -1
    v += 1
  cell_vars = i32[n_cells * k]
  ci = 0
  c = 0
  while c < ncl
    w = cl[c]
    off = cs[c]
    if w == k && ls[off] > 0
      j = 0
      while j < k
        av = ls[off + j]
        return nil if av < 1 || av > nv || vcell[av] >= 0
        vcell[av] = ci
        vcol[av] = j
        cell_vars[ci * k + j] = av
        j += 1
      ci += 1
    c += 1

  # Process units (positive or negative) and validate intra-cell binary AMOs.
  all_mask = (1 << k) - 1
  allow_mask = i8[n_cells]
  i = 0
  while i < n_cells
    allow_mask[i] = all_mask
    i += 1
  extra_unit = i8[nv + 1]
  c = 0
  while c < ncl
    w = cl[c]
    off = cs[c]
    if w == 1
      lit = ls[off]
      av = lit < 0 ? -lit : lit
      return nil if av < 1 || av > nv
      if vcell[av] >= 0
        u = vcell[av]; bit = 1 << vcol[av]
        if lit > 0
          allow_mask[u] = allow_mask[u] & bit
        else
          allow_mask[u] = allow_mask[u] & (all_mask ^ bit)
        return nil if allow_mask[u] == 0
      else
        want = lit > 0 ? 1 : -1
        return nil if extra_unit[av] != 0 && extra_unit[av] != want
        extra_unit[av] = want
    elsif w == 2
      a = -ls[off]; b = -ls[off + 1]
      return nil if a < 1 || a > nv || b < 1 || b > nv
      return nil if vcell[a] < 0 || vcell[a] != vcell[b]
    c += 1
  n_allow = i8[n_cells]
  allow_cols = i8[n_cells * k]
  i = 0
  while i < n_cells
    m = allow_mask[i]
    cnt = 0
    j = 0
    while j < k
      if (m & (1 << j)) != 0
        allow_cols[i * k + cnt] = j
        cnt += 1
      j += 1
    return nil if cnt == 0
    n_allow[i] = cnt
    i += 1

  # Pass 3: extract monochromatic negative 3-clauses and build (cell, color)-indexed CSR.
  he0 = i32[n_neg3]
  he1 = i32[n_neg3]
  he2 = i32[n_neg3]
  hek = i8[n_neg3]
  nslots = n_cells * k
  deg = i32[nslots]
  nhe = 0
  c = 0
  while c < ncl
    if cl[c] == 3
      off = cs[c]
      if ls[off] < 0
        a = -ls[off]; b = -ls[off + 1]; d = -ls[off + 2]
        return nil if a < 1 || a > nv || b < 1 || b > nv || d < 1 || d > nv
        c0 = vcell[a]; c1 = vcell[b]; c2 = vcell[d]
        return nil if c0 < 0 || c1 < 0 || c2 < 0 || c0 == c1 || c0 == c2 || c1 == c2
        k0 = vcol[a]
        return nil if vcol[b] != k0 || vcol[d] != k0
        he0[nhe] = c0; he1[nhe] = c1; he2[nhe] = c2; hek[nhe] = k0
        deg[c0 * k + k0] += 1
        deg[c1 * k + k0] += 1
        deg[c2 * k + k0] += 1
        nhe += 1
    c += 1
  return nil if nhe != n_neg3

  adj_off = i32[nslots + 1]
  cur = i32[nslots]
  pos = 0
  i = 0
  while i < nslots
    adj_off[i] = pos
    cur[i] = pos
    pos += deg[i]
    i += 1
  adj_off[nslots] = pos
  adj_e = i32[pos]
  adj_o1 = i32[pos]
  adj_o2 = i32[pos]
  e = 0
  while e < nhe
    c0 = he0[e]; c1 = he1[e]; c2 = he2[e]; ek = hek[e]
    s0 = c0 * k + ek; p0 = cur[s0]; cur[s0] = p0 + 1; adj_e[p0] = e; adj_o1[p0] = c1; adj_o2[p0] = c2
    s1 = c1 * k + ek; p1 = cur[s1]; cur[s1] = p1 + 1; adj_e[p1] = e; adj_o1[p1] = c0; adj_o2[p1] = c2
    s2 = c2 * k + ek; p2 = cur[s2]; cur[s2] = p2 + 1; adj_e[p2] = e; adj_o1[p2] = c0; adj_o2[p2] = c1
    e += 1

  col = i8[n_cells]
  work[2] = n_cells
  work[3] = nhe
  ok = wassat_kcolor_paws(n_cells, k, nhe, he0, he1, he2, hek, n_allow, allow_cols, adj_off, adj_e, adj_o1, adj_o2, col, deadline, work)
  return nil unless ok

  model = i64[nv]
  v = 1
  while v <= nv
    model[v - 1] = extra_unit[v] > 0 ? v : -v
    v += 1
  i = 0
  while i < n_cells
    cv = cell_vars[i * k + col[i]]
    model[cv - 1] = cv
    i += 1
  return nil unless wassat_model_satisfies?(formula, model)
  model

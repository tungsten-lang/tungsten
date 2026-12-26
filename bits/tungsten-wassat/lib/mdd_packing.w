# Exact solver for disjoint layered-MDD multi-bin packing / scheduling CNFs.
# Recognizes formulas with:
#   - positive job-assignment disjunctions (ALO) partitioning into disjoint
#     per-bin layered binary decision diagrams (MDDs) with unit roots and
#     unit TRUE/FALSE terminals;
#   - explicit ternary MDD transition clauses (-u, +x, lo) and (-u, -x, hi).
# Proves UNSAT soundly via skipped-layer bottom-up MDD dual-weight bounds,
# prefix capacity bounds, 128-bit reachability forward checking, canonical
# MDD isomorphism deduplication, and exact state memoization.
# Recovers verified SAT models via best-fit canonical MDD search + suffix-swap
# symmetry repair + full CNF clause replay.

use solver
use xorshift

WASSAT_MDD_NEG_INF = -1000000000000000
WASSAT_MDD_CACHE_BUCKETS = 1048576
WASSAT_MDD_CACHE_MAX = 786432

-> wassat_mdd_build_cap(m, n_jobs, n_nodes, comp_off, comp_nodes, lo_ch, hi_ch, u_job, is_term, m_joff, m_jlist, m_jpos, w_vec, cap_out, m_rem_out, need_rem_out) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i64[] i64[] i64[] i64[]) i64
  nj1 = n_jobs + 1
  pref = i64[nj1]
  mi = 0
  while mi < m
    jstart = m_joff[mi]
    jend = m_joff[mi + 1]
    l_len = jend - jstart
    pref[0] = 0
    i = 0
    while i < l_len
      pref[i + 1] = pref[i] + w_vec[m_jlist[jstart + i]]
      i += 1
    p = comp_off[mi]
    pend = comp_off[mi + 1]
    while p < pend
      u = comp_nodes[p]
      ju = u_job[u]
      iu = m_jpos[mi * n_jobs + ju]
      lch = lo_ch[u]
      hch = hi_ch[u]
      lt = is_term[lch]
      v0 = WASSAT_MDD_NEG_INF
      if lt == 1
        v0 = pref[l_len] - pref[iu + 1]
      elsif lt == 0
        c0 = cap_out[lch]
        if c0 > WASSAT_MDD_NEG_INF / 2
          ic = m_jpos[mi * n_jobs + u_job[lch]]
          v0 = c0 + (pref[ic] - pref[iu + 1])
      ht = is_term[hch]
      v1 = WASSAT_MDD_NEG_INF
      wj = w_vec[ju]
      if ht == 1
        v1 = wj + (pref[l_len] - pref[iu + 1])
      elsif ht == 0
        c1 = cap_out[hch]
        if c1 > WASSAT_MDD_NEG_INF / 2
          ic = m_jpos[mi * n_jobs + u_job[hch]]
          v1 = c1 + wj + (pref[ic] - pref[iu + 1])
      cap_out[u] = v0 > v1 ? v0 : v1
      p += 1
    # Suffix sum of w_vec over jobs belonging to machine mi.
    base = mi * nj1
    m_rem_out[base + n_jobs] = 0
    j = n_jobs - 1
    while j >= 0
      add = m_jpos[mi * n_jobs + j] >= 0 ? w_vec[j] : 0
      m_rem_out[base + j] = m_rem_out[base + j + 1] + add
      j -= 1
    mi += 1
  need_rem_out[n_jobs] = 0
  j = n_jobs - 1
  while j >= 0
    need_rem_out[j] = need_rem_out[j + 1] + w_vec[j]
    j -= 1
  0

# Run skipped-layer subgradient dual ascent to find a tight integer weight
# vector w_best >= 0 (and immediately prove UNSAT if lhs > rhs).
-> wassat_mdd_dual_ascent(m, n_jobs, n_nodes, roots, comp_off, comp_nodes, lo_ch, hi_ch, u_job, is_term, m_joff, m_jlist, m_jpos, w_best, deadline) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i64[] i64) i64
  nj1 = n_jobs + 1
  wf = f64[n_jobs]
  w_int = i64[n_jobs]
  cov = i32[n_jobs]
  pref = i64[nj1]
  dp = i64[n_nodes]
  ch_pick = i8[n_nodes]
  j = 0
  while j < n_jobs
    wf[j] = 1.0
    w_best[j] = 1000
    j += 1
  best_gap = -1000000000000000000 ## i64
  it = 1
  while it <= 200
    return 0 if (it & 15) == 0 && clock_ms() >= deadline
    lhs = 0 ## i64
    j = 0
    while j < n_jobs
      v = (wf[j] * 1000.0 + 0.5).to_i ## i64
      v = 0 if v < 0
      w_int[j] = v
      lhs += v
      cov[j] = 0
      j += 1
    rhs = 0 ## i64
    mi = 0
    while mi < m
      jstart = m_joff[mi]
      jend = m_joff[mi + 1]
      l_len = jend - jstart
      pref[0] = 0
      i = 0
      while i < l_len
        pref[i + 1] = pref[i] + w_int[m_jlist[jstart + i]]
        i += 1
      p = comp_off[mi]
      pend = comp_off[mi + 1]
      while p < pend
        u = comp_nodes[p]
        ju = u_job[u]
        iu = m_jpos[mi * n_jobs + ju]
        lch = lo_ch[u]
        hch = hi_ch[u]
        lt = is_term[lch]
        v0 = WASSAT_MDD_NEG_INF
        if lt == 1
          v0 = pref[l_len] - pref[iu + 1]
        elsif lt == 0
          c0 = dp[lch]
          if c0 > WASSAT_MDD_NEG_INF / 2
            ic = m_jpos[mi * n_jobs + u_job[lch]]
            v0 = c0 + (pref[ic] - pref[iu + 1])
        ht = is_term[hch]
        v1 = WASSAT_MDD_NEG_INF
        wj = w_int[ju]
        if ht == 1
          v1 = wj + (pref[l_len] - pref[iu + 1])
        elsif ht == 0
          c1 = dp[hch]
          if c1 > WASSAT_MDD_NEG_INF / 2
            ic = m_jpos[mi * n_jobs + u_job[hch]]
            v1 = c1 + wj + (pref[ic] - pref[iu + 1])
        if v1 >= v0
          dp[u] = v1
          ch_pick[u] = 1
        else
          dp[u] = v0
          ch_pick[u] = 0
        p += 1
      r = roots[mi]
      ir = m_jpos[mi * n_jobs + u_job[r]]
      if dp[r] <= WASSAT_MDD_NEG_INF / 2
        return 1
      rhs += dp[r] + pref[ir]
      idx = 0
      while idx < ir
        cov[m_jlist[jstart + idx]] += 1
        idx += 1
      u = r
      while is_term[u] == 0
        ju = u_job[u]
        iu = m_jpos[mi * n_jobs + ju]
        ch = 0
        if ch_pick[u] == 1
          cov[ju] += 1
          ch = hi_ch[u]
        else
          ch = lo_ch[u]
        if is_term[ch] == 1
          idx = iu + 1
          while idx < l_len
            cov[m_jlist[jstart + idx]] += 1
            idx += 1
          break
        elsif is_term[ch] == 2
          break
        ic = m_jpos[mi * n_jobs + u_job[ch]]
        idx = iu + 1
        while idx < ic
          cov[m_jlist[jstart + idx]] += 1
          idx += 1
        u = ch
      mi += 1
    gap = lhs - rhs
    if gap > best_gap
      best_gap = gap
      j = 0
      while j < n_jobs
        w_best[j] = w_int[j]
        j += 1
      return 1 if gap > 0
    step = 0.5 / (1.0 + 0.03 * it.to_f)
    sum_w = 0.0
    j = 0
    while j < n_jobs
      nw = wf[j] + step * (1.0 - cov[j].to_f)
      nw = 0.0 if nw < 0.0
      wf[j] = nw
      sum_w += nw
      j += 1
    if sum_w > 1.0e-9
      inv = n_jobs.to_f / sum_w
      j = 0
      while j < n_jobs
        wf[j] = wf[j] * inv
        j += 1
    it += 1
  0

# A fractional packing has one unit of capacity per machine. An accepted
# path contributes one unit of coverage to each job it takes. Maximize
# the minimum job coverage, adding paths only when the current prices
# make them profitable. The MDD itself finds the heaviest path.
#
# Floating point is only for choosing weights. Every candidate, even
# from an unfinished simplex run, is rounded to bounded nonnegative
# integers and checked again by the ordinary exact capacity bound.
-> wassat_mdd_price(m,n,nn,roots,comp_off,comp_nodes,lo,hi,job,term,joff,jlist,jpos,best,deadline) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i64[] i64) i64
  d = m+n
  stride = n+1
  w = i64[n]
  cap = i64[nn]
  rem = i64[m*stride]
  need = i64[stride]
  inverse = f64[d*d]
  rhs = f64[d]
  price = f64[d]
  column = f64[d]
  step = f64[d]
  i = 0
  while i < d
    inverse[i*d+i] = 1.0
    rhs[i] = 1.0 if i >= n
    i += 1
  best_ratio = 1.0e12
  iteration = 0
  while iteration < 2000
    return 0 if (iteration & 15) == 0 && clock_ms() >= deadline
    # Start by pricing the current subgradient weights. Later iterations
    # use the job entries of the dual vector.
    j = 0
    while j < n
      if iteration == 0
        w[j] = best[j]
      else
        x = price[j]
        return 0 unless x >= -100.0 && x <= 100.0
        w[j] = x <= 0.0 ? 0 : (x*100000000.0+0.5).to_i
      j += 1
    wassat_mdd_build_cap(m,n,nn,comp_off,comp_nodes,lo,hi,job,term,joff,jlist,jpos,w,cap,rem,need)
    gain = 1.0
    j = 0
    while j < n
      gain -= price[j]
      j += 1
    entering = d
    i = 0
    while i < d
      if 0.0-price[i] > gain
        gain = 0.0-price[i]
        entering = i
      i += 1
    total = 0
    b = 0
    while b < m
      u = roots[b]
      return 0 if cap[u] < 0
      base = b*stride
      bound = cap[u]+rem[base]-rem[base+job[u]]
      total += bound
      profit = bound.to_f/100000000.0-price[n+b]
      if iteration != 0 && profit > gain
        gain = profit
        entering = d+1+b
      b += 1
    if total < need[0] || (need[0] > 0 && total.to_f / need[0].to_f < best_ratio)
      best_ratio = total.to_f / need[0].to_f
      j = 0
      while j < n
        best[j] = w[j]
        j += 1
    return 1 if total < need[0]
    return 0 if gain < 1.0e-7
    # Slack columns, the common coverage column, or an MDD path.
    i = 0
    while i < d
      column[i] = (i == entering || (entering == d && i < n)) ? 1.0 : 0.0
      i += 1
    if entering > d
      b = entering-d-1
      column[n+b] = 1.0
      gain = 0.0-price[n+b]
      base = b*stride
      u = roots[b]
      j = 0
      while j < n
        take = jpos[b*n+j] >= 0 && price[j] > 0.0
        if term[u] == 0 && job[u] == j
          child = hi[u]
          value = w[j]+rem[base+j+1]
          if term[child] == 0
            value += cap[child]-rem[base+job[child]]
          take = term[child] != 2 && value == cap[u]
          # A negative price was rounded up to zero. Break ties
          # against taking that job or we can re-enter a basic column.
          if take && price[j] < 0.0
            alt = lo[u]
            skip = rem[base+j+1]
            if term[alt] == 0
              skip += cap[alt]-rem[base+job[alt]]
            take = false if term[alt] != 2 && skip == cap[u]
          u = take ? child : lo[u]
        if take
          column[j] = -1.0
          gain += price[j]
        j += 1
      return 0 if term[u] != 1 || gain < 1.0e-8
    # Revised simplex with an initially all-slack basis.
    pivot = -1
    ratio = 0.0
    i = 0
    while i < d
      value_f = 0.0
      j = 0
      while j < d
        value_f += inverse[i*d+j]*column[j]
        j += 1
      step[i] = value_f
      if value_f > 1.0e-9
        r = rhs[i] / value_f ## f64
        if pivot < 0 || r < ratio - 1.0e-10 || (r < ratio + 1.0e-10 && value_f > step[pivot])
          pivot = i
          ratio = r
      i += 1
    return 0 if pivot < 0
    j = 0
    while j < d
      inverse[pivot*d+j] /= step[pivot]
      price[j] += inverse[pivot*d+j]*gain
      j += 1
    rhs[pivot] = ratio
    i = 0
    while i < d
      if i != pivot && step[i] != 0.0
        j = 0
        while j < d
          inverse[i*d+j] -= inverse[pivot*d+j]*step[i]
          j += 1
        rhs[i] -= ratio*step[i]
      i += 1
    iteration += 1
  0

# Iterative-stack exact symmetry-broken DFS with exact dead-state memoization.
# Returns: -1 = provably UNSAT, 1 = found MDD-feasible sol[], 0 = timeout/budget.
-> wassat_mdd_dfs_search(
  m, n_jobs, n_nodes, roots, lo_ch, hi_ch, u_job, is_term, cid,
  reach0, reach1, m_suf0, m_suf1, need0, need1, rm_id,
  jm_off, jm_list,
  n_wt, cap_all, m_rem_all, need_rem_all,
  sol, work, deadline, node_limit
) (
  i64 i64 i64 i32[] i32[] i32[] i32[] i8[] i32[]
  i64[] i64[] i64[] i64[] i64[] i64[] i32[]
  i32[] i32[]
  i64 i64[] i64[] i64[]
  i32[] i64[] i64 i64
) i64
  nj1 = n_jobs + 1
  # Explicit DFS stack: state[depth * m + mi], cand list per depth, cursor per depth.
  st_nodes = i32[(n_jobs + 2) * m]
  cand_m = i32[(n_jobs + 1) * m]
  cand_nxt = i32[(n_jobs + 1) * m]
  cand_rc = i64[(n_jobs + 1) * m]
  cand_cnt = i32[n_jobs + 1]
  cand_cur = i32[n_jobs + 1]
  frame_hash = i64[n_jobs + 1]
  sorted_sig = i64[m]
  seen_sig = i64[m]

  # Exact open-addressed transposition table for dead states (zero false collisions!).
  stride = m + 1
  cache_max = 24000000 / stride
  cache_max = WASSAT_MDD_CACHE_MAX if cache_max > WASSAT_MDD_CACHE_MAX
  bmask = WASSAT_MDD_CACHE_BUCKETS - 1
  ht_idx = i32[WASSAT_MDD_CACHE_BUCKETS]
  i = 0
  while i < WASSAT_MDD_CACHE_BUCKETS
    ht_idx[i] = -1
    i += 1
  ht_keys = i64[cache_max * stride]
  ht_hash = i64[cache_max]
  ht_used = 0

  mi = 0
  while mi < m
    st_nodes[mi] = roots[mi]
    mi += 1
  depth = 0
  cand_cur[0] = -1
  nodes = 0 ## i64

  while depth >= 0
    if depth == n_jobs
      work[0] = nodes
      work[1] = ht_used
      return 1

    if cand_cur[depth] < 0
      # Entering depth = j for the first time.
      nodes += 1
      if nodes > node_limit || ((nodes & 4095) == 0 && clock_ms() >= deadline)
        work[0] = nodes
        work[1] = ht_used
        return 0

      j = depth
      sbase = j * m

      # 1. O(m) 128-bit reachability forward checking over all remaining jobs.
      ur0 = 0 ## i64
      ur1 = 0 ## i64
      dead = false
      mi = 0
      while mi < m
        u = st_nodes[sbase + mi]
        t = is_term[u]
        if t == 2
          dead = true; break
        elsif t == 1
          ur0 |= m_suf0[mi * nj1 + j]
          ur1 |= m_suf1[mi * nj1 + j]
        else
          ju = u_job[u]
          ur0 |= reach0[u] | (m_suf0[mi * nj1 + j] ^ m_suf0[mi * nj1 + ju])
          ur1 |= reach1[u] | (m_suf1[mi * nj1 + j] ^ m_suf1[mi * nj1 + ju])
        mi += 1
      if dead || (ur0 & need0[j]) != need0[j] || (ur1 & need1[j]) != need1[j]
        depth -= 1
        next

      # 2. Sound capacity bounds: dual, uniform, linear, then active prefix cutoffs.
      wi = 0
      step_w = n_jobs > 36 ? 4 : 1
      while wi < n_wt
        need = need_rem_all[wi * nj1 + j]
        if need > 0
          cbase = wi * n_nodes
          rbase = wi * m * nj1
          tot = 0 ## i64
          mi = 0
          while mi < m
            u = st_nodes[sbase + mi]
            mbase = rbase + mi * nj1
            if is_term[u] == 1
              tot += m_rem_all[mbase + j]
            else
              ju = u_job[u]
              tot += cap_all[cbase + u] + (m_rem_all[mbase + j] - m_rem_all[mbase + ju])
            mi += 1
          if tot < need
            dead = true; break
        if wi == 2
          wi = j + 3
        elsif wi < 3
          wi += 1
        else
          wi += step_w
      if dead
        depth -= 1
        next

      # 3. Build exact canonical sorted state key and probe dead-state cache.
      mi = 0
      while mi < m
        u = st_nodes[sbase + mi]
        sig = (cid[u] << 8) | rm_id[mi * nj1 + j]
        # Insertion sort into sorted_sig[0..mi]
        k = mi
        while k > 0 && sorted_sig[k - 1] > sig
          sorted_sig[k] = sorted_sig[k - 1]
          k -= 1
        sorted_sig[k] = sig
        mi += 1
      h = (j + 1) * 7046029254386353131 ## i64
      mi = 0
      while mi < m
        h = (h ^ sorted_sig[mi]) * -7046029254386353131
        mi += 1
      h ^= (h >> 31) & 8589934591
      slot = h & bmask
      hit = false
      probes = 0
      while probes < 32
        idx = ht_idx[slot]
        break if idx < 0
        if ht_hash[idx] == h && ht_keys[idx * stride] == j
          eq = true
          kbase = idx * stride + 1
          mi = 0
          while mi < m
            if ht_keys[kbase + mi] != sorted_sig[mi]
              eq = false; break
            mi += 1
          if eq
            hit = true; break
        slot = (slot + 1) & bmask
        probes += 1
      if hit
        depth -= 1
        next
      frame_hash[j] = h

      # 4. Generate unique canonical candidate machines for job j (keeping
      #    minimum machine index per (cid, rm_id) equivalence class), then
      #    sort candidates by tightest dual remaining capacity (best-fit).
      cbase = j * m
      nc = 0
      nseen = 0
      p = jm_off[j]
      pend = jm_off[j + 1]
      while p < pend
        mi = jm_list[p]
        u = st_nodes[sbase + mi]
        sig = (cid[u] << 8) | rm_id[mi * nj1 + j]
        dup = false
        si = 0
        while si < nseen
          if seen_sig[si] == sig
            dup = true; break
          si += 1
        unless dup
          seen_sig[nseen] = sig
          nseen += 1
          nxt = (is_term[u] == 0 && u_job[u] == j) ? hi_ch[u] : u
          if is_term[nxt] != 2
            # Remaining dual capacity after placing job j on machine mi.
            rc = 0 ## i64
            if is_term[nxt] == 1
              rc = m_rem_all[mi * nj1 + j + 1]
            else
              rc = cap_all[nxt] + (m_rem_all[mi * nj1 + j + 1] - m_rem_all[mi * nj1 + u_job[nxt]])
            # Insertion sort into cand_m/cand_nxt/cand_rc ascending by rc.
            k = nc
            while k > 0 && cand_rc[cbase + k - 1] > rc
              cand_rc[cbase + k] = cand_rc[cbase + k - 1]
              cand_m[cbase + k] = cand_m[cbase + k - 1]
              cand_nxt[cbase + k] = cand_nxt[cbase + k - 1]
              k -= 1
            cand_rc[cbase + k] = rc
            cand_m[cbase + k] = mi
            cand_nxt[cbase + k] = nxt
            nc += 1
        p += 1
      cand_cnt[j] = nc
      cand_cur[j] = 0

    j = depth
    ci = cand_cur[j]
    if ci < cand_cnt[j]
      cand_cur[j] = ci + 1
      cbase = j * m
      mi = cand_m[cbase + ci]
      nxt = cand_nxt[cbase + ci]
      sol[j] = mi
      sbase = j * m
      nbase = (j + 1) * m
      ok = true
      mk = 0
      while mk < m
        if mk == mi
          st_nodes[nbase + mk] = nxt
        else
          u = st_nodes[sbase + mk]
          s2 = (is_term[u] == 0 && u_job[u] == j) ? lo_ch[u] : u
          if is_term[s2] == 2
            ok = false; break
          st_nodes[nbase + mk] = s2
        mk += 1
      if ok
        depth += 1
        cand_cur[depth] = -1
    else
      # All candidates exhausted at depth j -> insert exact canonical state into dead cache.
      if ht_used < cache_max
        sbase = j * m
        mi = 0
        while mi < m
          u = st_nodes[sbase + mi]
          sig = (cid[u] << 8) | rm_id[mi * nj1 + j]
          k = mi
          while k > 0 && sorted_sig[k - 1] > sig
            sorted_sig[k] = sorted_sig[k - 1]
            k -= 1
          sorted_sig[k] = sig
          mi += 1
        h = frame_hash[j]
        slot = h & bmask
        probes = 0
        while probes < 32
          if ht_idx[slot] < 0
            idx = ht_used
            ht_used += 1
            ht_idx[slot] = idx
            ht_hash[idx] = h
            kbase = idx * stride
            ht_keys[kbase] = j
            mi = 0
            while mi < m
              ht_keys[kbase + 1 + mi] = sorted_sig[mi]
              mi += 1
            break
          slot = (slot + 1) & bmask
          probes += 1
      depth -= 1

  work[0] = nodes
  work[1] = ht_used
  -1

# Evaluate a single bin's MDD on assigned job bitset (a0, a1); returns sum of
# (n_jobs - j + 1) for assigned jobs that would hit FALSE (0 = exact acceptance).
-> wassat_mdd_eval_bin(root, lo_ch, hi_ch, u_job, is_term, n_jobs, a0, a1) (i64 i32[] i32[] i32[] i8[] i64 i64 i64) i64
  u = root ## i64
  pen = 0 ## i64
  while is_term[u] == 0
    j = u_job[u] ## i64
    take = j < 64 ? ((a0 >> j) & 1) : ((a1 >> (j - 64)) & 1)
    if take != 0
      hc = hi_ch[u] ## i64
      if is_term[hc] == 2
        pen += n_jobs - j + 1
        u = lo_ch[u]
      else
        u = hc
    else
      u = lo_ch[u]
  pen += 1000000 if is_term[u] == 2
  pen

-> wassat_mdd_step_to(u, target_j, take, lo_ch, hi_ch, u_job, is_term) (i64 i64 i64 i32[] i32[] i32[] i8[]) i64
  while is_term[u] == 0 && u_job[u] < target_j
    u = lo_ch[u]
  return u if is_term[u] != 0
  return take != 0 ? hi_ch[u] : lo_ch[u] if u_job[u] == target_j
  u

# Exact 2- or 3-bin MDD subproblem repack (ruin-and-recreate LNS kernel).
# state[0]=best_pen, state[1]=nodes, state[2]=limit_nodes, state[3]=found_zero.
-> wassat_mdd_repack_dfs(idx, u0, u1, u2, pen, r_k, r_nj, n_jobs, r_bsel, r_jobs, r_cur, r_best, lo_ch, hi_ch, u_job, is_term, m_job_var, rng, state) (i64 i64 i64 i64 i64 i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i8[] i32[] i64[] i64[]) i64
  return 0 if state[3] != 0
  state[1] += 1
  return 0 if state[1] > state[2] || pen > state[0]
  if idx == r_nj
    if pen < state[0] || (pen == state[0] && (wassat_xorshift32(rng) & 7) == 0)
      state[0] = pen
      i = 0
      while i < r_nj
        r_best[i] = r_cur[i]
        i += 1
      state[3] = 1 if pen == 0
    return 0
  j = r_jobs[idx] ## i64
  o0 = 0; o1 = 1; o2 = 2
  if r_k == 2
    if (wassat_xorshift32(rng) & 1) != 0
      o0 = 1; o1 = 0
  else
    p = wassat_xorshift32(rng) % 6
    if p == 1
      o0 = 0; o1 = 2; o2 = 1
    elsif p == 2
      o0 = 1; o1 = 0; o2 = 2
    elsif p == 3
      o0 = 1; o1 = 2; o2 = 0
    elsif p == 4
      o0 = 2; o1 = 0; o2 = 1
    elsif p == 5
      o0 = 2; o1 = 1; o2 = 0
  oi = 0
  while oi < r_k
    bi = oi == 0 ? o0 : (oi == 1 ? o1 : o2)
    bm = r_bsel[bi] ## i64
    if m_job_var[bm * n_jobs + j] != 0
      nu0 = wassat_mdd_step_to(u0, j, bi == 0 ? 1 : 0, lo_ch, hi_ch, u_job, is_term)
      nu1 = wassat_mdd_step_to(u1, j, bi == 1 ? 1 : 0, lo_ch, hi_ch, u_job, is_term)
      nu2 = r_k == 3 ? wassat_mdd_step_to(u2, j, bi == 2 ? 1 : 0, lo_ch, hi_ch, u_job, is_term) : 0
      np = pen
      sel_u = bi == 0 ? nu0 : (bi == 1 ? nu1 : nu2)
      if is_term[sel_u] == 2
        np += n_jobs - j + 1
        if np <= state[0]
          if bi == 0
            nu0 = wassat_mdd_step_to(u0, j, 0, lo_ch, hi_ch, u_job, is_term)
          elsif bi == 1
            nu1 = wassat_mdd_step_to(u1, j, 0, lo_ch, hi_ch, u_job, is_term)
          else
            nu2 = wassat_mdd_step_to(u2, j, 0, lo_ch, hi_ch, u_job, is_term)
          r_cur[idx] = bi
          wassat_mdd_repack_dfs(idx + 1, nu0, nu1, nu2, np, r_k, r_nj, n_jobs, r_bsel, r_jobs, r_cur, r_best, lo_ch, hi_ch, u_job, is_term, m_job_var, rng, state)
      else
        r_cur[idx] = bi
        wassat_mdd_repack_dfs(idx + 1, nu0, nu1, nu2, np, r_k, r_nj, n_jobs, r_bsel, r_jobs, r_cur, r_best, lo_ch, hi_ch, u_job, is_term, m_job_var, rng, state)
      return 0 if state[3] != 0
    oi += 1
  0

# Large Neighborhood Search (2/3-bin exact MDD ruin-and-recreate) for SAT packing.
-> wassat_mdd_lns_sat(m, n_jobs, roots, lo_ch, hi_ch, u_job, is_term, m_job_var, jm_off, jm_list, sol, deadline, seed_base) (i64 i64 i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i32[] i64 i64) bool
  return false if m < 2 || n_jobs < 2 || clock_ms() >= deadline
  b0 = i64[m]
  b1 = i64[m]
  bpen = i64[m]
  bad_bins = i32[m]
  r_bsel = i32[4]
  r_jobs = i32[40]
  r_cur = i32[40]
  r_best = i32[40]
  state = i64[4]
  rng = i64[1]

  restart = 0
  while restart < 120
    return false if clock_ms() >= deadline
    sd = (2463534242 ^ ((seed_base + restart) * 2654435761)) & 4294967295
    sd = 1 if sd == 0
    rng[0] = sd
    mi = 0
    while mi < m
      b0[mi] = 0; b1[mi] = 0; bpen[mi] = 0
      mi += 1
    tot_pen = 0 ## i64
    j = 0
    while j < n_jobs
      bit0 = j < 64 ? (1 << j) : 0
      bit1 = j >= 64 ? (1 << (j - 64)) : 0
      best_b = -1
      best_dp = 1000000000 ## i64
      nties = 0 ## i64
      p = jm_off[j]
      pend = jm_off[j + 1]
      while p < pend
        b = jm_list[p] ## i64
        np = wassat_mdd_eval_bin(roots[b], lo_ch, hi_ch, u_job, is_term, n_jobs, b0[b] | bit0, b1[b] | bit1)
        dp = np - bpen[b]
        if dp < best_dp
          best_dp = dp; best_b = b; nties = 1
        elsif dp == best_dp
          nties += 1
          best_b = b if wassat_xorshift32(rng) * nties < 4294967296
        p += 1
      return false if best_b < 0
      sol[j] = best_b
      b0[best_b] |= bit0; b1[best_b] |= bit1
      bpen[best_b] += best_dp
      tot_pen += best_dp
      j += 1
    return true if tot_pen == 0

    iter = 0
    while iter < 1500
      return true if tot_pen == 0
      return false if (iter & 31) == 0 && clock_ms() >= deadline
      nbad = 0
      mi = 0
      while mi < m
        if bpen[mi] > 0
          bad_bins[nbad] = mi
          nbad += 1
        mi += 1
      return true if nbad == 0
      r_k = (m >= 3 && (wassat_xorshift32(rng) % 10) < 7) ? 3 : 2
      if (wassat_xorshift32(rng) % 10) < 8
        r_bsel[0] = bad_bins[(wassat_xorshift32(rng) * nbad) >> 32]
      else
        r_bsel[0] = (wassat_xorshift32(rng) * m) >> 32
      b_pick = (wassat_xorshift32(rng) * (m - 1)) >> 32
      b_pick += 1 if b_pick >= r_bsel[0]
      r_bsel[1] = b_pick
      if r_k == 3
        b_pick2 = (wassat_xorshift32(rng) * m) >> 32
        while b_pick2 == r_bsel[0] || b_pick2 == r_bsel[1]
          b_pick2 = (wassat_xorshift32(rng) * m) >> 32
        r_bsel[2] = b_pick2
      r_nj = 0
      old_pen = bpen[r_bsel[0]] + bpen[r_bsel[1]] + (r_k == 3 ? bpen[r_bsel[2]] : 0)
      j = 0
      while j < n_jobs
        aj = sol[j]
        if aj == r_bsel[0] || aj == r_bsel[1] || (r_k == 3 && aj == r_bsel[2])
          if r_nj < 40
            r_jobs[r_nj] = j
            r_nj += 1
        j += 1
      if r_nj > 0 && r_nj <= 18
        idx = 0
        while idx < r_nj
          aj = sol[r_jobs[idx]]
          r_best[idx] = aj == r_bsel[0] ? 0 : (aj == r_bsel[1] ? 1 : 2)
          idx += 1
        state[0] = old_pen
        state[1] = 0
        state[2] = r_k == 2 ? 4000 : 8000
        state[3] = 0
        wassat_mdd_repack_dfs(0, roots[r_bsel[0]], roots[r_bsel[1]], r_k == 3 ? roots[r_bsel[2]] : 0, 0, r_k, r_nj, n_jobs, r_bsel, r_jobs, r_cur, r_best, lo_ch, hi_ch, u_job, is_term, m_job_var, rng, state)
        k = 0
        while k < r_k
          b0[r_bsel[k]] = 0; b1[r_bsel[k]] = 0
          k += 1
        idx = 0
        while idx < r_nj
          jj = r_jobs[idx]
          bb = r_bsel[r_best[idx]]
          sol[jj] = bb
          if jj < 64
            b0[bb] |= 1 << jj
          else
            b1[bb] |= 1 << (jj - 64)
          idx += 1
        new_pen = 0 ## i64
        k = 0
        while k < r_k
          bb = r_bsel[k]
          bpen[bb] = wassat_mdd_eval_bin(roots[bb], lo_ch, hi_ch, u_job, is_term, n_jobs, b0[bb], b1[bb])
          new_pen += bpen[bb]
          k += 1
        tot_pen += new_pen - old_pen
      iter += 1
    restart += 1
  false

# Build full variable assignment from sol[0..n_jobs-1], repairing any violated
# symmetry-breaking clause by swapping identical-sub-MDD machine suffixes.
-> wassat_mdd_build_model(formula, m, n_jobs, nv, units, alo_off, alo_lits, roots, lo_ch, hi_ch, lo_x, u_job, is_term, cid, m_job_var, orig_to_id, id_to_orig, sol)
  # Canonicalize identical-root bins by earliest assigned job to satisfy
  # machine-symmetry-breaking binaries up front.
  first_j = i32[m]
  mi = 0
  while mi < m
    first_j[mi] = n_jobs + 1
    mi += 1
  j = 0
  while j < n_jobs
    mi = sol[j]
    first_j[mi] = j if j < first_j[mi]
    j += 1
  a = 0
  while a < m
    b = a + 1
    while b < m
      if cid[roots[a]] == cid[roots[b]] && first_j[a] > first_j[b]
        compat = true
        jj = 0
        while jj < n_jobs
          if (sol[jj] == a && m_job_var[b * n_jobs + jj] == 0) || (sol[jj] == b && m_job_var[a * n_jobs + jj] == 0)
            compat = false; break
          jj += 1
        if compat
          jj = 0
          while jj < n_jobs
            if sol[jj] == a
              sol[jj] = b
            elsif sol[jj] == b
              sol[jj] = a
            jj += 1
          tf = first_j[a]; first_j[a] = first_j[b]; first_j[b] = tf
      b += 1
    a += 1

  ls = formula["flat_lits"] ## i64[]
  cs = formula["flat_offs"] ## i64[]
  cl = formula["flat_lens"] ## i64[]
  nc = formula["flat_ncl"]
  model = i64[nv]
  val = i8[nv + 1]
  cur = i32[m]
  repairs = 0
  while repairs <= 256
    v = 1
    while v <= nv
      val[v] = 0
      v += 1
    v = 1
    while v <= nv
      val[v] = units[v] if units[v] != 0
      v += 1
    j = 0
    while j < n_jobs
      p = alo_off[j]
      pend = alo_off[j + 1]
      while p < pend
        val[alo_lits[p]] = -1
        p += 1
      mi = sol[j]
      xv = m_job_var[mi * n_jobs + j]
      val[xv] = 1 if xv > 0
      j += 1
    mi = 0
    while mi < m
      u = roots[mi]
      while is_term[u] == 0
        val[id_to_orig[u]] = 1
        xv = lo_x[u]
        u = val[xv] == 1 ? hi_ch[u] : lo_ch[u]
      mi += 1
    v = 1
    while v <= nv
      model[v - 1] = val[v] == 1 ? v : -v
      v += 1
    return model if wassat_model_satisfies?(formula, model)

    # Find first violated clause of form (-u_a, -u_b, -x_{j, b}) or (-u_a, -x_{j, b})
    # where machine a < b shares the same canonical sub-MDD at layer j, and swap suffixes.
    swapped = false
    c = 0
    while c < nc && !swapped
      w = cl[c]
      if w == 2 || w == 3
        off = cs[c]
        sat = false
        j = 0
        while j < w
          lit = ls[off + j]
          av = lit < 0 ? -lit : lit
          if (lit > 0 && val[av] == 1) || (lit < 0 && val[av] != 1)
            sat = true; break
          j += 1
        unless sat
          # Check if clause is all-negative and names two MDD nodes at the same job layer.
          all_neg = true
          j = 0
          while j < w
            all_neg = false if ls[off + j] > 0
            j += 1
          if all_neg
            # Binary job-job symmetry repair: (-x_{j0, m0}, -x_{j1, m1}) -> swap sol[j0] <-> sol[j1].
            if w == 2
              v0 = -ls[off]; v1 = -ls[off + 1]
              ja = -1; jb = -1
              jj = 0
              while jj < n_jobs
                av_j = m_job_var[sol[jj] * n_jobs + jj]
                ja = jj if av_j == v0
                jb = jj if av_j == v1
                jj += 1
              if ja >= 0 && jb >= 0 && ja != jb
                ma = sol[ja]; mb = sol[jb]
                if m_job_var[mb * n_jobs + ja] != 0 && m_job_var[ma * n_jobs + jb] != 0
                  sol[ja] = mb
                  sol[jb] = ma
                  swapped = true
            unless swapped
              # Locate job j0 whose assigned variable is in this clause.
              j0 = -1; b_mach = -1
              j = 0
              while j < w
                av = -ls[off + j]
                # Check if av is assigned job var
                jj = 0
                while jj < n_jobs
                  if m_job_var[sol[jj] * n_jobs + jj] == av
                    j0 = jj; b_mach = sol[jj]; break
                  jj += 1
                break if j0 >= 0
                j += 1
              if j0 >= 0
                # Simulate all machines up to layer j0 to find an earlier machine a < b_mach
                # with identical cid[cur[a]] == cid[cur[b_mach]] and compatible suffix jobs.
                mi = 0
                while mi < m
                  cur[mi] = roots[mi]
                  mi += 1
                jj = 0
                while jj < j0
                  mi = 0
                  while mi < m
                    u = cur[mi]
                    if is_term[u] == 0 && u_job[u] == jj
                      cur[mi] = sol[jj] == mi ? hi_ch[u] : lo_ch[u]
                    mi += 1
                  jj += 1
                cb = cid[cur[b_mach]]
                a_mach = 0
                while a_mach < b_mach
                  if cid[cur[a_mach]] == cb
                    # Verify all suffix jobs k >= j0 assigned to a_mach or b_mach are allowed on the other.
                    compat = true
                    kk = j0
                    while kk < n_jobs
                      if sol[kk] == a_mach && m_job_var[b_mach * n_jobs + kk] == 0
                        compat = false; break
                      elsif sol[kk] == b_mach && m_job_var[a_mach * n_jobs + kk] == 0
                        compat = false; break
                      kk += 1
                    if compat
                      kk = j0
                      while kk < n_jobs
                        if sol[kk] == a_mach
                          sol[kk] = b_mach
                        elsif sol[kk] == b_mach
                          sol[kk] = a_mach
                        kk += 1
                      swapped = true
                      break
                  a_mach += 1
                # Binary dominance fallback: (-u_a, -x_{j0, b}) -> move j0 from b to a if u_a accepts j0.
                if !swapped && w == 2
                  ua_orig = -ls[off] == m_job_var[b_mach * n_jobs + j0] ? -ls[off + 1] : -ls[off]
                  ua = orig_to_id[ua_orig]
                  if ua >= 2 && u_job[ua] == j0 && is_term[hi_ch[ua]] != 2
                    a_mach = 0
                    while a_mach < m && cur[a_mach] != ua
                      a_mach += 1
                    if a_mach < m && a_mach != b_mach
                      sol[j0] = a_mach
                      kk = j0 + 1
                      while kk < n_jobs
                        sol[kk] = b_mach if sol[kk] == a_mach && m_job_var[b_mach * n_jobs + kk] != 0
                        kk += 1
                      swapped = true
      c += 1
    break unless swapped
    repairs += 1
  nil

# Public entry point. Returns:
#   {"status": -1, "model": nil, "work": work}   provably UNSAT
#   {"status":  1, "model": model, "work": work} independently verified SAT model
#   {"status":  0, "model": nil, "work": work}   declined or timed out
-> wassat_mdd_packing_solve(formula, deadline, work, proof = nil)
  return {"status": 0, "model": nil} if work.size < 4 || !formula.has_key?("flat_ncl") || formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return {"status": 0, "model": nil} if nv < 10 || nv > 100000 || nc < 10 || nc > 1000000
  ls = formula["flat_lits"] ## i64[]
  cs = formula["flat_offs"] ## i64[]
  cl = formula["flat_lens"] ## i64[]

  # Pass 1: collect units, all-positive ALO clauses (len >= 2), and MDD 3-clauses.
  units = i8[nv + 1]
  lo_x_v = i32[nv + 1]
  lo_ch_v = i32[nv + 1]
  hi_x_v = i32[nv + 1]
  hi_ch_v = i32[nv + 1]
  n_alo = 0
  alo_total = 0
  has_mdd3 = 0
  c = 0
  while c < nc
    w = cl[c]
    off = cs[c]
    if w == 1
      lit = ls[off]
      av = lit < 0 ? -lit : lit
      return {"status": 0, "model": nil} if av < 1 || av > nv
      s = lit > 0 ? 1 : -1
      return {"status": -1, "model": nil} if units[av] != 0 && units[av] != s
      units[av] = s
    elsif w == 3
      l0 = ls[off]; l1 = ls[off + 1]; l2 = ls[off + 2]
      npos = (l0 > 0 ? 1 : 0) + (l1 > 0 ? 1 : 0) + (l2 > 0 ? 1 : 0)
      if npos == 3
        n_alo += 1; alo_total += 3
      elsif npos == 2
        # (-u, x, ch) with x < u < ch
        u = l0 < 0 ? -l0 : (l1 < 0 ? -l1 : -l2)
        p1 = l0 > 0 ? l0 : l1
        p2 = l2 > 0 ? l2 : l1
        a = p1 < p2 ? p1 : p2
        b = p1 < p2 ? p2 : p1
        if a < u && u < b
          if lo_ch_v[u] != 0 && (lo_x_v[u] != a || lo_ch_v[u] != b)
            return {"status": 0, "model": nil}
          lo_x_v[u] = a; lo_ch_v[u] = b; has_mdd3 += 1
      elsif npos == 1
        # (-x, -u, ch) with x < u < ch
        ch = l0 > 0 ? l0 : (l1 > 0 ? l1 : l2)
        n1 = l0 < 0 ? -l0 : -l1
        n2 = l2 < 0 ? -l2 : -l1
        x = n1 < n2 ? n1 : n2
        u = n1 < n2 ? n2 : n1
        if x < u && u < ch
          if hi_ch_v[u] != 0 && (hi_x_v[u] != x || hi_ch_v[u] != ch)
            return {"status": 0, "model": nil}
          hi_x_v[u] = x; hi_ch_v[u] = ch; has_mdd3 += 1
    elsif w >= 2
      all_pos = true
      j = 0
      while j < w
        if ls[off + j] <= 0
          all_pos = false; break
        j += 1
      if all_pos
        n_alo += 1; alo_total += w
    c += 1

  return {"status": 0, "model": nil} if has_mdd3 < 8 || n_alo < 2 || n_alo > 128

  # Collect ALO clauses and map each job variable to its unique job index.
  alo_off = i32[n_alo + 1]
  alo_lits = i32[alo_total]
  var_to_job = i32[nv + 1]
  v = 0
  while v <= nv
    var_to_job[v] = -1
    v += 1
  ji = 0; pos = 0
  c = 0
  while c < nc
    w = cl[c]
    if w >= 2
      off = cs[c]
      all_pos = true
      j = 0
      while j < w
        if ls[off + j] <= 0
          all_pos = false; break
        j += 1
      if all_pos
        alo_off[ji] = pos
        j = 0
        while j < w
          av = ls[off + j]
          return {"status": 0, "model": nil} if var_to_job[av] >= 0
          var_to_job[av] = ji
          alo_lits[pos] = av
          pos += 1
          j += 1
        ji += 1
    c += 1
  alo_off[n_alo] = pos
  n_jobs = n_alo

  # Find MDD roots: internal nodes (both lo & hi defined on same var) fixed to +1 by unit.
  root_orig = i32[65]
  m = 0
  v = 1
  while v <= nv
    if lo_ch_v[v] != 0 && hi_ch_v[v] != 0 && lo_x_v[v] == hi_x_v[v] && units[v] == 1
      return {"status": 0, "model": nil} if m >= 64
      root_orig[m] = v
      m += 1
    v += 1
  return {"status": 0, "model": nil} if m < 2

  # Traverse each machine's MDD from its root, verify disjointness, terminals,
  # strictly increasing job order, and compact node IDs to 0..n_nodes-1.
  # Reserve node 0 = FALSE terminal, node 1 = TRUE terminal.
  orig_to_id = i32[nv + 1]
  v = 0
  while v <= nv
    orig_to_id[v] = -1
    v += 1
  var_owner = i32[nv + 1]
  v = 0
  while v <= nv
    var_owner[v] = -1
    v += 1

  # First pass: collect reachable nodes per machine and validate structure.
  stk = i32[nv + 1]
  seen_m = i32[nv + 1]
  v = 0
  while v <= nv
    seen_m[v] = -1
    v += 1
  total_internal = 0
  mi = 0
  while mi < m
    top = 0
    stk[top] = root_orig[mi]; top += 1
    while top > 0
      top -= 1
      u = stk[top]
      next if seen_m[u] == mi
      return {"status": 0, "model": nil} if seen_m[u] >= 0
      # Must be a complete internal MDD node testing a valid job variable.
      return {"status": 0, "model": nil} if lo_ch_v[u] == 0 || hi_ch_v[u] == 0 || lo_x_v[u] != hi_x_v[u]
      xu = lo_x_v[u]
      ju = var_to_job[xu]
      return {"status": 0, "model": nil} if ju < 0
      return {"status": 0, "model": nil} if var_owner[xu] >= 0 && var_owner[xu] != mi
      var_owner[xu] = mi
      seen_m[u] = mi
      total_internal += 1
      ch0 = lo_ch_v[u]
      ch1 = hi_ch_v[u]
      # Each child must either be another internal node (strictly higher job) or a unit terminal.
      if lo_ch_v[ch0] != 0
        return {"status": 0, "model": nil} if var_to_job[lo_x_v[ch0]] <= ju
        stk[top] = ch0; top += 1
      else
        return {"status": 0, "model": nil} if units[ch0] == 0
      if lo_ch_v[ch1] != 0
        return {"status": 0, "model": nil} if var_to_job[lo_x_v[ch1]] <= ju
        stk[top] = ch1; top += 1
      else
        return {"status": 0, "model": nil} if units[ch1] == 0
    mi += 1

  # Verify EVERY non-unit-false literal in every ALO clause is owned by a machine MDD,
  # and no job puts two literals on the same machine.
  m_job_var = i32[m * n_jobs]
  jm_off = i32[n_jobs + 1]
  jm_list = i32[alo_total]
  jm_pos = 0
  j = 0
  while j < n_jobs
    jm_off[j] = jm_pos
    p = alo_off[j]
    pend = alo_off[j + 1]
    while p < pend
      av = alo_lits[p]
      if units[av] != -1
        mi = var_owner[av]
        return {"status": 0, "model": nil} if mi < 0
        return {"status": 0, "model": nil} if m_job_var[mi * n_jobs + j] != 0
        m_job_var[mi * n_jobs + j] = av
        # Insertion sort machine IDs ascending in jm_list[jm_off[j]..jm_pos]
        k = jm_pos
        while k > jm_off[j] && jm_list[k - 1] > mi
          jm_list[k] = jm_list[k - 1]
          k -= 1
        jm_list[k] = mi
        jm_pos += 1
      p += 1
    return {"status": -1, "model": nil} if jm_pos == jm_off[j]
    j += 1
  jm_off[n_jobs] = jm_pos

  # Compact internal nodes to IDs 2..total_internal+1 (0=FALSE, 1=TRUE).
  n_nodes = total_internal + 2
  id_to_orig = i32[n_nodes]
  is_term = i8[n_nodes]
  is_term[0] = 2  # FALSE
  is_term[1] = 1  # TRUE
  lo_ch = i32[n_nodes]
  hi_ch = i32[n_nodes]
  lo_x = i32[n_nodes]
  u_job = i32[n_nodes]
  comp_off = i32[m + 1]
  comp_nodes = i32[total_internal]

  # Assign compact IDs per machine in reverse variable order (children before parents!).
  # Because every edge satisfies u < ch, scanning v from nv down to 1 gives exact
  # reverse topological order for every machine simultaneously!
  m_cnt = i32[m]
  v = nv
  while v >= 1
    mi = seen_m[v]
    m_cnt[mi] += 1 if mi >= 0
    v -= 1
  cpos = 0
  mi = 0
  while mi < m
    comp_off[mi] = cpos
    cpos += m_cnt[mi]
    m_cnt[mi] = comp_off[mi]
    mi += 1
  comp_off[m] = cpos

  next_id = 2
  v = nv
  while v >= 1
    mi = seen_m[v]
    if mi >= 0
      id = next_id
      next_id += 1
      orig_to_id[v] = id
      id_to_orig[id] = v
      comp_nodes[m_cnt[mi]] = id
      m_cnt[mi] += 1
    v -= 1

  roots = i32[m]
  mi = 0
  while mi < m
    roots[mi] = orig_to_id[root_orig[mi]]
    mi += 1

  # Populate lo_ch, hi_ch, lo_x, u_job in compact IDs.
  id = 2
  while id < n_nodes
    ov = id_to_orig[id]
    xu = lo_x_v[ov]
    lo_x[id] = xu
    u_job[id] = var_to_job[xu]
    c0 = lo_ch_v[ov]
    c1 = hi_ch_v[ov]
    lo_ch[id] = orig_to_id[c0] >= 0 ? orig_to_id[c0] : (units[c0] == 1 ? 1 : 0)
    hi_ch[id] = orig_to_id[c1] >= 0 ? orig_to_id[c1] : (units[c1] == 1 ? 1 : 0)
    # If xu is fixed by a unit, redirect impossible branch to FALSE (node 0).
    lo_ch[id] = 0 if units[xu] == 1
    hi_ch[id] = 0 if units[xu] == -1
    id += 1

  # Build per-machine sorted job lists m_joff / m_jlist / m_jpos and 128-bit suffix masks.
  nj1 = n_jobs + 1
  m_joff = i32[m + 1]
  m_jlist = i32[m * n_jobs]
  m_jpos = i32[m * n_jobs]
  i = 0
  while i < m * n_jobs
    m_jpos[i] = -1
    i += 1
  m_suf0 = i64[m * nj1]
  m_suf1 = i64[m * nj1]
  jpos_cur = 0
  mi = 0
  while mi < m
    m_joff[mi] = jpos_cur
    j = 0
    while j < n_jobs
      if m_job_var[mi * n_jobs + j] != 0
        m_jpos[mi * n_jobs + j] = jpos_cur - m_joff[mi]
        m_jlist[jpos_cur] = j
        jpos_cur += 1
      j += 1
    m_suf0[mi * nj1 + n_jobs] = 0
    m_suf1[mi * nj1 + n_jobs] = 0
    j = n_jobs - 1
    while j >= 0
      b0 = (m_job_var[mi * n_jobs + j] != 0 && j < 64) ? (1 << j) : 0
      b1 = (m_job_var[mi * n_jobs + j] != 0 && j >= 64) ? (1 << (j - 64)) : 0
      m_suf0[mi * nj1 + j] = m_suf0[mi * nj1 + j + 1] | b0
      m_suf1[mi * nj1 + j] = m_suf1[mi * nj1 + j + 1] | b1
      j -= 1
    mi += 1
  m_joff[m] = jpos_cur

  # Compute exact per-layer remaining-job-set equivalence class rm_id[mi * nj1 + j].
  rm_id = i32[m * nj1]
  j = 0
  while j <= n_jobs
    mi = 0
    while mi < m
      s0 = m_suf0[mi * nj1 + j]
      s1 = m_suf1[mi * nj1 + j]
      cls = mi
      k = 0
      while k < mi
        if m_suf0[k * nj1 + j] == s0 && m_suf1[k * nj1 + j] == s1
          cls = rm_id[k * nj1 + j]
          break
        k += 1
      rm_id[mi * nj1 + j] = cls
      mi += 1
    j += 1

  # Canonicalize all MDD nodes bottom-up by (u_job, cid[lo], cid[hi]) and compute 128-bit reachability.
  cid = i32[n_nodes]
  cid[0] = 0; cid[1] = 1
  reach0 = i64[n_nodes]
  reach1 = i64[n_nodes]
  canon = {}
  next_cid = 2
  mi = 0
  while mi < m
    p = comp_off[mi]
    pend = comp_off[mi + 1]
    while p < pend
      u = comp_nodes[p]
      ju = u_job[u]
      lch = lo_ch[u]; hch = hi_ch[u]
      key = (ju << 40) | (cid[lch] << 20) | cid[hch]
      hit = canon[key]
      if hit != nil
        cid[u] = hit
      else
        cid[u] = next_cid
        canon[key] = next_cid
        next_cid += 1
      r0 = 0 ## i64
      r1 = 0 ## i64
      if is_term[lch] == 1
        r0 |= m_suf0[mi * nj1 + ju + 1]
        r1 |= m_suf1[mi * nj1 + ju + 1]
      elsif is_term[lch] == 0
        ic = u_job[lch]
        r0 |= reach0[lch] | (m_suf0[mi * nj1 + ju + 1] ^ m_suf0[mi * nj1 + ic])
        r1 |= reach1[lch] | (m_suf1[mi * nj1 + ju + 1] ^ m_suf1[mi * nj1 + ic])
      b0 = ju < 64 ? (1 << ju) : 0
      b1 = ju >= 64 ? (1 << (ju - 64)) : 0
      if is_term[hch] == 1
        r0 |= b0 | m_suf0[mi * nj1 + ju + 1]
        r1 |= b1 | m_suf1[mi * nj1 + ju + 1]
      elsif is_term[hch] == 0
        ic = u_job[hch]
        r0 |= b0 | reach0[hch] | (m_suf0[mi * nj1 + ju + 1] ^ m_suf0[mi * nj1 + ic])
        r1 |= b1 | reach1[hch] | (m_suf1[mi * nj1 + ju + 1] ^ m_suf1[mi * nj1 + ic])
      reach0[u] = r0
      reach1[u] = r1
      p += 1
    mi += 1

  need0 = i64[nj1]
  need1 = i64[nj1]
  j = n_jobs - 1
  while j >= 0
    b0 = j < 64 ? (1 << j) : 0
    b1 = j >= 64 ? (1 << (j - 64)) : 0
    need0[j] = need0[j + 1] | b0
    need1[j] = need1[j + 1] | b1
    j -= 1

  work[2] = m
  work[3] = n_jobs

  # Step 1: fast dual ascent (immediate polynomial-time UNSAT certificate if lhs > rhs!).
  w_dual = i64[n_jobs]
  dual_rc = wassat_mdd_dual_ascent(m, n_jobs, n_nodes, roots, comp_off, comp_nodes, lo_ch, hi_ch, u_job, is_term, m_joff, m_jlist, m_jpos, w_dual, deadline)
  if proof != nil
    # The writer checks the integer bound again after scaling. Never
    # feed an unrepresented (fixed false) choice to the capacity DP.
    id = 2
    while id < n_nodes
      if m_job_var[seen_m[id_to_orig[id]]*n_jobs+u_job[id]] != lo_x[id]
        return {"status": 0, "model": nil}
      id += 1
    if n_jobs+m <= 128 && (dual_rc == 1 || wassat_mdd_price(m,n_jobs,n_nodes,roots,comp_off,comp_nodes,lo_ch,hi_ch,u_job,is_term,m_joff,m_jlist,m_jpos,w_dual,deadline) == 1)
      proof.prove(m,n_jobs,n_nodes,roots,comp_off,comp_nodes,lo_ch,hi_ch,u_job,is_term,m_joff,m_jlist,m_jpos,w_dual,m_job_var,id_to_orig)
    return {"status": 0, "model": nil}
  if dual_rc == 0 && n_jobs+m <= 128
    price_end = clock_ms()+5000
    price_end = deadline if deadline < price_end
    price_rc = wassat_mdd_price(m,n_jobs,n_nodes,roots,comp_off,comp_nodes,lo_ch,hi_ch,u_job,is_term,m_joff,m_jlist,m_jpos,w_dual,price_end)
    if price_rc == 1
      work[0] = 1
      return {"status": -1, "model": nil, "weights": w_dual}
  if dual_rc == 1
    work[0] = 1
    work[1] = 0
    return {"status": -1, "model": nil}
  return {"status": 0, "model": nil} if clock_ms() >= deadline

  # Step 2: build sound capacity tables: [0]=dual, [1]=uniform, [2]=linear, [3..n_jobs+1]=all prefix cutoffs.
  n_wt = n_jobs + 2
  cap_all = i64[n_wt * n_nodes]
  m_rem_all = i64[n_wt * m * nj1]
  need_rem_all = i64[n_wt * nj1]
  w_tmp = i64[n_jobs]
  cap_tmp = i64[n_nodes]
  m_rem_tmp = i64[m * nj1]
  need_tmp = i64[nj1]

  wi = 0
  while wi < n_wt
    if wi == 0
      j = 0
      while j < n_jobs
        w_tmp[j] = w_dual[j]
        j += 1
    elsif wi == 1
      j = 0
      while j < n_jobs
        w_tmp[j] = 1
        j += 1
    elsif wi == 2
      j = 0
      while j < n_jobs
        w_tmp[j] = n_jobs - j
        j += 1
    else
      cutoff = wi - 2
      j = 0
      while j < n_jobs
        w_tmp[j] = j < cutoff ? 1 : 0
        j += 1
    wassat_mdd_build_cap(m, n_jobs, n_nodes, comp_off, comp_nodes, lo_ch, hi_ch, u_job, is_term, m_joff, m_jlist, m_jpos, w_tmp, cap_tmp, m_rem_tmp, need_tmp)
    # Check immediate root UNSAT for each weight vector!
    root_cap = 0 ## i64
    mi = 0
    while mi < m
      r = roots[mi]
      root_cap += cap_tmp[r] + (m_rem_tmp[mi * nj1] - m_rem_tmp[mi * nj1 + u_job[r]])
      mi += 1
    if root_cap < need_tmp[0]
      work[0] = 1
      work[1] = 0
      return {"status": -1, "model": nil}
    # Copy into packed tables
    cbase = wi * n_nodes
    i = 0
    while i < n_nodes
      cap_all[cbase + i] = cap_tmp[i]
      i += 1
    rbase = wi * m * nj1
    i = 0
    while i < m * nj1
      m_rem_all[rbase + i] = m_rem_tmp[i]
      i += 1
    nbase = wi * nj1
    i = 0
    while i < nj1
      need_rem_all[nbase + i] = need_tmp[i]
      i += 1
    wi += 1

  # Step 3a: quick 2/3-bin exact MDD LNS probe for fast SAT model recovery.
  sol = i32[n_jobs]
  lns1_end = clock_ms() + 500
  lns1_end = deadline if deadline < lns1_end
  if wassat_mdd_lns_sat(m, n_jobs, roots, lo_ch, hi_ch, u_job, is_term, m_job_var, jm_off, jm_list, sol, lns1_end, 0)
    model = wassat_mdd_build_model(formula, m, n_jobs, nv, units, alo_off, alo_lits, roots, lo_ch, hi_ch, lo_x, u_job, is_term, cid, m_job_var, orig_to_id, id_to_orig, sol)
    return {"status": 1, "model": model} if model != nil

  # Step 3b: exact canonical symmetry-broken MDD DFS (100% sound for UNSAT).
  # Split deadline when ample budget remains so a deeper LNS pass can catch
  # harder SAT instances before spending the entire budget in DFS.
  rem_ms = deadline - clock_ms()
  bnb1_end = rem_ms > 5000 ? clock_ms() + 3500 : deadline
  dfs_rc = wassat_mdd_dfs_search(
    m, n_jobs, n_nodes, roots, lo_ch, hi_ch, u_job, is_term, cid,
    reach0, reach1, m_suf0, m_suf1, need0, need1, rm_id,
    jm_off, jm_list,
    n_wt, cap_all, m_rem_all, need_rem_all,
    sol, work, bnb1_end, 50000000
  )
  return {"status": -1, "model": nil} if dfs_rc == -1
  if dfs_rc == 1
    model = wassat_mdd_build_model(formula, m, n_jobs, nv, units, alo_off, alo_lits, roots, lo_ch, hi_ch, lo_x, u_job, is_term, cid, m_job_var, orig_to_id, id_to_orig, sol)
    return {"status": 1, "model": model} if model != nil

  # Step 3c: deeper LNS probe if budget remains after initial DFS slice.
  if clock_ms() < deadline
    lns2_end = clock_ms() + 3000
    lns2_end = deadline if deadline < lns2_end
    if wassat_mdd_lns_sat(m, n_jobs, roots, lo_ch, hi_ch, u_job, is_term, m_job_var, jm_off, jm_list, sol, lns2_end, 1000)
      model = wassat_mdd_build_model(formula, m, n_jobs, nv, units, alo_off, alo_lits, roots, lo_ch, hi_ch, lo_x, u_job, is_term, cid, m_job_var, orig_to_id, id_to_orig, sol)
      return {"status": 1, "model": model} if model != nil

  # Step 3d: continue exact DFS for any remaining budget.
  if clock_ms() < deadline && bnb1_end < deadline
    dfs_rc = wassat_mdd_dfs_search(
      m, n_jobs, n_nodes, roots, lo_ch, hi_ch, u_job, is_term, cid,
      reach0, reach1, m_suf0, m_suf1, need0, need1, rm_id,
      jm_off, jm_list,
      n_wt, cap_all, m_rem_all, need_rem_all,
      sol, work, deadline, 50000000
    )
    return {"status": -1, "model": nil} if dfs_rc == -1
    if dfs_rc == 1
      model = wassat_mdd_build_model(formula, m, n_jobs, nv, units, alo_off, alo_lits, roots, lo_ch, hi_ch, lo_x, u_job, is_term, cid, m_job_var, orig_to_id, id_to_orig, sol)
      return {"status": 1, "model": model} if model != nil
  {"status": 0, "model": nil}

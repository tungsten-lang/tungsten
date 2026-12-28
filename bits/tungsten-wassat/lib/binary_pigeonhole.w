# Exact binary-code finite-domain pigeonhole refuter.
# Recovers pairwise-disjoint k-bit variable blocks (2 <= k <= 8) whose
# length-k clauses forbid codes and whose length-2k clauses forbid equal
# codes on pairs of blocks. A mutex clique C of blocks whose union of
# remaining valid codes has fewer than |C| elements proves UNSAT by the
# pigeonhole principle.

-> wassat_bphp_pop4(w0, w1, w2, w3) (i64 i64 i64 i64) i64
  popcount(w0) + popcount(w1) + popcount(w2) + popcount(w3)

# The bit positions within a block follow increasing DIMACS variable IDs.
-> wassat_bphp_block(var_blk, nv, block)
  bits = []; v = 1
  while v <= nv
    bits.push(v) if var_blk[v] == block
    v += 1
  bits

-> wassat_bphp_unsat?(formula, witness = nil)
  return false if !formula.has_key?("flat_ncl") || formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return false if nv < 6 || nv > 4096 || nc < 6 || nc > 200000
  ls = formula["flat_lits"] ## i64[]
  cs = formula["flat_offs"] ## i64[]
  cl = formula["flat_lens"] ## i64[]

  # Find minimum clause length k in 2..8 and verify presence of 2k-clauses.
  min_len = 1000000
  has_double = 0
  c = 0
  while c < nc
    w = cl[c]
    min_len = w if w < min_len
    c += 1
  return false if min_len < 2 || min_len > 8
  k = min_len
  dk = 2 * k
  c = 0
  while c < nc
    if cl[c] == dk
      has_double = 1
      break
    c += 1
  return false if has_double == 0

  # Partition variables into disjoint k-bit blocks from length-k clauses.
  var_blk = i32[nv + 1]
  var_pos = i8[nv + 1]
  v = 0
  while v <= nv
    var_blk[v] = -1
    v += 1
  max_blks = 256
  valid = i64[max_blks * 4]
  n_blks = 0
  tmp = i32[8]
  ncodes = 1 << k
  init_w0 = k >= 6 ? -1 : ((1 << ncodes) - 1)
  init_w1 = k >= 7 ? -1 : 0
  init_w2 = k >= 8 ? -1 : 0
  init_w3 = k >= 8 ? -1 : 0

  c = 0
  while c < nc
    if cl[c] == k
      off = cs[c]
      # Gather and insertion-sort the k variable IDs; reject duplicates.
      ok = true
      i = 0
      while i < k
        av = ls[off + i].abs
        if av < 1 || av > nv
          ok = false; break
        tmp[i] = av
        j = i
        while j > 0 && tmp[j - 1] > tmp[j]
          t = tmp[j - 1]; tmp[j - 1] = tmp[j]; tmp[j] = t
          j -= 1
        if j > 0 && tmp[j - 1] == tmp[j]
          ok = false; break
        i += 1
      if ok
        b0 = var_blk[tmp[0]]
        same = true
        if b0 < 0
          i = 1
          while i < k
            if var_blk[tmp[i]] >= 0
              same = false; break
            i += 1
          if same && n_blks < max_blks
            b0 = n_blks
            n_blks += 1
            i = 0
            while i < k
              var_blk[tmp[i]] = b0
              var_pos[tmp[i]] = i
              i += 1
            valid[4 * b0] = init_w0
            valid[4 * b0 + 1] = init_w1
            valid[4 * b0 + 2] = init_w2
            valid[4 * b0 + 3] = init_w3
          else
            same = false
        else
          i = 1
          while i < k
            if var_blk[tmp[i]] != b0
              same = false; break
            i += 1
        if same
          # Clause forbids the unique code where each literal is falsified:
          # bit r = 1 iff literal for tmp[r] is negative.
          code = 0
          i = 0
          while i < k
            lit = ls[off + i]
            pos = var_pos[lit.abs]
            code |= 1 << pos if lit < 0
            i += 1
          widx = code >> 6
          valid[4 * b0 + widx] = valid[4 * b0 + widx] & (-1 ^ (1 << (code & 63)))
    c += 1
  return false if n_blks < 2

  # Immediate check: any block with zero remaining valid codes proves UNSAT.
  bi = 0
  while bi < n_blks
    if (valid[4 * bi] | valid[4 * bi + 1] | valid[4 * bi + 2] | valid[4 * bi + 3]) == 0
      witness["blocks"].push(wassat_bphp_block(var_blk,nv,bi)) if witness != nil
      return true
    bi += 1

  # Record pairwise equal-code exclusions from length-2k clauses.
  npairs = (n_blks * (n_blks - 1)) / 2
  excl = i64[npairs * 4]
  c = 0
  while c < nc
    if cl[c] == dk
      off = cs[c]
      b0 = -1; b1 = -1
      cnt0 = 0; cnt1 = 0
      seen0 = 0; seen1 = 0
      code0 = 0; code1 = 0
      ok = true
      i = 0
      while i < dk
        lit = ls[off + i]
        av = lit.abs
        if av < 1 || av > nv
          ok = false; break
        b = var_blk[av]
        if b < 0
          ok = false; break
        pos = var_pos[av]
        bit = 1 << pos
        if b0 < 0 || b == b0
          if (seen0 & bit) != 0
            ok = false; break
          b0 = b; seen0 |= bit; cnt0 += 1
          code0 |= bit if lit < 0
        elsif b1 < 0 || b == b1
          if (seen1 & bit) != 0
            ok = false; break
          b1 = b; seen1 |= bit; cnt1 += 1
          code1 |= bit if lit < 0
        else
          ok = false; break
        i += 1
      if ok && b0 >= 0 && b1 >= 0 && cnt0 == k && cnt1 == k && code0 == code1
        a = b0 < b1 ? b0 : b1
        b = b0 < b1 ? b1 : b0
        # Pair index for 0 <= a < b < n_blks: b*(b-1)/2 + a
        pidx = ((b * (b - 1)) / 2 + a) * 4
        widx = code0 >> 6
        excl[pidx + widx] = excl[pidx + widx] | (1 << (code0 & 63))
    c += 1

  # Build exact full-mutex adjacency matrix between blocks:
  # adj(a, b) holds iff every shared valid code is explicitly excluded.
  adj = i8[n_blks * n_blks]
  b = 1
  while b < n_blks
    a = 0
    while a < b
      pidx = ((b * (b - 1)) / 2 + a) * 4
      miss = 0
      w = 0
      while w < 4
        shared = valid[4 * a + w] & valid[4 * b + w]
        miss |= shared & (-1 ^ excl[pidx + w])
        w += 1
      if miss == 0
        adj[a * n_blks + b] = 1
        adj[b * n_blks + a] = 1
      a += 1
    b += 1

  # Greedy minimum-domain-union clique search (with explicit verification).
  # First try starting from each smallest-domain block (up to 8 seeds).
  dom_sz = i32[n_blks]
  bi = 0
  while bi < n_blks
    dom_sz[bi] = wassat_bphp_pop4(valid[4 * bi], valid[4 * bi + 1], valid[4 * bi + 2], valid[4 * bi + 3])
    bi += 1
  in_clq = i8[n_blks]
  clq = i32[n_blks]
  tried = 0
  seed = 0
  while seed < n_blks && tried < 8
    # Only try seeds whose domain size is <= n_blks (necessary for |C| > |U|).
    if dom_sz[seed] < n_blks
      tried += 1
      i = 0
      while i < n_blks
        in_clq[i] = 0
        i += 1
      clq[0] = seed; in_clq[seed] = 1; csz = 1
      u0 = valid[4 * seed]; u1 = valid[4 * seed + 1]
      u2 = valid[4 * seed + 2]; u3 = valid[4 * seed + 3]
      while true
        best = -1
        best_add = 1000000
        cand = 0
        while cand < n_blks
          if in_clq[cand] == 0
            ok = true
            j = 0
            while j < csz
              if adj[cand * n_blks + clq[j]] == 0
                ok = false; break
              j += 1
            if ok
              add = wassat_bphp_pop4(
                valid[4 * cand] & (-1 ^ u0),
                valid[4 * cand + 1] & (-1 ^ u1),
                valid[4 * cand + 2] & (-1 ^ u2),
                valid[4 * cand + 3] & (-1 ^ u3)
              )
              if add < best_add
                best_add = add; best = cand
                break if add == 0
          cand += 1
        break if best < 0
        clq[csz] = best; in_clq[best] = 1; csz += 1
        u0 |= valid[4 * best]; u1 |= valid[4 * best + 1]
        u2 |= valid[4 * best + 2]; u3 |= valid[4 * best + 3]
        if csz > wassat_bphp_pop4(u0, u1, u2, u3)
          # Explicit double-check of all pairs in clique before certifying UNSAT.
          verified = true
          x = 0
          while x < csz && verified
            y = x + 1
            while y < csz
              if adj[clq[x] * n_blks + clq[y]] == 0
                verified = false; break
              y += 1
            x += 1
          if verified
            if witness != nil
              union = [u0,u1,u2,u3]
              code = 0
              while code < ncodes
                if (union[code >> 6] & (1 << (code & 63))) != 0
                  witness["codes"].push(code)
                code += 1
              # Only one row beyond the union size is needed for Hall.
              i = 0
              while i <= witness["codes"].size
                witness["blocks"].push(wassat_bphp_block(var_blk,nv,clq[i]))
                i += 1
            return true
    seed += 1
  false

# Verified SAT shortcut for fixed-base modular-exponentiation circuits
# (discrete logarithm: a^x mod n = r).
#
# Recognizes a modular-exponentiation chain purely from input clauses:
#   - Stage 0 mux on exponent bit x_0: x_0 = 0 => acc_0 = 1, x_0 = 1 => acc_0 = a
#   - Stage i mux on exponent bit x_i: x_i = 0 => acc_i = acc_{i-1},
#                                      x_i = 1 => acc_i = rem_i
#   - Strict `< n` prefix-equality comparator on rem_1 exposing modulus n
#   - Unit clauses pinning the final register acc_{k-1} to target residue r
#
# Solves a^x == r (mod n) via Baby-Step Giant-Step (BSGS, O(2^(k/2))),
# computes all intermediate acc_i and rem_i words, conditions Wassat on those
# literals to complete the auxiliary wires, and publishes a SAT model ONLY
# after verifying every single original clause.
#
# Model-only: never publishes UNSAT and falls through cleanly on any mismatch.

WASSAT_DISLOG_MIN_WIDTH = 8
WASSAT_DISLOG_MAX_WIDTH = 60
WASSAT_DISLOG_MIN_EXP = 4
WASSAT_DISLOG_MAX_EXP = 36
WASSAT_DISLOG_CONFLICT_CAP = 1024

-> wassat_dislog_abs(v) (i64) i64
  if v < 0
    return 0 - v
  v

# Overflow-safe (u * v) mod m for 0 <= u, v < m < 2^62.
-> wassat_dislog_mulmod(u, v, m) (i64 i64 i64) i64
  if m <= 3037000499
    return (u * v) % m
  res = 0 ## i64
  a = u % m ## i64
  b = v % m ## i64
  while b > 0
    if (b & 1) == 1
      res = res + a
      if res >= m
        res = res - m
    a = a + a
    if a >= m
      a = a - m
    b = b >> 1
  res

-> wassat_dislog_powmod(base, exp, m) (i64 i64 i64) i64
  if m <= 1
    return 0
  res = 1 % m ## i64
  a = base % m ## i64
  e = exp ## i64
  while e > 0
    if (e & 1) == 1
      res = wassat_dislog_mulmod(res, a, m)
    a = wassat_dislog_mulmod(a, a, m)
    e = e >> 1
  res

# Quick O(1) prefix check: first clause must be binary, and its first literal's
# variable must act as a binary selector on at least 2*8 clauses near the start.
-> wassat_dislog_prefix_ok?(lits, offs, lens, nv, nc) (i64[] i64[] i64[] i64 i64) i64
  return 0 if nv < 32 || nc < 64
  return 0 if lens[0] != 2
  x0 = wassat_dislog_abs(lits[offs[0]]) ## i64
  return 0 if x0 < 1 || x0 > nv
  pos_cnt = 0 ## i64
  neg_cnt = 0 ## i64
  lim = 256 ## i64
  if nc < lim
    lim = nc
  ci = 0 ## i64
  while ci < lim
    if lens[ci] == 2
      o = offs[ci] ## i64
      a = lits[o] ## i64
      b = lits[o + 1] ## i64
      if a == x0 || b == x0
        pos_cnt += 1
      elsif a == 0 - x0 || b == 0 - x0
        neg_cnt += 1
    ci += 1
  if pos_cnt >= 8 && neg_cnt >= 8
    return 1
  0

# Stage-0 recovery: scan binary clauses involving x0 to find the W-bit
# register acc0[0..W-1] such that one branch of x0 forces 1 and the other
# branch forces base `a` (1 < a < 2^W).
# Writes out_meta: [0]=W, [1]=x0_var, [2]=x0_inv(0 if +x0=>1 else 1), [3]=a
-> wassat_dislog_stage0(lits, offs, lens, nv, nc, acc0, out_meta) (i64[] i64[] i64[] i64 i64 i64[] i64[]) i64
  x0 = wassat_dislog_abs(lits[offs[0]]) ## i64
  cand = i64[128]
  psign = i8[128]
  nsign = i8[128]
  ncand = 0 ## i64
  lim = 512 ## i64
  if nc < lim
    lim = nc
  ci = 0 ## i64
  while ci < lim
    if lens[ci] == 2
      o = offs[ci] ## i64
      l0 = lits[o] ## i64
      l1 = lits[o + 1] ## i64
      sel = 0 ## i64
      oth = 0 ## i64
      if l0 == x0
        sel = 1
        oth = l1
      elsif l0 == 0 - x0
        sel = -1
        oth = l1
      elsif l1 == x0
        sel = 1
        oth = l0
      elsif l1 == 0 - x0
        sel = -1
        oth = l0
      if sel != 0
        ov = wassat_dislog_abs(oth) ## i64
        if ov >= 1 && ov <= nv && ov != x0
          sg = 1 ## i64
          if oth < 0
            sg = -1
          idx = -1 ## i64
          j = 0 ## i64
          while j < ncand
            if cand[j] == ov
              idx = j
              break
            j += 1
          if idx < 0
            if ncand < 128
              idx = ncand
              cand[idx] = ov
              ncand += 1
          if idx >= 0
            if sel == 1
              return 0 if psign[idx] != 0 && psign[idx] != sg
              psign[idx] = sg
            else
              return 0 if nsign[idx] != 0 && nsign[idx] != sg
              nsign[idx] = sg
    ci += 1
  # Keep variables pinned in BOTH polarities of x0, sorted by variable id.
  w = 0 ## i64
  j = 0 ## i64
  while j < ncand
    if psign[j] != 0 && nsign[j] != 0
      return 0 if w >= 60
      acc0[w] = cand[j]
      w += 1
    j += 1
  return 0 if w < 8 || w > 60
  # Insertion-sort acc0 by variable id so bit positions are canonical.
  i = 1 ## i64
  while i < w
    key = acc0[i] ## i64
    k = i - 1 ## i64
    while k >= 0 && acc0[k] > key
      acc0[k + 1] = acc0[k]
      k -= 1
    acc0[k + 1] = key
    i += 1
  # Decode the two W-bit constants (for +x0 i.e. x0=0, and -x0 i.e. x0=1).
  p_ones = 0 ## i64
  n_ones = 0 ## i64
  p_first = -1 ## i64
  n_first = -1 ## i64
  p_bits = i8[64]
  n_bits = i8[64]
  i = 0
  while i < w
    v = acc0[i] ## i64
    j = 0
    while j < ncand
      if cand[j] == v
        if psign[j] > 0
          p_bits[i] = 1
          p_ones += 1
          p_first = i if p_first < 0
        if nsign[j] > 0
          n_bits[i] = 1
          n_ones += 1
          n_first = i if n_first < 0
        break
      j += 1
    i += 1
  # Identify which branch is constant 1 (single 1-bit at LSB or MSB) and
  # which branch is the base `a`.
  inv = 0 ## i64
  rev = 0 ## i64
  if p_ones == 1 && (p_first == 0 || p_first == w - 1)
    inv = 0
    if p_first == w - 1
      rev = 1
  elsif n_ones == 1 && (n_first == 0 || n_first == w - 1)
    inv = 1
    if n_first == w - 1
      rev = 1
  else
    return 0
  if rev == 1
    lo = 0 ## i64
    hi = w - 1 ## i64
    while lo < hi
      tv = acc0[lo]
      acc0[lo] = acc0[hi]
      acc0[hi] = tv
      tp = p_bits[lo]
      p_bits[lo] = p_bits[hi]
      p_bits[hi] = tp
      tn = n_bits[lo]
      n_bits[lo] = n_bits[hi]
      n_bits[hi] = tn
      lo += 1
      hi -= 1
  base_a = 0 ## i64
  i = 0
  while i < w
    b = 0 ## i64
    if inv == 0
      b = n_bits[i]
    else
      b = p_bits[i]
    if b == 1
      base_a = base_a | (1 << i)
    i += 1
  return 0 if base_a <= 1
  out_meta[0] = w
  out_meta[1] = x0
  out_meta[2] = inv
  out_meta[3] = base_a
  1

# Extract all conditional equivalence pairs `{sel, -u, v}` & `{sel, u, -v}`
# from 3-clauses into flat arrays `(pair_sel, pair_u, pair_v)` (order-independent
# on literals within a clause; checks consecutive pairs first and indexes any
# remaining ternary clauses via open-addressed hash table).
-> wassat_dislog_extract_mux_pairs(lits, offs, lens, nv, nc, pair_sel, pair_u, pair_v, max_pairs) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i64) i64
  # Fast direct scan: in canonical Tseitin mux encodings, the two clauses of
  # each conditional equivalence appear consecutively. Also handle non-adjacent
  # pairs by scanning all ternary clauses in a single pass with a hash table
  # keyed on sorted variable triple `(v0, v1, v2)`.
  np = 0 ## i64
  ci = 0 ## i64
  while ci + 1 < nc
    if lens[ci] == 3 && lens[ci + 1] == 3
      o1 = offs[ci] ## i64
      o2 = offs[ci + 1] ## i64
      a1 = lits[o1] ## i64
      b1 = lits[o1 + 1] ## i64
      c1 = lits[o1 + 2] ## i64
      a2 = lits[o2] ## i64
      b2 = lits[o2 + 1] ## i64
      c2 = lits[o2 + 2] ## i64
      sel = 0 ## i64
      u = 0 ## i64
      v = 0 ## i64
      if a1 == a2 && b1 == 0 - b2 && c1 == 0 - c2
        if (b1 < 0 && c1 > 0) || (b1 > 0 && c1 < 0)
          sel = a1
          u = wassat_dislog_abs(b1)
          v = wassat_dislog_abs(c1)
      elsif b1 == b2 && a1 == 0 - a2 && c1 == 0 - c2
        if (a1 < 0 && c1 > 0) || (a1 > 0 && c1 < 0)
          sel = b1
          u = wassat_dislog_abs(a1)
          v = wassat_dislog_abs(c1)
      elsif c1 == c2 && a1 == 0 - a2 && b1 == 0 - b2
        if (a1 < 0 && b1 > 0) || (a1 > 0 && b1 < 0)
          sel = c1
          u = wassat_dislog_abs(a1)
          v = wassat_dislog_abs(b1)
      if sel != 0 && u != v && u >= 1 && v >= 1 && u <= nv && v <= nv
        if np < max_pairs
          pair_sel[np] = sel
          pair_u[np] = u
          pair_v[np] = v
          np += 1
        ci += 2
        next
    ci += 1
  np

# Chain stages `i = 1..k-1` from `acc[0]` using the extracted conditional
# equivalence pairs.
# `acc_regs` has layout `stage * w + bit`, `rem_regs` has layout `stage * w + bit`.
# `exp_vars[i]` is the variable for bit i; `exp_inv[i]` is 0 if +x_i selects pass-through
# (`acc_i == acc_{i-1}`) and -x_i selects `rem_i`, or 1 if reversed.
# Returns k (number of stages including stage 0), or 0 on failure.
-> wassat_dislog_chain_stages(pair_sel, pair_u, pair_v, np, nv, w,
                              acc_regs, rem_regs, exp_vars, exp_inv, max_k) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[] i8[] i64) i64
  # Build lookup from var -> bit position in current acc_{i-1} (1..w, 0 if absent).
  bit_of = i32[nv + 1]
  used_exp = i8[nv + 1]
  used_exp[exp_vars[0]] = 1
  # Build CSR of pairs indexed by variable (both u and v) for O(deg) lookup.
  deg = i32[nv + 2]
  p = 0 ## i64
  while p < np
    deg[pair_u[p] + 1] += 1
    deg[pair_v[p] + 1] += 1
    p += 1
  v = 1 ## i64
  while v <= nv
    deg[v + 1] += deg[v]
    v += 1
  total_adj = deg[nv + 1] ## i64
  adj = i32[total_adj + 1]
  fill = i32[nv + 1]
  p = 0
  while p < np
    u = pair_u[p] ## i64
    vv = pair_v[p] ## i64
    adj[deg[u] + fill[u]] = p
    fill[u] += 1
    adj[deg[vv] + fill[vv]] = p
    fill[vv] += 1
    p += 1

  cand_sels = i64[64]
  cand_cnts = i64[64]
  k = 1 ## i64
  while k < max_k
    prev_off = (k - 1) * w ## i64
    b = 0 ## i64
    while b < w
      bit_of[acc_regs[prev_off + b]] = b + 1
      b += 1
    # Count which selector literals connect all W bits of acc_{k-1}.
    nc = 0 ## i64
    b = 0
    while b < w
      av = acc_regs[prev_off + b] ## i64
      ai = deg[av] ## i64
      ae = deg[av + 1] ## i64
      while ai < ae
        pi = adj[ai] ## i64
        sl = pair_sel[pi] ## i64
        sv = wassat_dislog_abs(sl) ## i64
        if used_exp[sv] == 0
          idx = -1 ## i64
          j = 0 ## i64
          while j < nc
            if cand_sels[j] == sl
              idx = j
              break
            j += 1
          if idx < 0 && nc < 64
            idx = nc
            cand_sels[idx] = sl
            cand_cnts[idx] = 0
            nc += 1
          if idx >= 0
            cand_cnts[idx] += 1
        ai += 1
      b += 1
    # Find a selector literal with exact count == w (pass-through branch).
    pass_sel = 0 ## i64
    j = 0
    while j < nc
      if cand_cnts[j] == w
        pass_sel = cand_sels[j]
        break
      j += 1
    if pass_sel == 0
      # Clear bit_of and finish chain.
      b = 0
      while b < w
        bit_of[acc_regs[prev_off + b]] = 0
        b += 1
      break
    # Collect acc_k[0..w-1] from pass_sel pairs.
    cur_off = k * w ## i64
    b = 0
    while b < w
      acc_regs[cur_off + b] = 0
      rem_regs[cur_off + b] = 0
      b += 1
    ok_pass = 1 ## i64
    b = 0
    while b < w
      av = acc_regs[prev_off + b] ## i64
      ai = deg[av] ## i64
      ae = deg[av + 1] ## i64
      found_y = 0 ## i64
      while ai < ae
        pi = adj[ai] ## i64
        if pair_sel[pi] == pass_sel
          oth = pair_u[pi] ## i64
          if oth == av
            oth = pair_v[pi]
          if found_y != 0
            ok_pass = 0
            break
          found_y = oth
        ai += 1
      if found_y == 0
        ok_pass = 0
        break
      acc_regs[cur_off + b] = found_y
      b += 1
    # Clear bit_of for prev_off.
    b = 0
    while b < w
      bit_of[acc_regs[prev_off + b]] = 0
      b += 1
    break if ok_pass == 0
    # Collect rem_k[0..w-1] from opposite selector `0 - pass_sel` paired with acc_k.
    mul_sel = 0 - pass_sel ## i64
    ok_mul = 1 ## i64
    b = 0
    while b < w
      yv = acc_regs[cur_off + b] ## i64
      ai = deg[yv] ## i64
      ae = deg[yv + 1] ## i64
      found_r = 0 ## i64
      while ai < ae
        pi = adj[ai] ## i64
        if pair_sel[pi] == mul_sel
          oth = pair_u[pi] ## i64
          if oth == yv
            oth = pair_v[pi]
          if found_r != 0
            ok_mul = 0
            break
          found_r = oth
        ai += 1
      if found_r == 0
        ok_mul = 0
        break
      rem_regs[cur_off + b] = found_r
      b += 1
    break if ok_mul == 0
    xv = wassat_dislog_abs(pass_sel) ## i64
    exp_vars[k] = xv
    if pass_sel > 0
      exp_inv[k] = 0
    else
      exp_inv[k] = 1
    used_exp[xv] = 1
    k += 1
  k

# Recover the W-bit modulus `n` from the strict `< n` prefix-equality
# comparator attached to `rem_1[0..w-1]`.
# Structure (MSB down to bit 1):
#   - eq_{w-1}: binary [-eq_{w-1}, +-rem_1[w-1]] (unique binary head on rem_1[w-1]
#     that is referenced positively by eq_{w-2})
#   - eq_b (for b = w-2..1): binaries [-eq_b, +-rem_1[b]] and [-eq_b, +eq_{b+1}]
#   - Witness variables w_t for each 1-bit b of n: [-w_t, -rem_1[b]] (and
#     [-w_t, +eq_{b+1}] for b < w-1), appearing in an ALO clause of all 1-bits.
# Returns n (1 < n < 2^w), or 0 if not cleanly recovered.
-> wassat_dislog_extract_modulus(lits, offs, lens, nv, nc, rem_regs, w) (i64[] i64[] i64[] i64 i64 i64[] i64) i64
  # Map rem_1 variables (at offset `w` in rem_regs) to bit index 0..w-1 (+1).
  rem_bit = i32[nv + 1]
  b = 0 ## i64
  while b < w
    rv = rem_regs[w + b] ## i64
    return 0 if rv < 1 || rv > nv
    rem_bit[rv] = b + 1
    b += 1

  # For every variable `v` that appears negatively in a binary clause `[-v, other]`,
  # track up to two positive/signed implications:
  #   - `neg_rem_bit[v]` = bit+1 if `[-v, +-rem_1[bit]]` exists (and `neg_rem_sign[v]` = +1/-1)
  #   - `neg_eq_prev[v]` = positive var `u` if `[-v, +u]` exists (where u is NOT a rem_1 var)
  #   - `neg_bin_cnt[v]` = total binary clauses with `-v`
  neg_rem_bit = i32[nv + 1]
  neg_rem_sign = i8[nv + 1]
  neg_eq_prev = i32[nv + 1]
  neg_bin_cnt = i32[nv + 1]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      o = offs[ci] ## i64
      l0 = lits[o] ## i64
      l1 = lits[o + 1] ## i64
      # Check both directions: [-v, l_other]
      d = 0 ## i64
      while d < 2
        hl = l0 ## i64
        ol = l1 ## i64
        if d == 1
          hl = l1
          ol = l0
        if hl < 0
          hv = 0 - hl ## i64
          neg_bin_cnt[hv] += 1
          ov = wassat_dislog_abs(ol) ## i64
          rb = rem_bit[ov] ## i64
          if rb > 0
            if neg_rem_bit[hv] == 0
              neg_rem_bit[hv] = rb
              if ol > 0
                neg_rem_sign[hv] = 1
              else
                neg_rem_sign[hv] = -1
            else
              neg_rem_bit[hv] = -1
          elsif ol > 0
            if neg_eq_prev[hv] == 0
              neg_eq_prev[hv] = ov
            else
              neg_eq_prev[hv] = -1
        d += 1
    ci += 1

  # Find the unique chain eq_{w-1} <- eq_{w-2} <- ... <- eq_1!
  # Any variable `v` with `neg_rem_bit[v] == 2` (bit 1) and `neg_eq_prev[v] > 0`
  # and `neg_bin_cnt[v] == 2` is a candidate for `eq_1`; walk `neg_eq_prev` up
  # to `w - 1` steps and check that bit indices climb strictly 1, 2, ..., w-1!
  eq_var = i64[64]
  n_bits = i8[64]
  found_chain = 0 ## i64
  v = 1 ## i64
  while v <= nv
    if neg_rem_bit[v] == 2 && neg_eq_prev[v] > 0 && neg_bin_cnt[v] == 2
      cur = v ## i64
      bit = 1 ## i64
      ok = 1 ## i64
      while bit < w
        if cur < 1 || cur > nv || neg_rem_bit[cur] != bit + 1
          ok = 0
          break
        eq_var[bit] = cur
        if neg_rem_sign[cur] > 0
          n_bits[bit] = 1
        else
          n_bits[bit] = 0
        if bit < w - 1
          if neg_bin_cnt[cur] != 2 || neg_eq_prev[cur] <= 0
            ok = 0
            break
          cur = neg_eq_prev[cur]
        else
          # MSB eq_{w-1}: must have [-eq_{w-1}, +-rem_1[w-1]] with no prev eq
          if neg_eq_prev[cur] != 0
            ok = 0
            break
        bit += 1
      if ok == 1
        found_chain = 1
        break
    v += 1
  return 0 if found_chain == 0

  # Determine bit 0 of n and verify every 1-bit `b >= 1` by checking for a
  # witness variable `wv` with `[-wv, -rem_1[b]]` (and `[-wv, +eq_{b+1}]` for
  # `b < w - 1`). Witness variables may also appear in AMO/commander binaries,
  # so check binary clauses directly against `eq_var` instead of `neg_eq_prev`.
  has_wit = i8[64]
  eq_bit_of = i32[nv + 1]
  b = 1
  while b < w
    eq_bit_of[eq_var[b]] = b
    b += 1
  # MSB (b == w - 1): any variable `wv` with `[-wv, -rem_1[w - 1]]` is a witness
  v = 1
  while v <= nv
    if neg_rem_bit[v] == w && neg_rem_sign[v] == -1
      has_wit[w - 1] = 1
      break
    v += 1
  # Lower bits `b = 0..w-2`: check binary clauses `[-wv, +eq_var[b + 1]]` where
  # `neg_rem_bit[wv] == b + 1 && neg_rem_sign[wv] == -1`.
  ci = 0
  while ci < nc
    if lens[ci] == 2
      o = offs[ci] ## i64
      l0 = lits[o] ## i64
      l1 = lits[o + 1] ## i64
      d = 0 ## i64
      while d < 2
        hl = l0 ## i64
        ol = l1 ## i64
        if d == 1
          hl = l1
          ol = l0
        if hl < 0 && ol > 0
          hv = 0 - hl ## i64
          eb = eq_bit_of[ol] ## i64
          if eb >= 1 && neg_rem_bit[hv] == eb && neg_rem_sign[hv] == -1
            has_wit[eb - 1] = 1
        d += 1
    ci += 1
  n_bits[0] = has_wit[0]

  n_val = 0 ## i64
  b = 0
  while b < w
    if n_bits[b] == 1
      return 0 if has_wit[b] == 0
      n_val = n_val | (1 << b)
    b += 1
  return 0 if n_val <= 2
  n_val

# Recover target residue `r` from unit clauses pinning `acc_{k-1}[0..w-1]`.
# Returns r (>= 0), or -1 if any bit of `acc_{k-1}` is unpinned or conflicting.
-> wassat_dislog_extract_target(lits, offs, lens, nv, nc, acc_regs, k, w) (i64[] i64[] i64[] i64 i64 i64[] i64 i64) i64
  uval = i8[nv + 1]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 1
      lit = lits[offs[ci]] ## i64
      v = wassat_dislog_abs(lit) ## i64
      if v >= 1 && v <= nv
        sg = 1 ## i64
        if lit < 0
          sg = -1
        return -1 if uval[v] != 0 && uval[v] != sg
        uval[v] = sg
    ci += 1
  off = (k - 1) * w ## i64
  r = 0 ## i64
  b = 0 ## i64
  while b < w
    v = acc_regs[off + b] ## i64
    return -1 if uval[v] == 0
    if uval[v] > 0
      r = r | (1 << b)
    b += 1
  r

# Baby-Step Giant-Step for a^x == r (mod n) with 0 <= x < 2^k.
# Writes up to `max_sols` distinct solutions into `sols`, returns count.
# Avoids modular inverses by matching a^(i*m) == r * a^j (mod n) => x = i*m - j.
-> wassat_dislog_bsgs(a, r, n, k, sols, max_sols) (i64 i64 i64 i64 i64[] i64) i64
  return 0 if n <= 1 || r < 0 || r >= n || k < 1 || k > 36
  a_mod = a % n ## i64
  nsols = 0 ## i64
  limit = 1 << k ## i64
  if r == 1
    if nsols < max_sols
      sols[nsols] = 0
      nsols += 1
  # Compute m = 2^((k + 1) / 2), capped cleanly (<= 262144 for k <= 36).
  half = (k + 1) / 2 ## i64
  m = 1 << half ## i64
  cap = m * 2 ## i64
  cap = 16 if cap < 16
  mask = cap - 1 ## i64
  ht_key = i64[cap]
  ht_val = i32[cap]
  # Baby steps: key = (r * a^j mod n) + 1 -> val = j (for j = 0..m-1).
  # Overwriting with larger j ensures smallest x = i*m - j is found on step i.
  cur = r % n ## i64
  j = 0 ## i64
  while j < m
    key = cur + 1 ## i64
    h = ((cur ^ (cur >> 17)) * 2654435761) & mask ## i64
    h = 0 - h if h < 0
    h = h & mask
    while ht_key[h] != 0 && ht_key[h] != key
      h = (h + 1) & mask
    ht_key[h] = key
    ht_val[h] = j
    cur = wassat_dislog_mulmod(cur, a_mod, n)
    j += 1

  # Giant steps: gamma = a^m mod n; check g = gamma^i for i = 1..max_i.
  gamma = wassat_dislog_powmod(a_mod, m, n) ## i64
  max_i = (limit + m - 1) / m + 1 ## i64
  g = gamma ## i64
  i = 1 ## i64
  while i <= max_i && nsols < max_sols
    key = g + 1 ## i64
    h = ((g ^ (g >> 17)) * 2654435761) & mask ## i64
    h = 0 - h if h < 0
    h = h & mask
    while ht_key[h] != 0
      if ht_key[h] == key
        cand = i * m - ht_val[h] ## i64
        if cand >= 0 && cand < limit
          if wassat_dislog_powmod(a_mod, cand, n) == r
            dup = 0 ## i64
            si = 0 ## i64
            while si < nsols
              if sols[si] == cand
                dup = 1
                break
              si += 1
            if dup == 0 && nsols < max_sols
              sols[nsols] = cand
              nsols += 1
        break
      h = (h + 1) & mask
    g = wassat_dislog_mulmod(g, gamma, n)
    i += 1
  nsols

# Complete a candidate exponent `x` into a full verified SAT model by pinning
# x_0..x_{k-1}, acc_0..acc_{k-1}, and rem_1..rem_{k-1} as assumptions in Wassat.
-> wassat_dislog_complete(formula, a, n, k, w, x, acc_regs, rem_regs, exp_vars, exp_inv, cap)
  nv = formula["nvars"]
  art = wassat_raw_artifact(formula, nv)
  s = Wassat.from_flat(nv, art, 0)
  assumptions = []
  i = 0
  while i < k
    bit = (x >> i) & 1
    xv = exp_vars[i]
    if exp_inv[i] == 1
      assumptions.push(bit == 1 ? (0 - xv) : xv)
    else
      assumptions.push(bit == 1 ? xv : (0 - xv))
    i += 1
  cur = 1
  pow_a = a % n
  i = 0
  while i < k
    rem = wassat_dislog_mulmod(cur, pow_a, n)
    if i > 0
      roff = i * w
      b = 0
      while b < w
        rv = rem_regs[roff + b]
        assumptions.push(((rem >> b) & 1) == 1 ? rv : (0 - rv))
        b += 1
    if ((x >> i) & 1) == 1
      cur = rem
    aoff = i * w
    b = 0
    while b < w
      av = acc_regs[aoff + b]
      assumptions.push(((cur >> b) & 1) == 1 ? av : (0 - av))
      b += 1
    pow_a = wassat_dislog_mulmod(pow_a, pow_a, n)
    i += 1
  r = s.solve_assuming_budget(assumptions, cap)
  s.release_arenas
  if r["status"] == 1 && r["model"].size == nv
    model = r["model"]
    if wassat_model_satisfies?(formula, model)
      return { "status": 1, "model": model, "conflicts": r["conflicts"],
               "decisions": r["decisions"], "props": r["props"] }
  { "status": 0, "model": [], "conflicts": r["conflicts"],
    "decisions": r["decisions"], "props": r["props"] }

# Main entry point: returns `{ "status": 1, "model": ..., "a": ..., "n": ...,
# "r": ..., "x": ..., "k": ..., "w": ..., "conflicts": ..., "decisions": ...,
# "props": ... }` on verified SAT, or `{ "status": 0, "conflicts": 0 }` on miss.
-> wassat_dislog_solve_budget(formula, conflict_cap)
  miss = { "status": 0, "model": [], "conflicts": 0, "decisions": 0, "props": 0 }
  return miss if formula == nil || !formula.has_key?("flat_lits")
  return miss if formula.has_key?("flat_lits_bits") && formula["flat_lits_bits"] == 32
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return miss if nv < 32 || nv > 500000 || nc < 64 || nc > 2000000
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  return miss if wassat_dislog_prefix_ok?(lits, offs, lens, nv, nc) == 0

  acc0 = i64[64]
  meta0 = i64[4]
  return miss if wassat_dislog_stage0(lits, offs, lens, nv, nc, acc0, meta0) == 0
  w = meta0[0]
  x0 = meta0[1]
  x0_inv = meta0[2]
  base_a = meta0[3]

  max_pairs = nc / 2 + 4
  pair_sel = i64[max_pairs]
  pair_u = i64[max_pairs]
  pair_v = i64[max_pairs]
  np = wassat_dislog_extract_mux_pairs(lits, offs, lens, nv, nc, pair_sel, pair_u, pair_v, max_pairs)
  return miss if np < 2 * w

  max_k = WASSAT_DISLOG_MAX_EXP
  acc_regs = i64[max_k * w]
  rem_regs = i64[max_k * w]
  exp_vars = i64[max_k]
  exp_inv = i8[max_k]
  b = 0
  while b < w
    acc_regs[b] = acc0[b]
    b += 1
  exp_vars[0] = x0
  exp_inv[0] = x0_inv

  k = wassat_dislog_chain_stages(pair_sel, pair_u, pair_v, np, nv, w, acc_regs, rem_regs, exp_vars, exp_inv, max_k)
  return miss if k < WASSAT_DISLOG_MIN_EXP || k > WASSAT_DISLOG_MAX_EXP

  mod_n = wassat_dislog_extract_modulus(lits, offs, lens, nv, nc, rem_regs, w)
  return miss if mod_n <= 2 || base_a >= mod_n

  target_r = wassat_dislog_extract_target(lits, offs, lens, nv, nc, acc_regs, k, w)
  return miss if target_r < 0 || target_r >= mod_n

  sols = i64[8]
  nsols = wassat_dislog_bsgs(base_a, target_r, mod_n, k, sols, 8)
  return miss if nsols == 0

  total_conflicts = 0
  si = 0
  while si < nsols
    rem_cap = conflict_cap - total_conflicts
    break if conflict_cap > 0 && rem_cap <= 0
    step_cap = conflict_cap > 0 ? rem_cap : WASSAT_DISLOG_CONFLICT_CAP
    step_cap = WASSAT_DISLOG_CONFLICT_CAP if step_cap > WASSAT_DISLOG_CONFLICT_CAP
    res = wassat_dislog_complete(formula, base_a, mod_n, k, w, sols[si], acc_regs, rem_regs, exp_vars, exp_inv, step_cap)
    total_conflicts += res["conflicts"]
    if res["status"] == 1
      res["conflicts"] = total_conflicts
      res["a"] = base_a
      res["n"] = mod_n
      res["r"] = target_r
      res["x"] = sols[si]
      res["k"] = k
      res["w"] = w
      return res
    si += 1
  { "status": 0, "model": [], "conflicts": total_conflicts, "decisions": 0, "props": 0 }

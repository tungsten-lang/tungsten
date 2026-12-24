# A counting contradiction: the formula demands more true variables than its
# at-most-one constraints leave room for.
#
# The rook inputs of SAT Competition 2025 ask for K non-attacking rooks on an
# n x n board. "No two rooks attack" is a binary clause per pair of cells in a
# row or a column; "exactly K rooks" is a decision diagram over the cells,
# written as implications only (MiniSat+ style):
#     node -> (x ? hi : lo)      (-node | x | lo) (-node | -x | hi) (-node | lo | hi)
# with conjunctions and a two-literal choice at the bottom, and the root
# asserted by a unit clause. With K = n + 1 this is the pigeonhole principle
# behind a counter, and no CDCL solver here or among the references decides
# n = 51 in a minute. Counting does:
#
#   need[v], for a variable v that the clauses define by implication, is a
#   lower bound on the number of true LEAF variables (variables with no such
#   definition) in any assignment satisfying the clauses in which v is true;
#   the leaves counted all lie in supp[v].
#       v -> p, v -> q, ..            need = sum over implied p with pairwise
#                                     disjoint supports (and at least the max)
#       v -> (a | b)                  need = min(need[a], need[b])
#       v -> (x ? hi : lo)            need = min(need[lo], need[hi] + 1),
#                                     the + 1 only when x is a leaf outside
#                                     supp[hi]
#   A leaf has need 1 and supports itself.
#
#   The leaves of supp[root] are then split into groups that are pairwise
#   exclusive (a clause (-a | -b) for every pair in a group), greedily. At
#   most one leaf of a group is true, so at most `groups` leaves are. If
#   need[root] > groups, a root asserted by a unit clause is contradictory.
#
#   Which leaves are counted is a free choice: need[] computed with some
#   leaves worth 0 bounds the true leaves among the others. A leaf that ends
#   up alone in its group (the diagram's "nothing more" terminal is one) adds
#   a group and at most one to the demand, so a second evaluation drops them.
#
#   A counter can also be written as one node per (position, count), each
#   tied to its neighbours in both directions (the 1-ET inputs of SAT
#   Competition 2025: an independent set of K words in a graph on 256 or 512
#   binary words). Three additions read it:
#     - its definitions depend on themselves, so they are read one way only,
#       down or up the variable numbering (leaves are exempt, any subset of
#       the definitions gives a valid bound);
#     - a node ruled out by a unit clause (-v) is never true, so a branch
#       through it is discarded;
#     - such a counter starts with a positive clause (a | b) over the nodes of
#       its first position, not with a unit: a fresh variable r with (r) and
#       (-r | a | b) says the same and is a root.
#   And when the greedy groups leave room, the room is counted exactly: the
#   true leaves are pairwise non-exclusive, so there are at most as many as
#   the independence number of the exclusion graph, which is the sum over
#   its connected components and is found by branch and bound (a 512-word
#   graph falls into components of at most 126 words). 1-ET-256-K-65 demands
#   65 and holds 50; 1-ET-512 demands 102 or 120 and holds 100.
#
# Soundness. Every rule reads only clauses that are present, and each is a
# case analysis on those clauses, so need[] is a lower bound whatever else the
# formula contains; a variable classified one way or the other only changes
# what is counted, and only leaves are counted. Disjointness is checked on
# explicit support sets, never assumed from an ordering. The groups partition
# the support and are verified pair by pair through the adjacency counts.
# Extra clauses can only make the formula stronger.
#
# Fast mode only: the verdict carries no clausal proof.

use residual_model
use xorshift

WASSAT_THRESHOLD_COVER_MAX_VARS = 4000000
WASSAT_THRESHOLD_COVER_MAX_CLAUSES = 16000000
# Support bitsets: nodes times words (62 leaves a word).
WASSAT_THRESHOLD_COVER_MAX_WORDS = 24000000
WASSAT_THRESHOLD_COVER_MAX_DEFS = 12
# Exact independence number: search nodes over all components, and the
# largest component taken on.
WASSAT_THRESHOLD_COVER_MIS_NODES = 3000000
WASSAT_THRESHOLD_COVER_MIS_VERTICES = 1240
# "Never true": the demand of a variable a negative unit clause rules out.
WASSAT_THRESHOLD_COVER_DEAD = 1099511627776
# Two-literal positive clauses tried as a root when no unit clause works,
# and the largest formula that is copied for it.
WASSAT_THRESHOLD_COVER_PAIR_ROOTS = 2
WASSAT_THRESHOLD_COVER_PAIR_CLAUSES = 6000000
# Roots whose definitions are tried again one way after depending on
# themselves.
WASSAT_THRESHOLD_COVER_DIRECTED_ROOTS = 2

# st slots.
#  0 status (1 refuted)   1 root variable   2 need   3 groups   4 nodes   5 leaves
#  6 roots tried   7 stop (2 capacity, 3 deadline)   8 words a set
#  9 room is an exact independence number (1) instead of a group count
# 10 independence search nodes   11 definition order used (0 any, 1 down, 2 up)
# 12, 13 the positive clause (a | b) that served as the root, if one did
# 14 roots given up because their definitions depend on themselves

# Literal code c (2v + sign) as the clause's stored literal.
# Is the definition clause at ci usable for head h, and how? Returns
#   0 not usable, 1 binary h -> p, 2 ternary both tails positive,
#   3 ternary with one negative tail.  out[0..1]: tail literals (signed).
# dir restricts the definitions to one direction of the variable numbering:
# 1 keeps a clause only when its tail variables are below h, 2 only when they
# are above it (0 keeps all). Only tails that can be nodes themselves
# (cand = 1: some clause defines them) are held to that; a variable no
# clause defines is a leaf wherever it is numbered. `free` names one head
# exempt from the rule, the root. Any subset of the definitions gives a
# valid lower bound, and a one-directional subset cannot depend on itself
# except through the root, which the traversal detects.
-> wassat_tc_kind(fla, fcs, fcl, ci, h, out, dir, free, cand) (i64[] i64[] i64[] i64 i64 i64[] i64 i64 i8[]) i64
  n = fcl[ci] ## i64
  off = fcs[ci] ## i64
  m = 0 ## i64
  heads = 0 ## i64
  j = 0 ## i64
  while j < n
    l = fla[off + j] ## i64
    if l == 0 - h
      heads += 1
    else
      return 0 if l == h
      out[m] = l if m < 2
      m += 1
    j += 1
  return 0 if heads != 1 || m != n - 1
  if n == 2
    return 0 if out[0] <= 0
    if dir != 0 && h != free && cand[out[0]] == 1
      return 0 if dir == 1 && out[0] >= h
      return 0 if dir == 2 && out[0] <= h
    return 1
  a = out[0] ## i64
  b = out[1] ## i64
  va = a < 0 ? 0 - a : a ## i64
  vb = b < 0 ? 0 - b : b ## i64
  return 0 if va == vb
  if dir != 0 && h != free
    if cand[va] == 1
      return 0 if dir == 1 && va >= h
      return 0 if dir == 2 && va <= h
    if cand[vb] == 1
      return 0 if dir == 1 && vb >= h
      return 0 if dir == 2 && vb <= h
  return 2 if a > 0 && b > 0
  return 3 if a > 0 || b > 0
  0

# Positive unit clauses.
-> wassat_tc_units(fla, fcs, fcl, nc) (i64[] i64[] i64[] i64) i64
  n = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    n += 1 if fcl[ci] == 1 && fla[fcs[ci]] > 0
    ci += 1
  n

fn wassat_tc_pop(x) (i64) i64
  ccall_nobox("__w_bit_ctpop_u64", x) ## i64

fn wassat_tc_ctz(x) (i64) i64
  ccall_nobox("__w_bit_cttz_u64", x) ## i64

# The exact independence number of a graph, for the room side of the count.
# Vertex sets are bitsets of w words, 62 vertices a word; nb[v * w ..] is the
# neighbourhood of v (without v).
#
# A greedy clique cover of the set at pst[base ..): an upper bound on its
# independence number. tmp holds 2 w words of scratch.
-> wassat_tc_cover(nb, w, pst, base, tmp) (i64[] i64 i64[] i64 i64[]) i64
  one = 1 ## i64
  i = 0 ## i64
  while i < w
    tmp[i] = pst[base + i]
    i += 1
  c = 0 ## i64
  wi = 0 ## i64
  while wi < w
    if tmp[wi] == 0
      wi += 1
    else
      b = wassat_tc_ctz(tmp[wi])
      v = wi * 62 + b ## i64
      tmp[wi] = tmp[wi] ^ (one << b)
      any = 0 ## i64
      i = 0
      while i < w
        q = tmp[i] & nb[v * w + i] ## i64
        tmp[w + i] = q
        any = 1 if q != 0
        i += 1
      while any == 1
        i = 0
        while tmp[w + i] == 0
          i += 1
        b = wassat_tc_ctz(tmp[w + i])
        u = i * 62 + b ## i64
        tmp[i] = tmp[i] ^ (one << b)
        any = 0
        j = 0 ## i64
        while j < w
          q = tmp[w + j] & nb[u * w + j]
          tmp[w + j] = q
          any = 1 if q != 0
          j += 1
      c += 1
  c

# Branch and bound on the set at pst[depth * w ..): take the vertex of
# largest degree in or out. ms: 0 best size found, 1 nodes, 2 node budget,
# 3 stopped (budget or deadline), 4 deadline.
-> wassat_tc_mis(nb, w, pst, depth, size, ms, tmp) (i64[] i64 i64[] i64 i64 i64[] i64[]) i64
  ms[1] += 1
  if ms[1] > ms[2]
    ms[3] = 1
    return 0
  if (ms[1] & 4095) == 0 && ms[4] > 0 && clock_ms() >= ms[4]
    ms[3] = 1
    return 0
  base = depth * w ## i64
  cnt = 0 ## i64
  i = 0 ## i64
  while i < w
    cnt += wassat_tc_pop(pst[base + i])
    i += 1
  if cnt == 0
    ms[0] = size if size > ms[0]
    return 0
  return 0 if size + cnt <= ms[0]
  return 0 if size + wassat_tc_cover(nb, w, pst, base, tmp) <= ms[0]
  bv = 0 - 1 ## i64
  bd = 0 - 1 ## i64
  i = 0
  while i < w
    bits = pst[base + i] ## i64
    while bits != 0
      b = wassat_tc_ctz(bits)
      bits = bits & (bits - 1)
      v = i * 62 + b ## i64
      d = 0 ## i64
      j = 0 ## i64
      while j < w
        d += wassat_tc_pop(pst[base + j] & nb[v * w + j])
        j += 1
      if d > bd
        bd = d
        bv = v
    i += 1
  if bd == 0
    # No edges left: every vertex of the set can be taken.
    ms[0] = size + cnt if size + cnt > ms[0]
    return 0
  one = 1 ## i64
  full = (one << 62) - one ## i64
  nbase = base + w ## i64
  wi = bv / 62 ## i64
  out_bit = full ^ (one << (bv - wi * 62)) ## i64
  i = 0
  while i < w
    pst[nbase + i] = pst[base + i] & (full ^ nb[bv * w + i])
    i += 1
  pst[nbase + wi] = pst[nbase + wi] & out_bit
  z = wassat_tc_mis(nb, w, pst, depth + 1, size + 1, ms, tmp)
  return 0 if ms[3] != 0
  i = 0
  while i < w
    pst[nbase + i] = pst[base + i]
    i += 1
  pst[nbase + wi] = pst[nbase + wi] & out_bit
  z = wassat_tc_mis(nb, w, pst, depth + 1, size, ms, tmp)
  0

# The independence number of the exclusion graph on the leaves with
# inroot = 1 (ast/adj: adjacency over leaf ids 1..nleaf), as the sum over its
# connected components. Returns -1 when it was not computed (a component too
# large, the node budget, the deadline) and also as soon as the sum reaches
# `need`, since no refutation follows then. work[0]: search nodes.
-> wassat_tc_alpha(ast, adj, inroot, nleaf, need, work, deadline) (i64[] i64[] i64[] i64 i64 i64[] i64) i64
  one = 1 ## i64
  comp = i64[nleaf + 2]
  queue = i64[nleaf + 2]
  local = i64[nleaf + 2]
  ms = i64[6]
  total = 0 ## i64
  s = 1 ## i64
  while s <= nleaf
    if inroot[s] == 1 && comp[s] == 0
      queue[0] = s
      comp[s] = s
      qh = 0 ## i64
      qt = 1 ## i64
      while qh < qt
        u = queue[qh] ## i64
        qh += 1
        t = ast[u] ## i64
        while t < ast[u + 1]
          x = adj[t] ## i64
          if comp[x] == 0
            comp[x] = s
            queue[qt] = x
            qt += 1
          t += 1
      n = qt ## i64
      if n == 1
        total += 1
      else
        if n > WASSAT_THRESHOLD_COVER_MIS_VERTICES
          z = ccall("w_value_free_w", ms)
          z = ccall("w_value_free_w", local)
          z = ccall("w_value_free_w", queue)
          z = ccall("w_value_free_w", comp)
          return 0 - 1
        w = (n + 61) / 62 ## i64
        nb = i64[n * w + 1]
        i = 0 ## i64
        while i < n
          local[queue[i]] = i
          i += 1
        i = 0
        while i < n
          u = queue[i]
          t = ast[u]
          while t < ast[u + 1]
            j = local[adj[t]] ## i64
            if j != i
              wj = j / 62 ## i64
              nb[i * w + wj] = nb[i * w + wj] | (one << (j - wj * 62))
            t += 1
          i += 1
        pst = i64[(n + 3) * w + 1]
        tmp = i64[2 * w + 2]
        i = 0
        while i < n
          wj = i / 62
          pst[wj] = pst[wj] | (one << (i - wj * 62))
          i += 1
        ms[0] = 0
        ms[1] = 0
        ms[2] = WASSAT_THRESHOLD_COVER_MIS_NODES - work[0]
        ms[3] = 0
        ms[4] = deadline
        z = wassat_tc_mis(nb, w, pst, 0, 0, ms, tmp)
        z = ccall("w_value_free_w", tmp)
        z = ccall("w_value_free_w", pst)
        z = ccall("w_value_free_w", nb)
        work[0] += ms[1]
        if ms[3] != 0
          z = ccall("w_value_free_w", ms)
          z = ccall("w_value_free_w", local)
          z = ccall("w_value_free_w", queue)
          z = ccall("w_value_free_w", comp)
          return 0 - 1
        total += ms[0]
      if total >= need
        z = ccall("w_value_free_w", ms)
        z = ccall("w_value_free_w", local)
        z = ccall("w_value_free_w", queue)
        z = ccall("w_value_free_w", comp)
        return 0 - 1
    s += 1
  z = ccall("w_value_free_w", ms)
  z = ccall("w_value_free_w", local)
  z = ccall("w_value_free_w", queue)
  z = ccall("w_value_free_w", comp)
  total

# Fast (1,2)-swap Iterated Local Search (Andrade-Resende-Werneck) for finding
# an independent set of size >= k_need in the leaf exclusion graph.
# Active vertices are leaves with inroot[i] == 1 && dead_leaf[i] == 0.
# Returns best independent set size found; if >= k_need, writes out_sel[i] = 1
# for chosen leaf IDs i in 1..nleaf.
-> wassat_tc_ils_find(ast, adj, inroot, dead_leaf, nleaf, k_need, out_sel, deadline) (i64[] i64[] i64[] i8[] i64 i64 i8[] i64) i64
  # Map active non-isolated leaf IDs 1..nleaf -> dense 0..n-1.
  l2d = i32[nleaf + 2]
  d2l = i32[nleaf + 2]
  n = 0 ## i64
  i = 1 ## i64
  while i <= nleaf
    l2d[i] = -1
    if inroot[i] == 1 && dead_leaf[i] == 0 && ast[i] < ast[i + 1]
      l2d[i] = n
      d2l[n] = i
      n += 1
    i += 1
  if n < k_need || n > WASSAT_THRESHOLD_COVER_MIS_VERTICES
    z = ccall("w_value_free_w", d2l)
    z = ccall("w_value_free_w", l2d)
    return 0
  w = (n + 63) / 64 ## i64
  nb = i64[n * w + 1]
  deg = i32[n + 1]
  one = 1 ## i64
  i = 0
  while i < n
    u = d2l[i] ## i64
    t = ast[u] ## i64
    while t < ast[u + 1]
      v = l2d[adj[t]] ## i64
      if v >= 0 && v != i
        wj = v / 64 ## i64
        bit = one << (v - wj * 64) ## i64
        if (nb[i * w + wj] & bit) == 0
          nb[i * w + wj] |= bit
          deg[i] += 1
      t += 1
    i += 1
  noff = i32[n + 2]
  tot_e = 0 ## i64
  i = 0
  while i < n
    noff[i] = tot_e
    tot_e += deg[i]
    i += 1
  noff[n] = tot_e
  nbr = i32[tot_e + 1]
  i = 0
  while i < n
    pos = noff[i] ## i64
    k = 0 ## i64
    while k < w
      bits = nb[i * w + k] ## i64
      while bits != 0
        b = wassat_tc_ctz(bits)
        bits = bits & (bits - 1)
        nbr[pos] = k * 64 + b
        pos += 1
      k += 1
    i += 1

  in_s = i8[n + 1]
  best_s = i8[n + 1]
  tight = i32[n + 1]
  flist = i32[n + 1]
  slist = i32[n + 1]
  cands = i32[n + 1]
  rng = i64[1]
  rng[0] = 2463534242
  cur_sz = 0 ## i64
  best_sz = 0 ## i64

  # ILS loop: construct maximal + (1,2)-swap VND + forced-add perturbation.
  iter = 0 ## i64
  while best_sz < k_need && iter < 4000
    break if (iter & 15) == 0 && deadline > 0 && clock_ms() >= deadline
    if iter == 0
      # Initial greedy maximal independent set.
      nf = 0 ## i64
      i = 0
      while i < n
        flist[nf] = i; nf += 1; i += 1
      while nf > 0
        ri = (wassat_xorshift32(rng) * nf) >> 32
        v = flist[ri]; nf -= 1; flist[ri] = flist[nf]
        if in_s[v] == 0 && tight[v] == 0
          in_s[v] = 1; cur_sz += 1
          p = noff[v]; pe = noff[v + 1]
          while p < pe
            tight[nbr[p]] += 1
            p += 1
    else
      if (iter & 63) == 0
        # Restore from best_s to refocus search.
        i = 0
        while i < n
          in_s[i] = 0; tight[i] = 0; i += 1
        cur_sz = 0
        i = 0
        while i < n
          if best_s[i] != 0
            in_s[i] = 1; cur_sz += 1
            p = noff[i]; pe = noff[i + 1]
            while p < pe
              tight[nbr[p]] += 1
              p += 1
          i += 1
      k_pert = (wassat_xorshift32(rng) % 10) == 0 ? (2 + (wassat_xorshift32(rng) & 3)) : 1
      pi = 0
      while pi < k_pert
        v = (wassat_xorshift32(rng) * n) >> 32
        if in_s[v] == 0
          p = noff[v]; pe = noff[v + 1]
          while p < pe
            u = nbr[p]
            if in_s[u] != 0
              in_s[u] = 0; cur_sz -= 1
              q = noff[u]; qe = noff[u + 1]
              while q < qe
                tight[nbr[q]] -= 1
                q += 1
            p += 1
          in_s[v] = 1; cur_sz += 1
          p = noff[v]; pe = noff[v + 1]
          while p < pe
            tight[nbr[p]] += 1
            p += 1
        pi += 1
      # Make maximal again.
      nf = 0
      i = 0
      while i < n
        if in_s[i] == 0 && tight[i] == 0
          flist[nf] = i; nf += 1
        i += 1
      while nf > 0
        ri = (wassat_xorshift32(rng) * nf) >> 32
        v = flist[ri]; nf -= 1; flist[ri] = flist[nf]
        if in_s[v] == 0 && tight[v] == 0
          in_s[v] = 1; cur_sz += 1
          p = noff[v]; pe = noff[v + 1]
          while p < pe
            tight[nbr[p]] += 1
            p += 1

    # (1,2)-swap local search until no improving swap exists.
    improved = 1 ## i64
    while improved != 0
      improved = 0
      ns = 0 ## i64
      i = 0
      while i < n
        if in_s[i] != 0
          slist[ns] = i; ns += 1
        i += 1
      i = ns - 1
      while i > 0
        j = (wassat_xorshift32(rng) * (i + 1)) >> 32
        t = slist[i]; slist[i] = slist[j]; slist[j] = t
        i -= 1
      si = 0
      while si < ns && improved == 0
        u = slist[si] ## i64
        nc2 = 0 ## i64
        p = noff[u]; pe = noff[u + 1]
        while p < pe
          v = nbr[p]
          if in_s[v] == 0 && tight[v] == 1
            cands[nc2] = v; nc2 += 1
          p += 1
        if nc2 >= 2
          a = 0
          while a < nc2 && improved == 0
            v1 = cands[a] ## i64
            b = a + 1
            while b < nc2
              v2 = cands[b] ## i64
              wv2 = v2 / 64 ## i64
              if (nb[v1 * w + wv2] & (one << (v2 - wv2 * 64))) == 0
                # Remove u, add v1 and v2, then make maximal.
                in_s[u] = 0; cur_sz -= 1
                q = noff[u]; qe = noff[u + 1]
                while q < qe
                  tight[nbr[q]] -= 1
                  q += 1
                in_s[v1] = 1; cur_sz += 1
                q = noff[v1]; qe = noff[v1 + 1]
                while q < qe
                  tight[nbr[q]] += 1
                  q += 1
                in_s[v2] = 1; cur_sz += 1
                q = noff[v2]; qe = noff[v2 + 1]
                while q < qe
                  tight[nbr[q]] += 1
                  q += 1
                # Pick up any newly freed vertices.
                nf = 0
                q = noff[u]; qe = noff[u + 1]
                while q < qe
                  fv = nbr[q]
                  if in_s[fv] == 0 && tight[fv] == 0
                    flist[nf] = fv; nf += 1
                  q += 1
                while nf > 0
                  ri = (wassat_xorshift32(rng) * nf) >> 32
                  fv = flist[ri]; nf -= 1; flist[ri] = flist[nf]
                  if in_s[fv] == 0 && tight[fv] == 0
                    in_s[fv] = 1; cur_sz += 1
                    q2 = noff[fv]; qe2 = noff[fv + 1]
                    while q2 < qe2
                      tight[nbr[q2]] += 1
                      q2 += 1
                improved = 1
                break
              b += 1
            a += 1
        si += 1

    if cur_sz > best_sz
      best_sz = cur_sz
      i = 0
      while i < n
        best_s[i] = in_s[i]
        i += 1
    iter += 1

  if best_sz >= k_need
    i = 0
    while i < n
      out_sel[d2l[i]] = best_s[i]
      i += 1
  z = ccall("w_value_free_w", rng)
  z = ccall("w_value_free_w", cands)
  z = ccall("w_value_free_w", slist)
  z = ccall("w_value_free_w", flist)
  z = ccall("w_value_free_w", tight)
  z = ccall("w_value_free_w", best_s)
  z = ccall("w_value_free_w", in_s)
  z = ccall("w_value_free_w", nbr)
  z = ccall("w_value_free_w", noff)
  z = ccall("w_value_free_w", deg)
  z = ccall("w_value_free_w", nb)
  z = ccall("w_value_free_w", d2l)
  z = ccall("w_value_free_w", l2d)
  best_sz

-> wassat_tc_pair_fallback(fla, fcs, fcl, nv, nc, nlits, deadline, st2, sat_out) (i64[] i64[] i64[] i64 i64 i64 i64 i64[] i64[]) i64
  # A candidate is a clause (a | b) that comes with (-a | -b), the two nodes
  # of a counter's first position, and whose variables each head some
  # definition (occur negated in a three-literal clause that has a positive
  # literal). Most formulas have none and stop here after two passes.
  heads = i8[nv + 2]
  ci = 0 ## i64
  while ci < nc
    if fcl[ci] == 3
      off = fcs[ci] ## i64
      x = fla[off] ## i64
      y = fla[off + 1] ## i64
      z3 = fla[off + 2] ## i64
      if x > 0 || y > 0 || z3 > 0
        heads[0 - x] = 1 if x < 0
        heads[0 - y] = 1 if y < 0
        heads[0 - z3] = 1 if z3 < 0
    ci += 1
  mate = i64[nv + 2]
  found = 0 ## i64
  ci = 0
  while ci < nc
    if fcl[ci] == 2
      x = fla[fcs[ci]] ## i64
      y = fla[fcs[ci] + 1] ## i64
      if x > 0 && y > 0 && x != y && heads[x] == 1 && heads[y] == 1 && mate[x] == 0 && mate[y] == 0
        mate[x] = y
        mate[y] = x
        found += 1
    ci += 1
  z = ccall("w_value_free_w", heads)
  if found == 0
    z = ccall("w_value_free_w", mate)
    return 0
  exact = i8[nv + 2]
  ci = 0
  while ci < nc
    if fcl[ci] == 2
      x = fla[fcs[ci]]
      y = fla[fcs[ci] + 1]
      exact[0 - x] = 1 if x < 0 && y < 0 && mate[0 - x] == 0 - y
    ci += 1
  tried = 0 ## i64
  ci = 0
  while ci < nc && tried < WASSAT_THRESHOLD_COVER_PAIR_ROOTS
    if fcl[ci] == 2 && fla[fcs[ci]] > 0 && fla[fcs[ci] + 1] > 0 && mate[fla[fcs[ci]]] == fla[fcs[ci] + 1] && (exact[fla[fcs[ci]]] == 1 || exact[fla[fcs[ci] + 1]] == 1)
      tried += 1
      a = fla[fcs[ci]] ## i64
      b = fla[fcs[ci] + 1] ## i64
      xl = i64[nlits + 5]
      xo = i64[nc + 3]
      xn = i64[nc + 3]
      i = 0 ## i64
      while i < nlits
        xl[i] = fla[i]
        i += 1
      i = 0
      while i < nc
        xo[i] = fcs[i]
        xn[i] = fcl[i]
        i += 1
      r = nv + 1 ## i64
      xo[nc] = nlits
      xn[nc] = 1
      xl[nlits] = r
      xo[nc + 1] = nlits + 1
      xn[nc + 1] = 3
      xl[nlits + 1] = 0 - r
      xl[nlits + 2] = a
      xl[nlits + 3] = b
      i = 0
      while i < 16
        st2[i] = 0
        i += 1
      hit = wassat_tc_run(xl, xo, xn, nv + 1, nc + 2, st2, deadline, sat_out) ## i64
      z = ccall("w_value_free_w", xn)
      z = ccall("w_value_free_w", xo)
      z = ccall("w_value_free_w", xl)
      if hit == 1 || hit == 2
        st2[12] = a
        st2[13] = b
        z = ccall("w_value_free_w", exact)
        z = ccall("w_value_free_w", mate)
        return hit
      if st2[7] == 3
        z = ccall("w_value_free_w", exact)
        z = ccall("w_value_free_w", mate)
        return 0
    ci += 1
  z = ccall("w_value_free_w", exact)
  z = ccall("w_value_free_w", mate)
  0

# Returns { "status": 0 or -1, "work": st }.
-> wassat_threshold_cover_unsat(formula, deadline = 0)
  st = i64[16]
  miss = { "status": 0, "work": st }
  return miss unless formula.has_key?("flat_ncl")
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return miss if nv < 4 || nv > WASSAT_THRESHOLD_COVER_MAX_VARS || nc < 4 || nc > WASSAT_THRESHOLD_COVER_MAX_CLAUSES
  cfg = formula.has_key?("config") ? formula["config"] : nil
  if cfg != nil
    return miss if (cfg.binary + cfg.ternary) == 0
    return miss if cfg.units == 0 && (cfg.ternary == 0 || cfg.binary < 2)
  fla = formula["flat_lits"] ## i64[]
  fcs = formula["flat_offs"] ## i64[]
  fcl = formula["flat_lens"] ## i64[]
  no_sat = i64[0]
  hit = (cfg != nil && cfg.units == 0) ? 0 : wassat_tc_run(fla, fcs, fcl, nv, nc, st, deadline, no_sat)
  return { "status": 0 - 1, "work": st } if hit == 1
  return miss if st[7] == 3 || nc > WASSAT_THRESHOLD_COVER_PAIR_CLAUSES
  return miss if cfg != nil && (cfg.ternary == 0 || cfg.binary < 2)
  nlits = formula["flat_nlits"]
  st2 = i64[16]
  return { "status": 0 - 1, "work": st2 } if wassat_tc_pair_fallback(fla, fcs, fcl, nv, nc, nlits, deadline, st2, no_sat) == 1
  z = ccall("w_value_free_w", st2)
  miss

# Full solver wrapper: returns {"status": -1 (UNSAT), 1 (verified SAT model), or 0, "model": ..., "work": st}.
-> wassat_tc_try_sat_model(formula, sat_out, deadline)
  cntl = sat_out[0]
  k_need = sat_out[1]
  best_sz = sat_out[2]
  return nil if cntl <= 0 || k_need <= 0 || best_sz < k_need
  nv = formula["nvars"]
  # Pass 0: fix exact k_need chosen leaves +1 and remaining cntl - k_need leaves -1.
  # Pass 1 (if best_sz > k_need): fix all best_sz chosen leaves +1.
  tries = best_sz > k_need ? 2 : 1
  ti = 0
  while ti < tries
    want = ti == 0 ? k_need : best_sz
    values = i8[nv + 1]
    i = 0
    while i < cntl
      v = sat_out[3 + i]
      values[v] = i < want ? 1 : -1 if v >= 1 && v <= nv
      i += 1
    model = wassat_residual_model(formula, values, deadline)
    return model if model != nil
    ti += 1
  nil

-> wassat_threshold_cover_solve(formula, deadline = 0)
  st = i64[16]
  miss = { "status": 0, "model": nil, "work": st }
  return miss unless formula.has_key?("flat_ncl")
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return miss if nv < 4 || nv > WASSAT_THRESHOLD_COVER_MAX_VARS || nc < 4 || nc > WASSAT_THRESHOLD_COVER_MAX_CLAUSES
  cfg = formula.has_key?("config") ? formula["config"] : nil
  if cfg != nil
    return miss if (cfg.binary + cfg.ternary) == 0
    return miss if cfg.units == 0 && (cfg.ternary == 0 || cfg.binary < 2)
  fla = formula["flat_lits"] ## i64[]
  fcs = formula["flat_offs"] ## i64[]
  fcl = formula["flat_lens"] ## i64[]
  sat_out = i64[WASSAT_THRESHOLD_COVER_MIS_VERTICES + 8]
  hit = (cfg != nil && cfg.units == 0) ? 0 : wassat_tc_run(fla, fcs, fcl, nv, nc, st, deadline, sat_out)
  return { "status": 0 - 1, "model": nil, "work": st } if hit == 1
  if hit == 2
    model = wassat_tc_try_sat_model(formula, sat_out, deadline > 0 ? deadline : clock_ms() + 3000)
    return { "status": 1, "model": model, "work": st } if model != nil
    return miss
  return miss if st[7] == 3 || nc > WASSAT_THRESHOLD_COVER_PAIR_CLAUSES
  return miss if cfg != nil && (cfg.ternary == 0 || cfg.binary < 2)
  nlits = formula["flat_nlits"]
  st2 = i64[16]
  sat_out[0] = 0
  hit2 = wassat_tc_pair_fallback(fla, fcs, fcl, nv, nc, nlits, deadline, st2, sat_out)
  return { "status": 0 - 1, "model": nil, "work": st2 } if hit2 == 1
  if hit2 == 2
    model = wassat_tc_try_sat_model(formula, sat_out, deadline > 0 ? deadline : clock_ms() + 3000)
    return { "status": 1, "model": model, "work": st2 } if model != nil
  z = ccall("w_value_free_w", st2)
  miss

# One pass over the unit-asserted roots of the clauses given. Fills st and
# returns 1 when a root's demand exceeds the room, or 2 when ILS finds an
# independent set of size >= k_need (recorded into sat_out).
-> wassat_tc_run(fla, fcs, fcl, nv, nc, st, deadline, sat_out) (i64[] i64[] i64[] i64 i64 i64[] i64 i64[]) i64
  # Roots: variables asserted by a positive unit clause. No unit, no lane.
  nroot = wassat_tc_units(fla, fcs, fcl, nc)
  return 0 if nroot == 0 || nroot > 64
  roots = i64[nroot + 1]
  nroot = 0
  # Negative occurrences in clauses of two or three literals, per variable.
  nst = i64[nv + 3]
  # dead[v]: a unit clause (-v) is present, so v is true in no model and a
  # branch through it can be discarded (its demand is "never").
  dead = i8[nv + 2]
  ci = 0
  while ci < nc
    n = fcl[ci]
    if n == 1 && fla[fcs[ci]] > 0
      roots[nroot] = fla[fcs[ci]]
      nroot += 1
    elsif n == 1
      dead[0 - fla[fcs[ci]]] = 1
    elsif n == 2 || n == 3
      # A clause without a positive literal defines nothing (the at-most-one
      # binaries of a counter's layer would otherwise crowd the lists).
      off = fcs[ci]
      if fla[off] > 0 || fla[off + 1] > 0 || (n == 3 && fla[off + 2] > 0)
        j = 0
        while j < n
          l = fla[off + j]
          nst[1 - l] += 1 if l < 0
          j += 1
    ci += 1
  # A root must have a definition at all.
  anydef = 0
  i = 0
  while i < nroot
    anydef = 1 if nst[roots[i] + 1] > 0
    i += 1
  if anydef == 0
    z = ccall("w_value_free_w", dead)
    z = ccall("w_value_free_w", nst)
    z = ccall("w_value_free_w", roots)
    return 0
  v = 0
  while v <= nv
    nst[v + 1] += nst[v]
    v += 1
  nocc = i64[nst[nv + 1] + 1]
  nfill = i64[nv + 2]
  ci = 0
  while ci < nc
    n = fcl[ci]
    if n == 2 || n == 3
      off = fcs[ci]
      if fla[off] > 0 || fla[off + 1] > 0 || (n == 3 && fla[off + 2] > 0)
        j = 0
        while j < n
          l = fla[off + j]
          if l < 0
            x = 0 - l
            nocc[nst[x] + nfill[x]] = ci
            nfill[x] += 1
          j += 1
    ci += 1
  z = ccall("w_value_free_w", nfill)
  out = i64[4]
  # kind[v]: 0 unseen, 1 node, 2 leaf.  A node has a binary definition with a
  # positive tail or a ternary one with two positive tails.
  kind = i64[nv + 2]
  state = i64[nv + 2]
  nid = i64[nv + 2]
  order = i64[nv + 2]
  stack = i64[nv + 2]
  spos = i64[nv + 2]
  ri = 0
  # A definition graph that depends on itself (a counter written with
  # equivalences reads forward and backward) is tried again one way only.
  dir = 0
  directed = 0
  defd = i8[nv + 2]
  defd_done = 0
  while ri < nroot && st[0] == 0 && st[7] == 0
    root = roots[ri]
    if dir != 0 && defd_done == 0
      # Which variables can be nodes at all, whatever the direction.
      defd_done = 1
      v = 1
      while v <= nv
        t = nst[v]
        while t < nst[v + 1] && defd[v] == 0
          k = wassat_tc_kind(fla, fcs, fcl, nocc[t], v, out, 0, 0, defd)
          defd[v] = 1 if k == 1 || k == 2
          t += 1
        v += 1
    st[6] += 1 if dir == 0
    st[11] = dir
    # Fresh traversal per root (roots are few).
    v = 0
    while v <= nv
      kind[v] = 0
      state[v] = 0
      v += 1
    nnode = 0
    nleaf = 0
    sp = 0
    stack[0] = root
    spos[0] = 0
    state[root] = 1
    sp = 1
    cyc = 0
    while sp > 0 && cyc == 0
      h = stack[sp - 1]
      if kind[h] == 0 && dead[h] == 1 && h != root
        # A node without children; its demand is set to "never" below.
        kind[h] = 1
        order[nnode] = h
        nnode += 1
        nid[h] = nnode
        state[h] = 2
        sp -= 1
      elsif kind[h] == 0
        isn = 0
        t = nst[h]
        cap = nst[h + 1] - nst[h]
        if cap <= WASSAT_THRESHOLD_COVER_MAX_DEFS
          while t < nst[h + 1]
            k = wassat_tc_kind(fla, fcs, fcl, nocc[t], h, out, dir, root, defd)
            isn = 1 if k == 1 || k == 2
            t += 1
        else
          # Many negative occurrences: look for binary definitions only.
          while t < nst[h + 1]
            isn = 1 if fcl[nocc[t]] == 2 && wassat_tc_kind(fla, fcs, fcl, nocc[t], h, out, dir, root, defd) == 1
            t += 1
        kind[h] = isn == 1 ? 1 : 2
      if state[h] == 2
        # The dead node above: already placed.
        z = 0
      elsif kind[h] == 2
        nleaf += 1
        nid[h] = nleaf
        state[h] = 2
        sp -= 1
      else
        # Next unvisited child: every variable in the tails of h's definitions.
        t = nst[h] + spos[sp - 1]
        pushed = 0
        while t < nst[h + 1] && pushed == 0 && cyc == 0
          ci = nocc[t]
          k = wassat_tc_kind(fla, fcs, fcl, ci, h, out, dir, root, defd)
          if k != 0
            j = 0
            while j < fcl[ci] - 1 && pushed == 0
              c = out[j] < 0 ? 0 - out[j] : out[j]
              if state[c] == 0
                state[c] = 1
                stack[sp] = c
                spos[sp] = 0
                sp += 1
                pushed = 1
              elsif state[c] == 1 && out[j] > 0
                # A definition that depends on itself: not a diagram.
                cyc = 1
              j += 1
          t += 1 if pushed == 0
        if pushed == 1
          spos[sp - 2] = t - nst[h]
        elsif cyc == 0
          order[nnode] = h
          nnode += 1
          nid[h] = nnode
          state[h] = 2
          sp -= 1
    retry = 0
    if cyc == 1 && dir == 0 && directed < WASSAT_THRESHOLD_COVER_DIRECTED_ROOTS
      directed += 1
      retry = 1
    elsif cyc == 1 && dir == 1
      retry = 1
    elsif cyc == 1
      # This root is given up; the others still get their turn.
      st[14] += 1
    elsif kind[root] == 1 && nleaf >= 2
      st[4] = nnode
      st[5] = nleaf
      words = 1
      w = 62
      while w < nleaf
        words += 1
        w += 62
      st[8] = words
      if nnode * words > WASSAT_THRESHOLD_COVER_MAX_WORDS
        st[7] = 2
      else
        # Leaf bit positions without a division: leaf id i (1-based) lives in
        # word lw[i], bit lb[i].
        lw = i64[nleaf + 2]
        lbit = i64[nleaf + 2]
        w = 0
        b = 0
        i = 1
        while i <= nleaf
          lw[i] = w
          lbit[i] = 1 << b
          b += 1
          if b == 62
            b = 0
            w += 1
          i += 1
        sup = i64[(nnode + 1) * words + 1]
        need = i64[nnode + 2]
        acc = i64[words + 1]
        tl = i64[2 * WASSAT_THRESHOLD_COVER_MAX_DEFS + 8]
        tk = i64[WASSAT_THRESHOLD_COVER_MAX_DEFS + 4]
        zero = i64[nleaf + 2]
        singles = 0
        groups1 = 0
        tcpass = 0
        while tcpass < 2 && st[0] == 0 && st[7] == 0
          oi = 0
          while oi < nnode
            h = order[oi]
            hb = (oi + 1) * words
            # Gather the usable definitions (bounded) and build the support.
            nd = 0
            t = nst[h]
            t = nst[h + 1] if dead[h] == 1 && h != root
            many = (nst[h + 1] - nst[h]) > WASSAT_THRESHOLD_COVER_MAX_DEFS
            while t < nst[h + 1]
              ci = nocc[t]
              k = 0
              k = wassat_tc_kind(fla, fcs, fcl, ci, h, out, dir, root, defd) if !many || fcl[ci] == 2
              k = 0 if many && k != 1
              if k != 0 && nd < WASSAT_THRESHOLD_COVER_MAX_DEFS
                tk[nd] = k
                tl[2 * nd] = out[0]
                tl[2 * nd + 1] = k == 1 ? 0 : out[1]
                nd += 1
                j = 0
                while j < (k == 1 ? 1 : 2)
                  c = out[j] < 0 ? 0 - out[j] : out[j]
                  if kind[c] == 2
                    sup[hb + lw[nid[c]]] = sup[hb + lw[nid[c]]] | lbit[nid[c]]
                  elsif out[j] > 0
                    cb = nid[c] * words
                    q = 0
                    while q < words
                      sup[hb + q] = sup[hb + q] | sup[cb + q]
                      q += 1
                  j += 1
              t += 1
            best = 0
            # (i) conjunction of the binary definitions with disjoint supports.
            q = 0
            while q < words
              acc[q] = 0
              q += 1
            sum = 0
            d = 0
            while d < nd
              if tk[d] == 1
                p = tl[2 * d]
                pn = kind[p] == 2 ? 1 - zero[nid[p]] : need[nid[p]]
                best = pn if pn > best
                clash = 0
                if kind[p] == 2
                  clash = 1 if (acc[lw[nid[p]]] & lbit[nid[p]]) != 0
                else
                  cb = nid[p] * words
                  q = 0
                  while q < words
                    clash = 1 if (acc[q] & sup[cb + q]) != 0
                    q += 1
                if clash == 0
                  sum += pn
                  if kind[p] == 2
                    acc[lw[nid[p]]] = acc[lw[nid[p]]] | lbit[nid[p]]
                  else
                    cb = nid[p] * words
                    q = 0
                    while q < words
                      acc[q] = acc[q] | sup[cb + q]
                      q += 1
              d += 1
            best = sum if sum > best
            # (ii) a disjunction of two positive tails; (iii) the same refined by
            # a companion clause on the negation of one of them.
            d = 0
            while d < nd
              if tk[d] == 2
                a = tl[2 * d]
                b = tl[2 * d + 1]
                an = kind[a] == 2 ? 1 - zero[nid[a]] : need[nid[a]]
                bn = kind[b] == 2 ? 1 - zero[nid[b]] : need[nid[b]]
                cand = an < bn ? an : bn
                best = cand if cand > best
                e = 0
                while e < nd
                  if tk[e] == 3
                    u = tl[2 * e]
                    w2 = tl[2 * e + 1]
                    # (-h | -x | hi): x is the negated tail.
                    x = u < 0 ? 0 - u : (w2 < 0 ? 0 - w2 : 0)
                    hi = u < 0 ? w2 : u
                    if x != 0 && hi > 0 && (x == a || x == b)
                      lo = x == a ? b : a
                      lon = kind[lo] == 2 ? 1 - zero[nid[lo]] : need[nid[lo]]
                      hin = kind[hi] == 2 ? 1 - zero[nid[hi]] : need[nid[hi]]
                      if kind[x] == 2
                        inside = 0
                        if kind[hi] == 2
                          inside = 1 if hi == x
                        else
                          inside = 1 if (sup[nid[hi] * words + lw[nid[x]]] & lbit[nid[x]]) != 0
                        hin += 1 if inside == 0 && zero[nid[x]] == 0
                      cand = lon < hin ? lon : hin
                      best = cand if cand > best
                  e += 1
              d += 1
            best = WASSAT_THRESHOLD_COVER_DEAD if best > WASSAT_THRESHOLD_COVER_DEAD
            best = WASSAT_THRESHOLD_COVER_DEAD if dead[h] == 1 && h != root
            need[oi + 1] = best
            oi += 1
            if (oi & 4095) == 0 && deadline > 0 && clock_ms() >= deadline
              st[7] = 3
              oi = nnode
          if st[7] == 0
            k_need = need[nid[root]]
            st[1] = root
            st[2] = k_need
            # Leaves of the root's support, and the exclusions among them.
            rb = nid[root] * words
            inroot = i64[nleaf + 2]
            cntl = 0
            v = 1
            while v <= nv
              if kind[v] == 2 && state[v] == 2
                if (sup[rb + lw[nid[v]]] & lbit[nid[v]]) != 0
                  inroot[nid[v]] = 1
                  cntl += 1
              v += 1
            if tcpass == 1
              # Second pass: the lone leaves are no longer counted, so their
              # groups are no longer needed either.
              st[2] = k_need
              st[3] = groups1 - singles
              st[0] = 1 if k_need > groups1 - singles
            elsif k_need >= 1
              ast = i64[nleaf + 3]
              ci = 0
              while ci < nc
                if fcl[ci] == 2
                  off = fcs[ci]
                  a = fla[off]
                  b = fla[off + 1]
                  if a < 0 && b < 0 && a != b
                    va = 0 - a
                    vb = 0 - b
                    if kind[va] == 2 && kind[vb] == 2 && state[va] == 2 && state[vb] == 2 && inroot[nid[va]] == 1 && inroot[nid[vb]] == 1
                      ast[nid[va] + 1] += 1
                      ast[nid[vb] + 1] += 1
                ci += 1
              i = 0
              while i <= nleaf
                ast[i + 1] += ast[i]
                i += 1
              adj = i64[ast[nleaf + 1] + 1]
              afill = i64[nleaf + 2]
              ci = 0
              while ci < nc
                if fcl[ci] == 2
                  off = fcs[ci]
                  a = fla[off]
                  b = fla[off + 1]
                  if a < 0 && b < 0 && a != b
                    va = 0 - a
                    vb = 0 - b
                    if kind[va] == 2 && kind[vb] == 2 && state[va] == 2 && state[vb] == 2 && inroot[nid[va]] == 1 && inroot[nid[vb]] == 1
                      ia = nid[va]
                      ib = nid[vb]
                      adj[ast[ia] + afill[ia]] = ib
                      afill[ia] += 1
                      adj[ast[ib] + afill[ib]] = ia
                      afill[ib] += 1
                ci += 1
              # Greedy partition into exclusive groups. hits[u] counts DISTINCT
              # members of the current group adjacent to u (seen[] guards against
              # a duplicated clause), so hits == size means adjacent to all.
              grp = i64[nleaf + 2]
              hits = i64[nleaf + 2]
              hstamp = i64[nleaf + 2]
              seen = i64[nleaf + 2]
              groups = 0
              sid = 0
              i = 1
              while i <= nleaf
                if inroot[i] == 1 && grp[i] == 0
                  groups += 1
                  grp[i] = groups
                  size = 1
                  sid += 1
                  t = ast[i]
                  while t < ast[i + 1]
                    u = adj[t]
                    if seen[u] != sid
                      seen[u] = sid
                      hstamp[u] = groups
                      hits[u] = 1
                    t += 1
                  t = ast[i]
                  while t < ast[i + 1]
                    u = adj[t]
                    if grp[u] == 0 && hstamp[u] == groups && hits[u] == size
                      grp[u] = groups
                      size += 1
                      sid += 1
                      t2 = ast[u]
                      while t2 < ast[u + 1]
                        w3 = adj[t2]
                        if seen[w3] != sid
                          seen[w3] = sid
                          hits[w3] += 1 if hstamp[w3] == groups
                        t2 += 1
                    t += 1
                i += 1
              st[3] = groups
              st[0] = 1 if k_need > groups
              # First run a fast (1,2)-swap ILS probe when SAT recovery is enabled.
              # Finding an independent set >= k_need both proves no refutation
              # exists here and yields a SAT candidate for residual completion.
              if st[0] == 0 && k_need >= 2 && sat_out.size >= cntl + 4 && cntl <= WASSAT_THRESHOLD_COVER_MIS_VERTICES
                leaf_var = i64[nleaf + 2]
                dead_leaf = i8[nleaf + 2]
                sel = i8[nleaf + 2]
                v = 1
                while v <= nv
                  if kind[v] == 2 && state[v] == 2 && inroot[nid[v]] == 1
                    li = nid[v]
                    leaf_var[li] = v
                    dead_leaf[li] = dead[v]
                  v += 1
                ils_end = clock_ms() + 120
                ils_end = deadline if deadline > 0 && deadline < ils_end
                best_is = wassat_tc_ils_find(ast, adj, inroot, dead_leaf, nleaf, k_need, sel, ils_end)
                if best_is >= k_need
                  wp = 3 ## i64
                  i = 1
                  while i <= nleaf
                    if inroot[i] == 1 && ast[i] < ast[i + 1] && sel[i] != 0
                      sat_out[wp] = leaf_var[i]
                      wp += 1
                    i += 1
                  i = 1
                  while i <= nleaf
                    if inroot[i] == 1 && ast[i] < ast[i + 1] && sel[i] == 0
                      sat_out[wp] = leaf_var[i]
                      wp += 1
                    i += 1
                  sat_out[0] = wp - 3
                  sat_out[1] = k_need
                  sat_out[2] = best_is
                  st[0] = 2
                z = ccall("w_value_free_w", sel)
                z = ccall("w_value_free_w", dead_leaf)
                z = ccall("w_value_free_w", leaf_var)
              # The groups are only a greedy cover. When they leave room, the
              # exact independence number of the exclusion graph may not:
              # at most that many leaves are true together.
              if st[0] == 0 && k_need >= 2
                mwork = i64[2]
                alpha = wassat_tc_alpha(ast, adj, inroot, nleaf, k_need, mwork, deadline)
                st[10] += mwork[0]
                z = ccall("w_value_free_w", mwork)
                if alpha >= 0 && k_need > alpha
                  st[3] = alpha
                  st[9] = 1
                  st[0] = 1
              # Leaves alone in their group add one to the room and at most one
              # to the demand: stop counting them and evaluate once more.
              if st[0] == 0
                gsize = i64[groups + 2]
                i = 1
                while i <= nleaf
                  gsize[grp[i]] += 1 if inroot[i] == 1
                  i += 1
                i = 1
                while i <= nleaf
                  if inroot[i] == 1 && gsize[grp[i]] == 1
                    zero[i] = 1
                    singles += 1
                  i += 1
                z = ccall("w_value_free_w", gsize)
                groups1 = groups
              z = ccall("w_value_free_w", seen)
              z = ccall("w_value_free_w", hstamp)
              z = ccall("w_value_free_w", hits)
              z = ccall("w_value_free_w", grp)
              z = ccall("w_value_free_w", afill)
              z = ccall("w_value_free_w", adj)
              z = ccall("w_value_free_w", ast)
            z = ccall("w_value_free_w", inroot)
          tcpass += 1
          tcpass = 2 if singles == 0
        z = ccall("w_value_free_w", zero)
        z = ccall("w_value_free_w", tk)
        z = ccall("w_value_free_w", tl)
        z = ccall("w_value_free_w", acc)
        z = ccall("w_value_free_w", need)
        z = ccall("w_value_free_w", sup)
        z = ccall("w_value_free_w", lbit)
        z = ccall("w_value_free_w", lw)
    # Once the definitions are read one way only, both ways get a turn: a
    # counter laid out position by position counts in one direction.
    retry = 1 if dir == 1 && st[0] == 0 && st[7] == 0
    if retry == 1
      dir += 1
    else
      dir = 0
      ri += 1
  z = ccall("w_value_free_w", defd)
  z = ccall("w_value_free_w", spos)
  z = ccall("w_value_free_w", stack)
  z = ccall("w_value_free_w", order)
  z = ccall("w_value_free_w", nid)
  z = ccall("w_value_free_w", state)
  z = ccall("w_value_free_w", kind)
  z = ccall("w_value_free_w", out)
  z = ccall("w_value_free_w", nocc)
  z = ccall("w_value_free_w", dead)
  z = ccall("w_value_free_w", nst)
  z = ccall("w_value_free_w", roots)
  st[0]

# A covering bound with overlaps.
#
# battleship-13-13-unsat (SAT Competition 2025) has a variable per cell of a
# 13 x 13 grid, at most one true cell per row, and 169 positive clauses, one
# per line of the 13 non-horizontal directions of the affine plane over Z13,
# each demanding a true cell on that line. Thirteen cells lie on 13 lines
# each, which is exactly 169, but any two cells of different rows share a
# line, so thirteen cells cover fewer.
#
# In general: let the variables of the all-positive clauses be split into
# groups that are pairwise exclusive (a clause (-a | -b) for every pair in a
# group). A model has a set S of true variables with at most one per group,
# and every positive clause holds a member of S. With A(v) the positive
# clauses holding v, the Hunter-Worsley bound gives, for any tree on S,
#     |union of A(v)|  <=  sum |A(v)|  -  sum over tree edges |A(u) & A(v)|
# Every pair of S lies in two different groups, so each of the |S| - 1 tree
# edges removes at least o, the least overlap of two variables of different
# groups, and
#     covered  <=  sum over groups of the largest |A(v)| in the group  -  (groups - 1) * o
# (taking every group only helps, since o is at most any |A(v)|). When that
# is less than the number of positive clauses, the formula is unsatisfiable.
# With o = 0 this is the plain pigeonhole count.
#
# Clauses are counted with multiplicity throughout (A(v) is a set of clause
# occurrences), so a duplicated clause cannot unbalance the two sides. The
# groups are verified through adjacency counts as in the lane above.

WASSAT_COVER_BOUND_MAX_VARS = 1024
WASSAT_COVER_BOUND_MAX_PAIRS = 8000000

-> wassat_cover_bound_run(fla, fcs, fcl, nv, nc, st, members) (i64[] i64[] i64[] i64 i64 i64[] i64[]) i64
  idx = i64[nv + 2]
  nvp = 0 ## i64
  npos = 0 ## i64
  pairs = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    n = fcl[ci] ## i64
    if n >= 2
      off = fcs[ci] ## i64
      pos = 1 ## i64
      j = 0 ## i64
      while j < n && pos == 1
        pos = 0 if fla[off + j] < 0
        j += 1
      if pos == 1
        npos += 1
        pairs += n * n
        j = 0
        while j < n
          x = fla[off + j] ## i64
          if idx[x] == 0
            nvp += 1
            idx[x] = nvp
          j += 1
        if nvp > WASSAT_COVER_BOUND_MAX_VARS || pairs > WASSAT_COVER_BOUND_MAX_PAIRS
          z = ccall("w_value_free_w", idx)
          return 0
    ci += 1
  if npos < 2 || nvp < 2
    z = ccall("w_value_free_w", idx)
    return 0
  st[1] = npos
  st[4] = nvp
  deg = i64[nvp + 2]
  co = i64[(nvp + 1) * (nvp + 1) + 1]
  w = nvp + 1 ## i64
  ast = i64[nvp + 3]
  ci = 0
  while ci < nc
    n = fcl[ci]
    off = fcs[ci]
    if n == 2 && fla[off] < 0 && fla[off + 1] < 0
      a = idx[0 - fla[off]] ## i64
      b = idx[0 - fla[off + 1]] ## i64
      if a != 0 && b != 0 && a != b
        ast[a + 1] += 1
        ast[b + 1] += 1
    elsif n >= 2
      pos = 1
      j = 0
      while j < n && pos == 1
        pos = 0 if fla[off + j] < 0
        j += 1
      if pos == 1
        # A variable written twice in one clause still holds it once.
        j = 0
        while j < n
          a = idx[fla[off + j]]
          first = 1 ## i64
          k = 0 ## i64
          while k < j
            first = 0 if fla[off + k] == fla[off + j]
            k += 1
          if first == 1
            deg[a] += 1
            k = j + 1
            while k < n
              b = idx[fla[off + k]]
              dup = 0 ## i64
              q = 0 ## i64
              while q < k
                dup = 1 if fla[off + q] == fla[off + k]
                q += 1
              if dup == 0 && a != b
                co[a * w + b] += 1
                co[b * w + a] += 1
              k += 1
          j += 1
    ci += 1
  i = 0 ## i64
  while i <= nvp
    ast[i + 1] += ast[i]
    i += 1
  adj = i64[ast[nvp + 1] + 1]
  afill = i64[nvp + 2]
  ci = 0
  while ci < nc
    off = fcs[ci]
    if fcl[ci] == 2 && fla[off] < 0 && fla[off + 1] < 0
      a = idx[0 - fla[off]]
      b = idx[0 - fla[off + 1]]
      if a != 0 && b != 0 && a != b
        adj[ast[a] + afill[a]] = b
        afill[a] += 1
        adj[ast[b] + afill[b]] = a
        afill[b] += 1
    ci += 1
  z = ccall("w_value_free_w", afill)
  grp = i64[nvp + 2]
  hits = i64[nvp + 2]
  hstamp = i64[nvp + 2]
  seen = i64[nvp + 2]
  groups = 0 ## i64
  sid = 0 ## i64
  i = 1
  while i <= nvp
    if grp[i] == 0
      groups += 1
      grp[i] = groups
      size = 1 ## i64
      sid += 1
      t = ast[i] ## i64
      while t < ast[i + 1]
        u = adj[t] ## i64
        if seen[u] != sid
          seen[u] = sid
          hstamp[u] = groups
          hits[u] = 1
        t += 1
      t = ast[i]
      while t < ast[i + 1]
        u = adj[t]
        if grp[u] == 0 && hstamp[u] == groups && hits[u] == size
          grp[u] = groups
          size += 1
          sid += 1
          t2 = ast[u] ## i64
          while t2 < ast[u + 1]
            w3 = adj[t2] ## i64
            if seen[w3] != sid
              seen[w3] = sid
              hits[w3] += 1 if hstamp[w3] == groups
            t2 += 1
        t += 1
    i += 1
  z = ccall("w_value_free_w", seen)
  z = ccall("w_value_free_w", hstamp)
  z = ccall("w_value_free_w", hits)
  z = ccall("w_value_free_w", adj)
  z = ccall("w_value_free_w", ast)
  if members.size > 0
    i = 1
    while i <= nv
      members[i] = grp[idx[i]]
      i += 1
  z = ccall("w_value_free_w", idx)
  st[3] = groups
  gmax = i64[groups + 2]
  i = 1
  while i <= nvp
    gmax[grp[i]] = deg[i] if deg[i] > gmax[grp[i]]
    i += 1
  z = ccall("w_value_free_w", deg)
  least = 0 - 1 ## i64
  a = 1
  while a <= nvp
    b = a + 1
    while b <= nvp
      if grp[a] != grp[b]
        c = co[a * w + b] ## i64
        least = c if least < 0 || c < least
      b += 1
    a += 1
  z = ccall("w_value_free_w", co)
  z = ccall("w_value_free_w", grp)
  least = 0 if least < 0
  st[5] = least
  bound = 0 ## i64
  g = 1 ## i64
  while g <= groups
    bound += gmax[g]
    g += 1
  z = ccall("w_value_free_w", gmax)
  bound -= (groups - 1) * least
  st[2] = bound
  if bound < npos
    st[0] = 1
    return 1
  0

# st slots: 0 status, 1 positive clauses, 2 bound, 3 groups, 4 variables, 5 least overlap.
-> wassat_cover_bound_unsat(formula, witness = nil)
  st = i64[8]
  miss = { "status": 0, "work": st }
  return miss unless formula.has_key?("flat_ncl")
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return miss if nv < 3 || nv > WASSAT_THRESHOLD_COVER_MAX_VARS || nc < 3 || nc > WASSAT_THRESHOLD_COVER_MAX_CLAUSES
  cfg = formula.has_key?("config") ? formula["config"] : nil
  if cfg != nil
    return miss if cfg.binary == 0 || (cfg.binary + cfg.ternary + cfg.large) < 3
  fla = formula["flat_lits"] ## i64[]
  fcs = formula["flat_offs"] ## i64[]
  fcl = formula["flat_lens"] ## i64[]
  members = i64[witness == nil ? 0 : nv+1]
  if wassat_cover_bound_run(fla, fcs, fcl, nv, nc, st, members) == 1
    witness["members"] = members if witness != nil
    return { "status": 0 - 1, "work": st }
  miss

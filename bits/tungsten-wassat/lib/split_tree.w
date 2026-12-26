# One positive row per leaf of a complete binary tree. Column k
# offers the leaf a choice at its ancestor of height k+1. Descend
# right if any leaf on the left takes that choice, left otherwise.
# If every cross pair is forbidden, the chosen side loses column k.
# At the final leaf all its choices have therefore been excluded.
#
# A cross pair can instead be conditional on an earlier turn g.
# On the right path at g, some left choice was true. Forbid the
# pair with each such witness. On the left path all left choices
# were false. Require the pair to imply some g choice, and forbid
# each witness on the right. Neither case assumes a choice exists.
use projected_drat

# The positive rows supply the variable permutation. Infer a common
# guard per level and then check each required clause by its own
# slot, so a duplicate cannot compensate for a missing premise.
-> wassat_split_check(lits, offs, lens, nc, n, h, guard, deadline) (i64[] i64[] i64[] i64 i64 i64 i64[] i64) bool
  rank = i32[n*h+1]
  i = 0 ## i64
  while i < n*h
    return false if lens[i / h] != h
    x = lits[offs[i / h]+i%h] ## i64
    return false if x <= 0 || x >= rank.size || rank[x] != 0
    rank[x] = i+1
    i += 1

  k = 0 ## i64
  while k < h
    guard[k] = -1
    k += 1
  c = n ## i64
  while c < nc
    p = offs[c] ## i64
    return false if lens[c] < 2
    x = -lits[p] ## i64
    return false if x <= 0 || x >= rank.size
    k = (rank[x]-1)%h
    g = 0 ## i64
    if lens[c] > 2
      z = lits[p+2].abs ## i64
      return false if z == 0 || z >= rank.size
      g = (rank[z]-1)%h
      return false if g <= k
    return false if guard[k] >= 0 && guard[k] != g
    guard[k] = g
    c += 1

  base = i64[h]
  count = 0 ## i64
  k = 0
  while k < h
    g = guard[k] ## i64
    return false if g < 0
    base[k] = count
    # Each pair needs one binary, or half a guard block of
    # triples plus one long clause on the left path only.
    pairs = (n >> 1) << k ## i64
    count += g == 0 ? pairs : (pairs << g) + (pairs >> 1)
    k += 1
  return false if count != nc-n
  seen = i8[count]
  c = n
  while c < nc
    return false if (c & 65535) == 0 && clock_ms() >= deadline
    p = offs[c] ## i64
    y = -lits[p+1] ## i64
    return false if y <= 0 || y >= rank.size
    a = rank[-lits[p]]-1 ## i64
    b = rank[y]-1 ## i64
    k = a%h
    return false if b%h != k
    a /= h
    b /= h
    w = 1 << k ## i64
    return false if (a & w) != 0 || (b & w) == 0 || (a >> (k+1)) != (b >> (k+1))
    pair = ((a >> (k+1))*w + (a & (w-1)))*w + (b & (w-1)) ## i64
    g = guard[k] ## i64
    slot = base[k]+pair ## i64
    if g > 0
      span = 1 << g ## i64
      if lens[c] == 3
        z = -lits[p+2] ## i64
        return false if z <= 0
        other = (rank[z]-1) / h ## i64
        return false if (other >> g) != ((a >> g) ^ 1)
        slot = base[k]+pair*span+(other & (span-1))
      else
        return false if (a & span) != 0
        j = 2 ## i64
        while j < lens[c]
          z = lits[p+j] ## i64
          return false if z <= 0 || z >= rank.size
          r = rank[z]-1 ## i64
          return false if r%h != g || (r / h >> (g+1)) != (a >> (g+1))
          j += 1
        # Remove the guard-side bit from the pair number.
        half = span*w / 2 ## i64
        slot = base[k]+((n*w / 2) << g)+(pair / (2*half))*half+pair%half
    return false if slot < 0 || slot >= count || seen[slot] != 0
    seen[slot] = 1
    c += 1
  clock_ms() < deadline

# Introduce a selector per internal node, equivalent to the OR of
# its left choices. A guarded cross pair resolves to a ternary lemma
# with the ancestor selector. Then a right choice rules out all
# left choices, contradicting the local selector on a right turn.
-> wassat_split_prove(lits,offs,n,h,guard,out,deadline)
  nv = n*h
  k = h
  while k > 0
    k -= 1
    w = 1 << k
    g = guard[k]
    i = 0
    while i < n
      return false if clock_ms() >= deadline
      s = nv+((n+i) >> (k+1))
      row = [0-s]
      j = i
      while j < i+w
        x = lits[offs[j]+k]
        out.clause(s,0-x)
        row.push(x)
        j += 1
      out.row(row)
      turn = 0
      if g > 0
        turn = nv+((n+i) >> (g+1))
        turn = 0-turn if (i & (1 << g)) != 0
      while j < i+2*w
        b = lits[offs[j]+k]
        if g > 0
          a = i
          while a < i+w
            out.clause(0-lits[offs[a]+k],0-b,turn)
            a += 1
        out.clause(0-b,0-s,turn)
        j += 1
      i += 2*w
  # Refute each path by its leaf clause, then resolve siblings.
  k = 0
  while k <= h
    i = 0
    while i < n
      row = []
      j = k
      while j < h
        s = nv+((n+i) >> (j+1))
        row.push((i & (1 << j)) == 0 ? s : 0-s)
        j += 1
      out.row(row)
      i += 1 << k
    k += 1
  true

-> wassat_split_tree(f,deadline,out = nil)
  nc = f["flat_ncl"]
  return false if nc < 4 || nc > 40000000 || f["flat_lits_bits"] == 32
  h = f["flat_lens"][0]
  return false if h < 2 || h > 12
  n = 1 << h
  return false if n*h != f["nvars"] || nc < n + n*(n-1) / 2
  guard = i64[h]
  lits = f["flat_lits"]; offs = f["flat_offs"]
  return false unless wassat_split_check(lits,offs,f["flat_lens"],nc,n,h,guard,deadline)
  out == nil || wassat_split_prove(lits,offs,n,h,guard,out,deadline)

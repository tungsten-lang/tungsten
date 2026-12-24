# Conflict-constrained covering where a selection can open more rows.
# A witness x can require a guard y via (-x y). Each guard in turn
# requires at least one witness via (-y x1 ... xk). Multiple guards
# may share a witness. We can refute this relaxation by exhausting
# the disjoint alternatives for the first witness of an open row.
use solver
use block_csp
use drat_output

# Index one implication per guard. Accept an empty support (-y).
# Other clauses may be discarded, never assumed.
-> wassat_obligation_rows(lits, offs, lens, nc, n, words, rows, covers) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[]) bool
  seen = i8[n]
  count = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    at = offs[ci] ## i64
    end_at = at+lens[ci] ## i64
    guard = -1 ## i64
    j = at ## i64
    while j < end_at
      v = lits[j] ## i64
      if v < -n && v >= -2*n && guard == -1
        guard = -v-n-1
      elsif v <= 0 || v > n
        break
      j += 1
    if j == end_at && guard >= 0 && seen[guard] == 0
      seen[guard] = 1
      count += 1
      j = at
      while j < end_at
        x = lits[j]-1 ## i64
        if x >= 0
          rows[guard*words+x / 64] |= 1 << (x%64)
          covers[x*words+guard / 64] |= 1 << (guard%64)
        j += 1
    ci += 1
  count == n

# Each witness has a paired guard. Check their mutual exclusion before
# using (-x y) to exclude the witness paired with y. A positive clause
# (x y) also opens y's row at the root, with x as an extra alternative.
# Adding that alternative everywhere only weakens the guarded row.
# Negative units (-x) remove x from avail; negative guard units (-y)
# forbid every witness requiring y and force x whenever (x y) is present.
-> wassat_obligation_edges(lits, offs, lens, nc, n, words, rows, covers, requires, req_by, excludes, fixed, neg_wit, neg_guard, pos_xy, need) (i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i64[] i64[] i64[] i8[] i8[] i8[] i32[] i64[]) bool
  paired = i8[n]
  i = 0 ## i64
  while i < n
    pos_xy[i] = -1
    i += 1
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 1
      p = lits[offs[ci]] ## i64
      if p > 0 && p <= n
        fixed[p-1] = 1
      elsif p < 0 && -p <= n
        neg_wit[-p-1] = 1
      elsif p > n && p <= 2*n
        y = p-n-1 ## i64
        need[y / 64] |= 1 << (y%64)
      elsif p < -n && -p <= 2*n
        neg_guard[-p-n-1] = 1
    elsif lens[ci] == 2
      a = lits[offs[ci]] ## i64
      b = lits[offs[ci]+1] ## i64
      if a.abs > b.abs
        t = a ## i64
        a = b
        b = t
      x = a.abs-1 ## i64
      y = b.abs-n-1 ## i64
      if a < 0 && b < 0 && y < 0
        z = b.abs-1 ## i64
        excludes[x*words+z / 64] |= 1 << (z%64)
        excludes[z*words+x / 64] |= 1 << (x%64)
      elsif x < n && y >= 0 && y < n
        if a < 0 && b > 0
          requires[x*words+y / 64] |= 1 << (y%64)
          req_by[y*words+x / 64] |= 1 << (x%64)
          excludes[x*words+y / 64] |= 1 << (y%64)
          excludes[y*words+x / 64] |= 1 << (x%64)
        elsif a < 0 && b < 0 && x == y
          paired[x] = 1
        elsif a > 0 && b > 0
          need[y / 64] |= 1 << (y%64)
          rows[y*words+x / 64] |= 1 << (x%64)
          covers[x*words+y / 64] |= 1 << (y%64)
          pos_xy[y] = x if pos_xy[y] < 0
    ci += 1
  i = 0 ## i64
  while i < n
    return false if paired[i] == 0
    i += 1
  true

# If every row is required from the outset, new requirements are
# redundant. Break ties in favor of a witness that can cover many
# rows and whose own row has few alternatives. Permute both axes,
# including all root masks, by the same bijection.
-> wassat_obligation_order(rows, covers, words, n) (i64[] i64[] i64 i64) i32[]
  score = i32[n]
  order = i32[n]
  i = 0 ## i64
  while i < n
    d = 0 ## i64
    j = 0 ## i64
    while j < words
      off = i*words+j ## i64
      d += wassat_block_pop64(covers[off])-wassat_block_pop64(rows[off])
      j += 1
    score[i] = d
    j = i
    while j > 0 && score[order[j-1]] < d
      order[j] = order[j-1]
      j -= 1
    order[j] = i
    i += 1
  order

-> wassat_obligation_permute(from, to, order, words, count) (i64[] i64[] i32[] i64 i64) i64
  i = 0 ## i64
  while i < count
    src = count == 1 ? 0 : order[i]*words ## i64
    j = 0 ## i64
    while j < order.size
      k = order[j] ## i64
      if (from[src+k / 64] & (1 << (k%64))) != 0
        to[i*words+j / 64] |= 1 << (j%64)
      j += 1
    i += 1
  0

# Resolve unconditional requirements first. This makes the final
# witness of each such row propagate even without assuming its guard.
-> wassat_obligation_start(rows,need,words,n,file,buf,compressed) (i64[] i64[] i64 i64 String u8[] bool) bool
  row = i64[n]
  i = 0 ## i64
  used = 0 ## i64
  while i < n
    if (need[i / 64] & (1 << (i%64))) != 0
      x = 0 ## i64
      count = 0 ## i64
      while x < n
        if (rows[i*words+x / 64] & (1 << (x%64))) != 0
          row[count] = x+1; count += 1
        x += 1
      # An empty required row already conflicts at the root. Leave
      # the single terminating empty clause to the final flush.
      if count > 0
        used = wassat_drat_put(buf,used,buf.size,row,0,count,0)
      return false if used < 0
      if used >= 1048576
        return false unless wassat_drat_chunk(file,buf,used,compressed)
        used = 0
    i += 1
  marker = "c wassat prefix\n"
  i = 0
  while i < marker.size
    buf[used] = marker.byte_at(i)
    used += 1; i += 1
  wassat_drat_chunk(file,buf,used,compressed)

# The last alternative follows by propagation. Emit the negated
# decision path for each other witness only after its subtree closes.
-> wassat_obligation_pop(work,path,buf,file,compressed) (i64[] i64[] u8[] String bool) bool
  work[2] = wassat_drat_put(buf,work[2],buf.size,path,0,work[1],0)
  work[1] -= 1
  return false if work[2] < 0
  if work[2] >= 1048576
    return false unless wassat_drat_chunk(file,buf,work[2],compressed)
    work[2] = 0
  true

# Each depth has its own available witnesses and required/covered rows.
# Remove a tried witness in the parent too, so siblings never reconsider
# a set containing it. Only result 0 means all alternatives failed.
-> wassat_obligation_dfs(rows, covers, requires, excludes, avail, need, done, words, base, deadline, work, path, order, buf, file, compressed) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i32[] u8[] String bool) i64
  work[0] += 1
  if (work[0] & 8191) == 0
    return -1 if clock_ms() >= deadline
    if (work[0] & 67108863) == 0 && env("WASSAT_PROFILE") == "1"
      wassat_prof_note("obligation_cover nodes=[work[0]]")
  best = 1025 ## i64
  pick = -1 ## i64
  k = 0 ## i64
  while k < words
    open_rows = need[base+k] & (-1 ^ done[base+k]) ## i64
    while open_rows != 0
      bit = wassat_block_ctz64(open_rows) ## i64
      open_rows ^= 1 << bit
      start = (64*k+bit)*words ## i64
      j = 0 ## i64
      d = 0 ## i64
      while j+4 <= words
        d += wassat_block_pop64(rows[start+j] & avail[base+j])
        d += wassat_block_pop64(rows[start+j+1] & avail[base+j+1])
        d += wassat_block_pop64(rows[start+j+2] & avail[base+j+2])
        d += wassat_block_pop64(rows[start+j+3] & avail[base+j+3])
        j += 4
      while j < words
        d += wassat_block_pop64(rows[start+j] & avail[base+j])
        j += 1
      return 0 if d == 0
      if d < best
        best = d
        pick = start
        break if d == 1
    break if best == 1
    k += 1
  return 1 if pick < 0
  child = base+words ## i64
  k = 0
  while k < words
    choices = rows[pick+k] & avail[base+k] ## i64
    while choices != 0
      bit = wassat_block_ctz64(choices)
      choices ^= 1 << bit
      avail[base+k] ^= 1 << bit
      start = (64*k+bit)*words
      j = 0
      while j < words
        avail[child+j] = avail[base+j] & (-1 ^ excludes[start+j])
        need[child+j] = need[base+j] | requires[start+j]
        done[child+j] = done[base+j] | covers[start+j]
        j += 1
      # Earlier siblings already exclude their witnesses. The last
      # alternative is forced, so it needs no explicit decision.
      best -= 1
      if path.size > 0 && best > 0
        path[work[1]] = 0-order[64*k+bit]-1
        work[1] += 1
      r = wassat_obligation_dfs(rows,covers,requires,excludes,avail,need,done,words,child,deadline,work,path,order,buf,file,compressed) ## i64
      return r if r != 0
      if path.size > 0 && best > 0
        return -1 unless wassat_obligation_pop(work,path,buf,file,compressed)
    k += 1
  0

# Specialized DFS when every row is already required at the root (required == n).
# Eliminates `need` array copies/reads and propagates forced unit rows (d == 1)
# in-place without stack frames or child copies, while visiting the exact same
# search tree and emitting the exact same proof trace as wassat_obligation_dfs.
-> wassat_obligation_dfs_all(rows, covers, excludes, avail, done, root_need, words, base, deadline, work, path, order, buf, file, compressed) (i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64[] i64[] i32[] u8[] String bool) i64
  while true
    work[0] += 1
    if (work[0] & 8191) == 0
      return -1 if clock_ms() >= deadline
      if (work[0] & 67108863) == 0 && env("WASSAT_PROFILE") == "1"
        wassat_prof_note("obligation_cover nodes=[work[0]]")
    best = 1025 ## i64
    pick = -1 ## i64
    k = 0 ## i64
    while k < words
      open_rows = root_need[k] & (-1 ^ done[base + k]) ## i64
      while open_rows != 0
        bit = wassat_block_ctz64(open_rows) ## i64
        open_rows ^= 1 << bit
        start = (64 * k + bit) * words ## i64
        j = 0 ## i64
        d = 0 ## i64
        while j + 4 <= words
          d += wassat_block_pop64(rows[start + j] & avail[base + j])
          d += wassat_block_pop64(rows[start + j + 1] & avail[base + j + 1])
          d += wassat_block_pop64(rows[start + j + 2] & avail[base + j + 2])
          d += wassat_block_pop64(rows[start + j + 3] & avail[base + j + 3])
          j += 4
        while j < words
          d += wassat_block_pop64(rows[start + j] & avail[base + j])
          j += 1
        return 0 if d == 0
        if d < best
          best = d
          pick = start
          break if d == 1
      break if best == 1
      k += 1
    return 1 if pick < 0
    if best == 1
      # Forced singleton witness: propagate in-place on `base` without recursing.
      k = 0
      while k < words
        m = rows[pick + k] & avail[base + k] ## i64
        if m != 0
          bit = wassat_block_ctz64(m)
          avail[base + k] ^= 1 << bit
          start = (64 * k + bit) * words
          j = 0
          while j + 4 <= words
            avail[base + j] &= -1 ^ excludes[start + j]
            avail[base + j + 1] &= -1 ^ excludes[start + j + 1]
            avail[base + j + 2] &= -1 ^ excludes[start + j + 2]
            avail[base + j + 3] &= -1 ^ excludes[start + j + 3]
            done[base + j] |= covers[start + j]
            done[base + j + 1] |= covers[start + j + 1]
            done[base + j + 2] |= covers[start + j + 2]
            done[base + j + 3] |= covers[start + j + 3]
            j += 4
          while j < words
            avail[base + j] &= -1 ^ excludes[start + j]
            done[base + j] |= covers[start + j]
            j += 1
          break
        k += 1
      next
    child = base + words ## i64
    k = 0
    while k < words
      choices = rows[pick + k] & avail[base + k] ## i64
      while choices != 0
        bit = wassat_block_ctz64(choices)
        choices ^= 1 << bit
        avail[base + k] ^= 1 << bit
        start = (64 * k + bit) * words
        j = 0
        while j + 4 <= words
          avail[child + j] = avail[base + j] & (-1 ^ excludes[start + j])
          avail[child + j + 1] = avail[base + j + 1] & (-1 ^ excludes[start + j + 1])
          avail[child + j + 2] = avail[base + j + 2] & (-1 ^ excludes[start + j + 2])
          avail[child + j + 3] = avail[base + j + 3] & (-1 ^ excludes[start + j + 3])
          done[child + j] = done[base + j] | covers[start + j]
          done[child + j + 1] = done[base + j + 1] | covers[start + j + 1]
          done[child + j + 2] = done[base + j + 2] | covers[start + j + 2]
          done[child + j + 3] = done[base + j + 3] | covers[start + j + 3]
          j += 4
        while j < words
          avail[child + j] = avail[base + j] & (-1 ^ excludes[start + j])
          done[child + j] = done[base + j] | covers[start + j]
          j += 1
        best -= 1
        if path.size > 0 && best > 0
          path[work[1]] = 0-order[64*k+bit]-1
          work[1] += 1
        r = wassat_obligation_dfs_all(rows, covers, excludes, avail, done, root_need, words, child, deadline, work, path, order, buf, file, compressed) ## i64
        return r if r != 0
        if path.size > 0 && best > 0
          return -1 unless wassat_obligation_pop(work,path,buf,file,compressed)
      k += 1
    return 0
  0

# Incremental unit + dead-row backward propagation for fast (non-proof) search.
# Any uncovered, non-needed row r with (rows[r] & avail) == 0 forces guard y_r
# false, which in turn forbids every witness x in req_by[r] (clause (-x y_r)).
# Only rows touched by newly killed witnesses (via covers[x]) or newly opened
# requirements are re-checked.
-> wassat_obligation_mark_dirty(covers, killed, dirty, words, dbase) (i64[] i64[] i64[] i64 i64) i64
  k = 0 ## i64
  while k < words
    m = killed[k] ## i64
    while m != 0
      bit = wassat_block_ctz64(m) ## i64
      m ^= 1 << bit
      cstart = (64 * k + bit) * words ## i64
      j = 0 ## i64
      while j < words
        dirty[dbase + j] |= covers[cstart + j]
        j += 1
    k += 1
  0

-> wassat_obligation_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, base, work) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64[]) i64
  j = 0 ## i64
  while j < words
    return 0 if (need[base + j] & (-1 ^ done[base + j]) & dead[base + j]) != 0
    j += 1
  progress = 1 ## i64
  while progress != 0
    progress = 0
    # Pass 1: needed dirty rows (d == 0 contradiction, d == 1 forced witness).
    k = 0 ## i64
    while k < words
      chk = dirty[base + k] & need[base + k] & (-1 ^ done[base + k]) ## i64
      dirty[base + k] &= (-1 ^ chk)
      while chk != 0
        bit = wassat_block_ctz64(chk) ## i64
        chk ^= 1 << bit
        rstart = (64 * k + bit) * words ## i64
        d = 0 ## i64
        lx = -1 ## i64
        j = 0
        while j < words
          m = rows[rstart + j] & avail[base + j] ## i64
          if m != 0
            d += wassat_block_pop64(m)
            break if d > 1
            lx = 64 * j + wassat_block_ctz64(m)
          j += 1
        return 0 if d == 0
        if d == 1
          work[0] += 1
          j = 0
          while j < words
            killed[j] = 0
            j += 1
          lw = lx / 64 ## i64
          lb = 1 << (lx - lw * 64) ## i64
          killed[lw] |= lb
          avail[base + lw] &= (-1 ^ lb)
          xstart = lx * words ## i64
          j = 0
          while j < words
            bef = avail[base + j] ## i64
            na = bef & (-1 ^ excludes[xstart + j]) ## i64
            avail[base + j] = na
            killed[j] |= bef ^ na
            new_nd = requires[xstart + j] & (-1 ^ need[base + j]) ## i64
            need[base + j] |= requires[xstart + j]
            done[base + j] |= covers[xstart + j]
            dirty[base + j] |= new_nd
            return 0 if (need[base + j] & (-1 ^ done[base + j]) & dead[base + j]) != 0
            j += 1
          wassat_obligation_mark_dirty(covers, killed, dirty, words, base)
          chk &= (-1 ^ done[base + k])
          progress = 1
      k += 1
    next if progress != 0
    # Pass 2: uncovered non-needed dirty rows -> dead-row backward propagation.
    k = 0
    while k < words
      chk = dirty[base + k] & (-1 ^ need[base + k]) & (-1 ^ done[base + k]) & (-1 ^ dead[base + k]) ## i64
      dirty[base + k] &= (-1 ^ chk)
      while chk != 0
        bit = wassat_block_ctz64(chk) ## i64
        chk ^= 1 << bit
        rstart = (64 * k + bit) * words ## i64
        any = 0 ## i64
        j = 0
        while j < words
          if (rows[rstart + j] & avail[base + j]) != 0
            any = 1
            break
          j += 1
        if any == 0
          dead[base + k] |= 1 << bit
          any_k = 0 ## i64
          j = 0
          while j < words
            bef = avail[base + j] ## i64
            na = bef & (-1 ^ req_by[rstart + j]) ## i64
            avail[base + j] = na
            diff = bef ^ na ## i64
            killed[j] = diff
            any_k |= diff
            j += 1
          if any_k != 0
            wassat_obligation_mark_dirty(covers, killed, dirty, words, base)
            progress = 1
      k += 1
  1

-> wassat_obligation_dfs_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, base, deadline, work) (i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64[] i64 i64 i64 i64[]) i64
  work[0] += 1
  if (work[0] & 4095) == 0
    return -1 if clock_ms() >= deadline
    if (work[0] & 67108863) == 0 && env("WASSAT_PROFILE") == "1"
      wassat_prof_note("obligation_cover nodes=[work[0]]")
  return 0 if wassat_obligation_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, base, work) == 0
  best = 1025 ## i64
  pick = -1 ## i64
  k = 0 ## i64
  while k < words
    open_rows = need[base + k] & (-1 ^ done[base + k]) ## i64
    while open_rows != 0
      bit = wassat_block_ctz64(open_rows) ## i64
      open_rows ^= 1 << bit
      start = (64 * k + bit) * words ## i64
      j = 0 ## i64
      d = 0 ## i64
      while j + 4 <= words
        d += wassat_block_pop64(rows[start + j] & avail[base + j])
        d += wassat_block_pop64(rows[start + j + 1] & avail[base + j + 1])
        d += wassat_block_pop64(rows[start + j + 2] & avail[base + j + 2])
        d += wassat_block_pop64(rows[start + j + 3] & avail[base + j + 3])
        j += 4
      while j < words
        d += wassat_block_pop64(rows[start + j] & avail[base + j])
        j += 1
      return 0 if d == 0
      if d < best
        best = d
        pick = start
        break if d <= 2
    break if best <= 2
    k += 1
  return 1 if pick < 0
  row = pick / words ## i64
  pick_word = row / 64 ## i64
  pick_bit = 1 << (row % 64) ## i64
  child = base + words ## i64
  k = 0
  while k < words
    choices = rows[pick + k] & avail[base + k] ## i64
    while choices != 0
      bit = wassat_block_ctz64(choices) ## i64
      lbit = 1 << bit ## i64
      choices ^= lbit
      next if (avail[base + k] & lbit) == 0
      avail[base + k] ^= lbit
      x = 64 * k + bit ## i64
      xstart = x * words ## i64
      j = 0
      while j < words
        killed[j] = 0
        j += 1
      killed[k] = lbit
      ok_c = 1 ## i64
      j = 0
      while j < words
        bef = avail[base + j] ## i64
        na = bef & (-1 ^ excludes[xstart + j]) ## i64
        avail[child + j] = na
        killed[j] |= bef ^ na
        new_nd = requires[xstart + j] & (-1 ^ need[base + j]) ## i64
        need[child + j] = need[base + j] | requires[xstart + j]
        done[child + j] = done[base + j] | covers[xstart + j]
        dead[child + j] = dead[base + j]
        dirty[child + j] = new_nd
        ok_c = 0 if (need[child + j] & (-1 ^ done[child + j]) & dead[child + j]) != 0
        j += 1
      if ok_c != 0
        wassat_obligation_mark_dirty(covers, killed, dirty, words, child)
        r = wassat_obligation_dfs_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, child, deadline, work) ## i64
        return r if r != 0
      # Propagate removal of x in parent before trying remaining siblings.
      j = 0
      while j < words
        dirty[base + j] = covers[xstart + j]
        j += 1
      return 0 if wassat_obligation_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, base, work) == 0
      # Propagation can choose a witness that covers this row. The remaining
      # choices are then not all the alternatives, so branch on another row.
      if (done[base + pick_word] & pick_bit) != 0
        return wassat_obligation_dfs_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, base, deadline, work)
      choices &= avail[base + k]
    k += 1
  0

-> wassat_obligation_refute(f, deadline, work, full_deadline = 0, file = "", compressed = false)
  n = f["nvars"] / 2
  nc = f["flat_ncl"]
  return false if n < 2 || n > 1024 || f["nvars"] != 2*n || nc > 400000 || f["flat_lits_bits"] == 32
  return false if clock_ms() >= deadline
  words = (n+63) / 64
  rows = i64[n*words]
  covers = i64[n*words]
  requires = i64[n*words]
  req_by = i64[n*words]
  excludes = i64[n*words]
  fixed = i8[n]
  neg_wit = i8[n]
  neg_guard = i8[n]
  pos_xy = i32[n]
  avail = i64[(n+2)*words]
  need = i64[(n+2)*words]
  done = i64[(n+2)*words]
  lits = f["flat_lits"]
  offs = f["flat_offs"]
  lens = f["flat_lens"]
  return false unless wassat_obligation_rows(lits,offs,lens,nc,n,words,rows,covers)
  return false unless wassat_obligation_edges(lits,offs,lens,nc,n,words,rows,covers,requires,req_by,excludes,fixed,neg_wit,neg_guard,pos_xy,need)
  i = 0
  while i < n
    avail[i / 64] |= 1 << (i%64)
    i += 1
  i = 0
  while i < n
    avail[i / 64] &= (-1 ^ (1 << (i%64))) if neg_wit[i] != 0
    if neg_guard[i] != 0
      j = 0
      while j < words
        avail[j] &= (-1 ^ req_by[i*words+j])
        j += 1
      fixed[pos_xy[i]] = 1 if pos_xy[i] >= 0
    i += 1
  i = 0
  while i < n
    if fixed[i] != 0
      if (avail[i / 64] & (1 << (i%64))) == 0
        # Unit clauses already conflict, so the empty clause is a full proof.
        return true if file == ""
        buf = u8[64]
        used = wassat_drat_put(buf,0,buf.size,i64[1],0,0,0)
        return used > 0 && wassat_drat_chunk(file,buf,used,compressed)
      avail[i / 64] ^= 1 << (i%64)
      j = 0
      while j < words
        avail[j] &= (-1 ^ excludes[i*words+j])
        need[j] |= requires[i*words+j]
        done[j] |= covers[i*words+j]
        j += 1
    i += 1
  required = 0
  words.times -> (j) required += wassat_block_pop64(need[j])
  stop = required == n && full_deadline > 0 ? full_deadline : deadline
  if file == ""
    dead = i64[(n + 2) * words]
    dirty = i64[(n + 2) * words]
    killed = i64[words]
    i = 0
    while i < n
      dirty[i / 64] |= 1 << (i % 64)
      i += 1
    result = wassat_obligation_dfs_prop(rows, covers, requires, req_by, excludes, avail, need, done, dead, dirty, killed, words, 0, stop, work)
    return result == 0
  # Proof-generating path (DRAT, streamed to file).
  return false if work.size < 3
  path = i64[n]
  buf = u8[1048576+12*n+6]
  work[1] = 0; work[2] = 0
  return false unless wassat_obligation_start(rows,need,words,n,file,buf,compressed)
  order = i32[n]
  if required == n
    order = wassat_obligation_order(rows,covers,words,n)
    sorted_rows = i64[n*words]
    sorted_covers = i64[n*words]
    sorted_excludes = i64[n*words]
    sorted_avail = i64[(n+1)*words]
    sorted_done = i64[(n+1)*words]
    wassat_obligation_permute(rows,sorted_rows,order,words,n)
    wassat_obligation_permute(covers,sorted_covers,order,words,n)
    wassat_obligation_permute(excludes,sorted_excludes,order,words,n)
    wassat_obligation_permute(avail,sorted_avail,order,words,1)
    wassat_obligation_permute(done,sorted_done,order,words,1)
    result = wassat_obligation_dfs_all(sorted_rows,sorted_covers,sorted_excludes,sorted_avail,sorted_done,need,words,0,stop,work,path,order,buf,file,compressed)
  else
    n.times -> (i) order[i] = i
    result = wassat_obligation_dfs(rows,covers,requires,excludes,avail,need,done,words,0,stop,work,path,order,buf,file,compressed)
  return false unless result == 0
  used = wassat_drat_put(buf,work[2],buf.size,path,0,0,0)
  used > 0 && wassat_drat_chunk(file,buf,used,compressed)

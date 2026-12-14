# Interval graph packing. A model gives each item a nonempty interval
# on each axis. Two items are disjoint on at least one axis. A clause
# on the edges of a clique demands an intersection somewhere in it.
#
# On each axis, order disjoint intervals from left to right. This is a
# partial order. Place every item at the maximum sum of lengths on a
# chain preceding it. The checked scales bound every chain, so this
# placement fits and preserves every separation. If the resulting
# rectangles cannot be packed, the original formula has no model.
use packing_scale
use rectangle_tiling

-> wassat_pack_row(lits, offs, lens, ci, a, b, c) (i64[] i64[] i64[] i64 i64 i64 i64) bool
  p = offs[ci] ## i64
  if c == 0
    return lens[ci] == 2 && lits[p] == a && lits[p + 1] == b
  lens[ci] == 3 && lits[p] == a && lits[p + 1] == b && lits[p + 2] == c

# Check the two directions of the intersection definition. Every
# witness is equivalent to joint occupancy at its coordinate. The edge
# is exactly the disjunction of these witnesses.
-> wassat_pack_edges(lits, offs, lens, ci, n, left, right) (i64[] i64[] i64[] i64 i64 i64[] i64[]) bool
  pairs = left.size ## i64
  first = 2 * pairs + 1 ## i64
  witness = first + 2 * n * n ## i64
  link = ci + 6 * pairs * n ## i64
  e = 0 ## i64
  while e < 2 * pairs
    base = first + (e / pairs) * n * n ## i64
    x = base + left[e % pairs] * n ## i64
    y = base + right[e % pairs] * n ## i64
    return false if lens[link + n] != n + 1
    p = offs[link + n] ## i64
    return false if lits[p + n] != -1 - e
    j = 0 ## i64
    while j < n
      return false unless wassat_pack_row(lits, offs, lens, ci, 0 - witness, x + j, 0)
      return false unless wassat_pack_row(lits, offs, lens, ci + 1, 0 - witness, y + j, 0)
      return false unless wassat_pack_row(lits, offs, lens, ci + 2, 0 - x - j, 0 - y - j, witness)
      return false unless wassat_pack_row(lits, offs, lens, link + j, 0 - witness, e + 1, 0)
      return false if lits[p + j] != witness
      witness += 1
      ci += 3
      j += 1
    link += n + 1
    e += 1
  true

-> wassat_pack_decode(lits, offs, lens, nv, nc, nl, n, first, work) (i64[] i64[] i64[] i64 i64 i64 i64 i64 i64[]) i64
  pairs = n * (n - 1) / 2 ## i64
  return 0 if 2 * (pairs + n * n + n * pairs) > nv
  demands = first + 2 * n + n * (n - 1) * (n - 2) + pairs ## i64
  links = 2 * pairs * (4 * n + 1) ## i64
  return 0 if demands + links >= nc
  # Only the contiguous checked subformula is needed. Other clauses
  # can eliminate packings, but cannot create one.
  stop = demands ## i64
  while stop < nc - links && stop - demands < 250000
    p = offs[stop] ## i64
    return 0 if p < 0 || p >= nl
    break if lits[p] <= 0
    stop += 1
  return 0 if stop == demands
  i = first ## i64
  while i < stop + links
    return 0 if lens[i] < 1 || lens[i] > pairs + n || offs[i] < 0 || offs[i] > nl - lens[i]
    i += 1

  # A row is nonempty and convex. Any two occupied positions more
  # than one apart force the next position after the left endpoint.
  i = 0
  ci = first + 2 * n ## i64
  while i < 2 * n
    return 0 if lens[first + i] != n
    base = 2 * pairs + 1 + i * n ## i64
    j = 0 ## i64
    while j < n
      return 0 if lits[offs[first + i] + j] != base + j
      k = j + 2 ## i64
      while k < n
        return 0 unless wassat_pack_row(lits, offs, lens, ci, 0 - base - j, 0 - base - k, base + j + 1)
        ci += 1
        k += 1
      j += 1
    i += 1
  left = i64[pairs]
  right = i64[pairs]
  i = 0
  e = 0 ## i64
  while i < n
    j = i + 1
    while j < n
      left[e] = i
      right[e] = j
      return 0 unless wassat_pack_row(lits, offs, lens, ci, -1 - e, -1 - e - pairs, 0)
      ci += 1
      e += 1
      j += 1
    i += 1
  return 0 unless wassat_pack_edges(lits, offs, lens, stop, n, left, right)

  # Distinct edges over k vertices form a clique iff there are k(k-1)/2.
  masks = i64[stop - demands]
  marked = i64[pairs]
  split = stop ## i64
  while ci < stop
    if (ci & 1023) == 0 && clock_ms() >= work[0]
      return 0
    p = offs[ci]
    if lits[p] > pairs && split == stop
      split = ci
    offset = ci < split ? 1 : pairs + 1 ## i64
    bits = 0 ## i64
    j = 0
    while j < lens[ci]
      e = lits[p + j] - offset
      return 0 if e < 0 || e >= pairs || marked[e] == ci
      marked[e] = ci
      bits |= (1 << left[e]) | (1 << right[e])
      j += 1
    k = popcount(bits)
    return 0 if 2 * j != k * (k - 1)
    masks[ci - demands] = bits
    ci += 1
  work[1] = n
  w = i64[n]
  h = i64[n]
  work[2] = wassat_pack_scale(masks, 0, split - demands, n, w, work)
  return 0 if work[2] == 0
  work[3] = wassat_pack_scale(masks, split - demands, masks.size, n, h, work)
  return 0 if work[3] == 0
  wassat_rectangle_tiling(w, h, work)

-> wassat_interval_pack_flat(lits, offs, lens, nv, nc, nl, work) (i64[] i64[] i64[] i64 i64 i64 i64[]) i64
  return 0 if nc < 2 || nl < 2 || offs.size < nc || lens.size < nc || lits.size < nl
  n = 3 ## i64
  while n <= 24
    # Skip optional leading symmetry clauses. The prefix is never used
    # to constrain the items or the tiling.
    first = n * (n - 1) ## i64
    if first < nc && lens[first] == n
      p = offs[first] ## i64
      if p >= 0 && p < nl && lits[p] == first + 1
        return wassat_pack_decode(lits, offs, lens, nv, nc, nl, n, first, work)
    n += 1
  0

-> wassat_interval_pack_refute(formula, work, deadline)
  return 0 if work.size < 10 || formula["flat_lits_bits"] == 32 || deadline <= clock_ms()
  i = 0
  while i < 10
    work[i] = 0
    i += 1
  work[0] = deadline
  wassat_interval_pack_flat(formula["flat_lits"], formula["flat_offs"], formula["flat_lens"],
    formula["nvars"], formula["flat_ncl"], formula["flat_nlits"], work)

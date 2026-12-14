# Exhaust an exact-area rectangular tiling with fixed orientations.
# Each board row is a word of free cells, padded by two occupied rows
# above and below. Returns -1 only for exhaustion. A tiling is a model
# of a relaxation, so even a successful packing returns unknown.
#
# work[0..9] = deadline, count, width, height, scale nodes, placements
# visited, gap nodes, expired, minimum height, area.

# Once only unit-width rectangles remain, their heights must partition
# the vertical runs. Two runs with the same space left are interchangeable.
-> wassat_tile_fill(h, gaps, count, d, work) (i64[] i64[] i64 i64 i64[]) i64
  if (work[6] & 1023) == 0 && clock_ms() >= work[0]
    work[7] = 1
    return 0
  work[6] += 1
  return 0 if d == work[1]
  tried = 0 ## i64
  i = 0 ## i64
  while i < count
    size = gaps[i] ## i64
    rest = size - h[d] ## i64
    if (rest == 0 || rest >= work[8]) && (tried & (1 << size)) == 0
      tried |= 1 << size
      gaps[i] = rest
      status = wassat_tile_fill(h, gaps, count, d + 1, work) ## i64
      gaps[i] = size
      return 0 if status == 0
    i += 1
  -1

-> wassat_tile_columns(h, rows, gaps, d, work) (i64[] i64[] i64[] i64 i64[]) i64
  count = 0 ## i64
  x = 0 ## i64
  while x < work[2]
    run = 0 ## i64
    y = 2 ## i64
    while y <= work[3] + 2
      if (rows[y] & (1 << x)) != 0
        run += 1
      elsif run > 0
        return -1 if count >= work[1] - d || run < work[8]
        gaps[count] = run
        count += 1
        run = 0
      y += 1
    x += 1
  wassat_tile_fill(h, gaps, count, d, work)

-> wassat_tile_place(w, h, rows, gaps, d, first, work) (i64[] i64[] i64[] i64[] i64 i64 i64[]) i64
  if (work[5] & 1023) == 0 && clock_ms() >= work[0]
    work[7] = 1
    return 0
  work[5] += 1
  return 0 if d == work[1]
  a = w[d] ## i64
  b = h[d] ## i64
  return wassat_tile_columns(h, rows, gaps, d, work) if a == 1
  width = work[2] ## i64
  height = work[3] ## i64
  y = first / width ## i64
  last = height - b ## i64
  # The relaxed board has no fixed objects. Independent reflections
  # put the first rectangle's center in the upper left quarter.
  last /= 2 if d == 0
  while y <= last
    p = y + 2 ## i64
    free = rows[p] ## i64
    k = p + 1 ## i64
    while k < p + b && free != 0
      free &= rows[k]
      k += 1
    # A one-cell vertical gap cannot survive in a perfect tiling
    # unless an item has height one.
    if work[8] > 1
      bad = (rows[p - 1] & (rows[p - 2] ^ -1)) | (rows[p + b] & (rows[p + b + 1] ^ -1)) ## i64
      free &= bad ^ -1
    # Double the required free run, then cover its remaining suffix.
    span = 1 ## i64
    while 2 * span <= a
      free &= free >> span
      span *= 2
    free &= free >> (a - span)
    free &= (1 << ((width - a) / 2 + 1)) - 1 if d == 0
    free &= -1 << (first % width) if y == first / width
    while free != 0
      x = ctz(free) ## i64
      free &= free - 1
      mask = ((1 << a) - 1) << x ## i64
      k = p
      while k < p + b
        rows[k] ^= mask
        k += 1
      # Identical items may be numbered in placement order.
      lower = 0 ## i64
      if d + 1 < work[1] && w[d + 1] == a && h[d + 1] == b
        lower = y * width + x + 1
      status = wassat_tile_place(w, h, rows, gaps, d + 1, lower, work) ## i64
      k = p
      while k < p + b
        rows[k] ^= mask
        k += 1
      return 0 if status == 0
    y += 1
  -1

-> wassat_rectangle_tiling(w, h, work) (i64[] i64[] i64[]) i64
  n = work[1] ## i64
  width = work[2] ## i64
  height = work[3] ## i64
  return 0 if width < 1 || height < 1 || width > 32 || height > 32 || n < 1 || n > w.size || n > h.size
  return 0 if clock_ms() >= work[0]
  work[8] = height
  work[9] = 0
  keys = i64[n]
  i = 0 ## i64
  while i < n
    a = w[i] ## i64
    b = h[i] ## i64
    return 0 if a < 1 || a > width || b < 1 || b > height
    work[8] = b if b < work[8]
    work[9] += a * b
    key = a == 1 ? b : 1024 + a * b ## i64
    j = i ## i64
    while j > 0 && keys[j - 1] < key
      keys[j] = keys[j - 1]
      w[j] = w[j - 1]
      h[j] = h[j - 1]
      j -= 1
    keys[j] = key
    w[j] = a
    h[j] = b
    i += 1
  return -1 if work[9] > width * height
  return 0 if work[9] < width * height
  rows = i64[height + 4]
  i = 2
  while i < height + 2
    rows[i] = (1 << width) - 1
    i += 1
  wassat_tile_place(w, h, rows, i64[n], 0, 0, work)

# Filter the 32-input miter's truth table in cubes (partial assignments).
# Each wire has two masks, one per possible value. A free input has both
# bits set. At a gate we take the union over all possible input tuples.
# This may lose correlations between wires but never removes a real value.
# Only a zero bit in the output's true mask excludes a whole cube.
use atomic_stop

# First screen 23 inputs, then split each survivor on three more.
# The six remaining inputs are traversed in Gray order. Each prefix
# gets a byte for the eight assignments to the three split inputs.
WASSAT_CUBE_FREE = 6
WASSAT_CUBE_PREFIX = 32 - 3 - WASSAT_CUBE_FREE

# Fold inversions into the mask addresses for XOR, AND and majority.
# For other gates keep the verified table and a sentinel above its last
# row. Unused input addresses are zero, the constant all-ones mask.
-> wassat_cube_gate(code, index, v, inputs, arity, table, op, ia, ib, io)
  at = 6 * index
  code[at] = 2 * v
  j = 0
  while j < arity
    code[at + 2 + j] = 2 * inputs[j]
    j += 1
  if op >= 1 && op <= 3
    code[at] ^= io & 1
    code[at+1] = op
    code[at+2] ^= ia & 1
    code[at+3] ^= ib & 1
  else
    code[at+1] = table | (1 << (1 << arity))

-> wassat_cube_possible(code, possible, output) (i64[] i64[] i64) i64
  possible[0] = -1
  i = 0 ## i64
  while i < code.size
    dst = code[i] ## i64
    op = code[i+1] ## i64
    a = code[i+2] ## i64
    b = code[i+3] ## i64
    a0 = possible[a] ## i64
    a1 = possible[a ^ 1] ## i64
    b0 = possible[b] ## i64
    b1 = possible[b ^ 1] ## i64
    if op == 2
      possible[dst] = a0 | b0
      possible[dst ^ 1] = a1 & b1
    elsif op == 1
      possible[dst] = (a0 & b0) | (a1 & b1)
      possible[dst ^ 1] = (a0 & b1) | (a1 & b0)
    elsif op == 3
      c = code[i+4] ## i64
      possible[dst] = (a0 & b0) | ((a0 | b0) & possible[c])
      possible[dst ^ 1] = (a1 & b1) | ((a1 | b1) & possible[c+1])
    else
      c = code[i+4] ## i64
      d = code[i+5] ## i64
      possible[dst] = 0
      possible[dst+1] = 0
      row = 0 ## i64
      while op > 1
        both = possible[a+(row & 1)] & possible[b+((row >> 1) & 1)] ## i64
        rest = possible[c+((row >> 2) & 1)] & possible[d+(row >> 3)] ## i64
        possible[dst+(op & 1)] |= both & rest
        op = op >> 1
        row += 1
    i += 6
  possible[2*output+1]

# Sample only to select the partition. Try leaving each input free in
# turn and prefer the one that adds the fewest surviving cubes. The
# refutation below starts over and visits every fixed assignment.
-> wassat_cube_choose(code, pis, possible, samples, output, gray) (i64[] i64[] i64[] i64[] i64 i64[]) i64
  seed = 123 ## i64
  i = 0
  while i < samples.size
    seed ^= seed << 13
    seed ^= seed >> 7
    seed ^= seed << 17
    samples[i] = seed
    i += 1
  chosen = 0 ## i64
  k = 0
  while k < 32 - WASSAT_CUBE_PREFIX
    best = 0 ## i64
    least = 257
    i = 0
    while i < 32
      bit = 1 << i ## i64
      if (chosen & bit) == 0
        score = 0
        row = 0
        while row < 4 && score < least
          j = 0
          while j < 32
            v = 2*pis[j]
            if ((chosen | bit) & (1 << j)) != 0
              possible[v] = -1
              possible[v+1] = -1
            else
              value = samples[32*row+j]
              possible[v] = value ^ -1
              possible[v+1] = value
            j += 1
          score += popcount(wassat_cube_possible(code, possible, output))
          row += 1
        if score < least
          least = score
          best = bit
      i += 1
    # Keep the original walk if over a quarter of the 256 samples survive.
    return 0 if least > 64
    chosen |= best
    k += 1
    gray[0] = chosen if k == WASSAT_CUBE_FREE
  chosen

-> wassat_cube_plan(nv, pis, order, code, output)
  mask = i64[1]
  chosen = wassat_cube_choose(code, pis, i64[2*(nv+1)], i64[128], output, mask)
  return nil unless popcount(chosen) == 32 - WASSAT_CUBE_PREFIX
  return nil unless popcount(mask[0]) == WASSAT_CUBE_FREE && (chosen & mask[0]) == mask[0]
  # Retain the existing fanout order among the Gray bits.
  fixed = i64[32 - WASSAT_CUBE_FREE]
  gray = 0
  count = 0
  split = WASSAT_CUBE_PREFIX
  i = 0
  while i < 32
    index = order[i]
    if (mask[0] & (1 << index)) != 0
      order[gray] = index
      gray += 1
    elsif (chosen & (1 << index)) != 0
      fixed[split] = pis[index]
      split += 1
    else
      fixed[count] = pis[index]
      count += 1
    i += 1
  {"code": code, "fixed": fixed}

# Enumerate 64 consecutive prefixes per word. The low six inputs already
# have the ordinary truth-table masks. At most 64 words fit in a block.
-> wassat_cube_screen(code, possible, fixed, output, lo, hi, prefixes) (i64[] i64[] i64[] i64 i64 i64 i64[]) i64
  count = 0 ## i64
  batch = lo
  while batch < hi
    i = 6
    while i < WASSAT_CUBE_PREFIX
      value = 0 - ((batch >> (i-6)) & 1)
      possible[2*fixed[i]] = value ^ -1
      possible[2*fixed[i]+1] = value
      i += 1
    live = wassat_cube_possible(code, possible, output)
    while live != 0
      prefixes[count] = 64 * batch + ctz(live)
      count += 1
      live &= live - 1
    batch += 1
  count

# Expand up to eight surviving prefixes into one word. Each byte holds
# all eight extensions of its prefix by the next three inputs.
-> wassat_cube_split(code, possible, fixed, output, prefixes, first, count) (i64[] i64[] i64[] i64 i64[] i64 i64) i64
  width = count - first
  width = 8 if width > 8
  j = 0 ## i64
  while j < WASSAT_CUBE_PREFIX
    value = 0 ## i64
    i = 0
    while i < width
      value |= ((prefixes[first+i] >> j) & 1) << (8*i)
      i += 1
    value *= 255
    possible[2*fixed[j]] = value ^ -1
    possible[2*fixed[j]+1] = value
    j += 1
  live = wassat_cube_possible(code, possible, output)
  return live if width == 8
  live & ((1 << (8*width)) - 1)

# Pack survivors as bit columns for the existing 2048-way exact
# evaluator. Return any bits that did not fit for the next pack.
-> wassat_cube_pack(values, fixed, prefixes, first, live, lane) (i64[] i64[] i64[] i64 i64 i64) i64
  while live != 0 && lane < 2048
    bit = ctz(live)
    live &= live - 1
    cube = prefixes[first+(bit >> 3)] | ((bit & 7) << WASSAT_CUBE_PREFIX)
    shift = lane & 63
    j = 0 ## i64
    while j < fixed.size
      dest = 32*fixed[j]+(lane >> 6)
      values[dest] = 0 if shift == 0
      values[dest] |= ((cube >> j) & 1) << shift
      j += 1
    lane += 1
  live

-> wassat_cube_worker(cubes, nv, output, masks, gray, topo, n, offsets, lengths, ctz_tab,
                       gates, program, g_off, g_cnt, cl_off, cl_len, lits, stop, counts, slot, batches)
  fixed = cubes["fixed"] ## i64[]
  code = cubes["code"] ## i64[]
  possible = i64[2*(nv+1)]
  split = i64[2*(nv+1)]
  prefixes = i64[4096]
  values = i64[32*(nv+1)]
  hit = i64[1]
  i = 0
  while i < WASSAT_CUBE_FREE
    possible[2*gray[i]] = -1
    possible[2*gray[i]+1] = -1
    split[2*gray[i]] = -1
    split[2*gray[i]+1] = -1
    i += 1
  i = 0
  while i < 3
    v = 2*fixed[WASSAT_CUBE_PREFIX+i]
    possible[v] = -1
    possible[v+1] = -1
    split[v] = masks[i] ^ -1
    split[v+1] = masks[i]
    i += 1
  i = 0
  while i < 6
    possible[2*fixed[i]] = masks[i] ^ -1
    possible[2*fixed[i]+1] = masks[i]
    i += 1
  total = 0 ## i64
  lanes = 0 ## i64
  limit = 1 << WASSAT_CUBE_FREE
  covered = 0
  live = 0 ## i64
  first = 0
  count = 0
  while true
    # Retain a partial pack across block boundaries. Flush it once at
    # the end. Any padding lanes just repeat legal fixed assignments.
    while lanes < 2048
      if first >= count
        return 0 if wassat_stop_load(stop) != 0
        batch = ccall("__w_arr_fetch_add", stop, 2, 64) ## i64
        break if batch >= batches
        count = wassat_cube_screen(code, possible, fixed, output, batch, batch+64, prefixes)
        covered += 64
        first = 0
        next if count == 0
      if live == 0
        live = wassat_cube_split(code, split, fixed, output, prefixes, first, count)
      if live != 0
        before = popcount(live)
        live = wassat_cube_pack(values, fixed, prefixes, first, live, lanes)
        lanes += before - popcount(live)
      first += 8 if live == 0
    break if lanes == 0
    done = wassat_miter32_walk(values, gray, WASSAT_CUBE_FREE, topo, n, offsets, lengths, ctz_tab,
      gates, program, g_off, g_cnt, cl_off, cl_len, lits, output, hit, 0, limit)
    if done != limit || hit[0] != 0
      wassat_stop_cancel(stop)
      return 0
    total += lanes
    break if lanes < 2048
    lanes = 0
  counts[2*slot] = covered + 1
  counts[2*slot+1] = total
  1

-> wassat_cube_refute(cubes, nv, output, masks, gray, topo, n, offsets, lengths, ctz_tab,
                       gates, program, g_off, g_cnt, cl_off, cl_len, lits)
  workers = System.cpu_count
  workers = 16 if workers > 16
  workers = 1 if workers < 1 || wassat_sequential?
  batches = 1 << (WASSAT_CUBE_PREFIX-6)
  # Workers claim disjoint blocks from stop[2]. Only publish coverage
  # after every survivor, including a partial final pack, has been checked.
  stop = i64[3]
  counts = i64[2*workers]
  handles = []
  i = 0
  while i < workers
    slot = i
    handles.push(Thread.new ->
      wassat_cube_worker(cubes, nv, output, masks, gray, topo, n, offsets, lengths, ctz_tab,
        gates, program, g_off, g_cnt, cl_off, cl_len, lits, stop, counts, slot, batches))
    i += 1
  handles.each -> (worker) worker.join
  total = 0
  covered = 0
  i = 0
  while i < workers
    if counts[2*i] == 0
      wassat_prof_note("circuit.cubes complete=0") if env("WASSAT_PROFILE") == "1"
      return false
    covered += counts[2*i] - 1
    total += counts[2*i+1]
    i += 1
  return false unless covered == batches && wassat_stop_load(stop) == 0
  if env("WASSAT_PROFILE") == "1"
    wassat_prof_note("circuit.cubes prefixes=[covered*64] survivors=[total] exact_assignments=[total << WASSAT_CUBE_FREE] complete=1")
  true

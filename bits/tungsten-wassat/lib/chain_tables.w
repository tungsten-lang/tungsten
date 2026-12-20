# Resolving (a b x), (-x c y), (-y d e) yields (a b c d e).
# Each such chain excludes a valuation of its outer literals. When
# only one valuation survives for a tuple, every bit of it is forced.
# Internal variables may be shared by any number of chains.
use bounded_query
use block_csp

# Keep a small working set of ordered tuples. Eviction or an unfamiliar
# layout can lose deductions but cannot mix two different truth tables.
-> wassat_chain_table_record(row, width, keys, allowed, pins, work) (i32[] i64 i32[] i64[] i8[] i64[]) bool
  slot = 0 ## i64
  while slot < allowed.size
    if keys[7*slot] == width
      j = 0 ## i64
      while j < width && keys[7*slot+1+j] == row[j].abs
        j += 1
      break if j == width
    slot += 1
  if slot == allowed.size
    slot = work[2] % allowed.size
    work[2] += 1
    keys[7*slot] = width
    j = 0
    while j < width
      keys[7*slot+1+j] = row[j].abs
      j += 1
    allowed[slot] = width == 6 ? -1 : (1 << (1 << width))-1
  code = 0 ## i64
  j = 0
  while j < width
    code |= 1 << j if row[j] < 0
    j += 1
  old = allowed[slot] ## i64
  mask = old & (-1 ^ (1 << code)) ## i64
  return true if old == mask
  allowed[slot] = mask
  return false if mask == 0
  return true if (mask & (mask-1)) != 0
  value = wassat_block_ctz64(mask) ## i64
  j = 0
  while j < width
    v = row[j].abs ## i64
    bit = (value & (1 << j)) == 0 ? -1 : 1 ## i64
    return false if pins[v] == -bit
    work[1] += 1 if pins[v] == 0
    pins[v] = bit
    j += 1
  true

# Only consume a prefix of adjacent linked triples. The unconsumed
# suffix is a relaxation under the necessary assignments above.
-> wassat_chain_table_prefix(lits, offs, lens, nc, pins, work, deadline, trace) (i64[] i64[] i64[] i64 i8[] i64[] i64 i32[]) i64
  row = i32[6]
  keys = i32[7*16]
  allowed = i64[16]
  ci = 0 ## i64
  while ci+1 < nc && lens[ci] == 3
    return -2 if (work[0] & 4095) == 0 && clock_ms() >= deadline
    p = offs[ci] ## i64
    row[0] = lits[p]
    row[1] = lits[p+1]
    link = lits[p+2] ## i64
    width = 2 ## i64
    while width < 5 && ci+1 < nc && lens[ci+1] == 3 && lits[offs[ci+1]] == -link
      ci += 1
      p = offs[ci]
      row[width] = lits[p+1]
      width += 1
      link = lits[p+2]
    break if width == 2
    row[width] = link
    work[0] += 1
    before = work[1]
    ok = wassat_chain_table_record(row,width+1,keys,allowed,pins,work)
    # Only the tuple that forced a new pin (or closed the search)
    # needs to be split in the proof. Each record costs at most 7 words.
    if trace.size > 0 && (!ok || work[1] > before)
      p = trace[0]+1
      trace[p] = width+1
      j = 0
      while j <= width
        trace[p+1+j] = row[j].abs
        j += 1
      trace[0] = p+width+1
    return -1 unless ok
    ci += 1
  ci

-> wassat_chain_table_suffix(owner, f, ci, pins, deadline, work)
  n = f["nvars"]; nc = f["flat_ncl"]
  lits = f["flat_lits"]; offs = f["flat_offs"]; lens = f["flat_lens"]
  return false if nc-ci > 250000 || ci == nc
  ids = i32[n+1]
  count = 0
  clauses = wassat_query_box(owner)
  while ci < nc
    return false if (ci & 4095) == 0 && clock_ms() >= deadline
    row = wassat_query_box(owner)
    p = offs[ci]
    stop = p+lens[ci]
    ci += 1
    satisfied = false
    while p < stop
      x = lits[p]
      p += 1
      v = x.abs
      if pins[v] != 0
        if (pins[v] > 0) == (x > 0)
          satisfied = true
          break
      else
        if ids[v] == 0
          count += 1
          ids[v] = count
        row.push(x > 0 ? ids[v] : -ids[v])
    next if satisfied
    return true if row.empty?
    clauses.push(row)
  work[3] = clauses.size
  wassat_bounded_refutation(owner,count,clauses,deadline,1000000)

-> wassat_chain_table_refute(f, deadline, work, proof = nil)
  n = f["nvars"]; nc = f["flat_ncl"]
  return false if n < 4 || n > 4000000 || work.size < 4 || f["flat_lits_bits"] == 32 || clock_ms() >= deadline
  pins = i8[n+1]
  trace = i32[proof == nil ? 0 : 7*(n+1)+1]
  ci = wassat_chain_table_prefix(f["flat_lits"],f["flat_offs"],f["flat_lens"],nc,pins,work,deadline,trace)
  return proof.derive(f,ci,pins,trace,deadline) if proof != nil
  return true if ci == -1
  return false if ci < 0 || work[1] == 0 || clock_ms() >= deadline
  owner = wassat_query_storage()
  begin
    wassat_chain_table_suffix(owner,f,ci,pins,deadline,work)
  ensure
    z = wassat_query_destroy(owner)

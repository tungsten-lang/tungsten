# SAT proposals for reduced SHA-1 circuits with a free input block.
# Instead of guessing message words, choose the running state A[t].
# Subtraction recovers one word per round. Only the message expansion
# equations after the first 16 rounds remain. Work on their bit columns
# in parallel and check the resulting proposal against the entire CNF.
use model_proposal
use solver
use xorshift

# The encoding stores expanded words before their one-bit rotation.
# Check all 16 forbidden (odd parity) assignments of each five-bit XOR.
# Clause and literal order are immaterial. Read the initial state,
# additive constants and masked output from units, in little-endian order.
-> wassat_column_index(lits, offs, lens, nc, rounds, data, fixed) (i64[] i64[] i64[] i64 i64 i64[] i64[]) bool
  parity = i64[32*rounds]
  ci = 0 ## i64
  while ci < nc
    start = offs[ci] ## i64
    if lens[ci] == 1
      lit = lits[start] ## i64
      v = (lit < 0 ? -lit : lit)-1 ## i64
      word = v / 32 ## i64
      return false if word < rounds || word >= data.size
      bit = 1<<(v%32) ## i64
      return false if (fixed[word] & bit) != 0 && ((data[word] & bit) != 0) != (lit > 0)
      fixed[word] |= bit
      data[word] |= bit if lit > 0
    elsif lens[ci] == 5
      top = 0 ## i64
      j = start ## i64
      while j < start+5
        lit = lits[j]
        v = (lit < 0 ? -lit : lit)-1
        top = v if v > top
        j += 1
      if top >= 512 && top < 32*rounds
        seen = 0 ## i64
        signs = 0 ## i64
        j = start
        while j < start+5
          lit = lits[j]
          v = (lit < 0 ? -lit : lit)-1
          diff = top / 32-v / 32 ## i64
          slot = 0 ## i64
          if diff == 0
            slot = 1
          elsif diff == 3
            slot = 2
          elsif diff == 8
            slot = 4
          elsif diff == 14
            slot = 8
          elsif diff == 16
            slot = 16
          shift = diff > 0 && v >= 512 ? 1 : 0 ## i64
          return false if slot == 0 || (v+shift)%32 != top%32
          seen |= slot
          signs |= slot if lit < 0
          j += 1
        return false if seen != 31 || popcount(signs)%2 != 1
        parity[top] |= 1<<(signs & 15)
    ci += 1
  i = 512 ## i64
  while i < 32*rounds
    return false unless parity[i] == 65535
    i += 1
  i = 0
  while i < 5
    return false unless fixed[rounds+i] == 4294967295
    i += 1
  constants = 2*rounds+10 ## i64
  fixed[constants] == 4294967295 && (rounds <= 20 || fixed[constants+1] == 4294967295)

-> wassat_column_ror2(x) (i64) i64
  (x >> 2) | ((x & 3)<<30)

# A[t] lives at a[t+4] to allow the four preceding state words.
# Undo everything except the rotation of A[t].
-> wassat_column_sum(a, data, rounds, t) (i64[] i64[] i64 i64) i64
  b = a[t+3] ## i64
  c = wassat_column_ror2(a[t+2]) ## i64
  d = wassat_column_ror2(a[t+1]) ## i64
  f = t < 20 ? (d ^ (b & (c ^ d))) : (b ^ c ^ d) ## i64
  a[t+5]-wassat_column_ror2(a[t])-data[2*rounds+10+t / 20]-f

-> wassat_column_word(a, data, rounds, t) (i64[] i64[] i64 i64) i64
  x = a[t+4] ## i64
  (wassat_column_sum(a,data,rounds,t)-((x<<5) | (x>>27))) & 4294967295

-> wassat_column_residual(a, data, rounds, t) (i64[] i64[] i64 i64) i64
  x = (
    wassat_column_word(a,data,rounds,t-3) ^ wassat_column_word(a,data,rounds,t-8) ^
    wassat_column_word(a,data,rounds,t-14) ^ wassat_column_word(a,data,rounds,t-16)
  )
  wassat_column_word(a,data,rounds,t) ^ (((x<<1) | (x>>31)) & 4294967295)

-> wassat_column_errors(a, data, rounds, p) (i64[] i64[] i64 i64) i64
  code = 0 ## i64
  t = 16 ## i64
  while t < rounds
    code |= ((wassat_column_residual(a,data,rounds,t)>>p) & 1)<<(t-16)
    t += 1
  code

# In column p of round t, the rotated A[t-4] contributes bit p+2
# with coefficient one. Later rounds use only newer states in this
# column. Solve in descending order so every pivot is final.
-> wassat_column_fill(a, data, rounds, p) (i64[] i64[] i64 i64)
  t = rounds-1 ## i64
  while t >= 16
    a[t] ^= 1<<(p+2) if (wassat_column_residual(a,data,rounds,t) & (1<<p)) != 0
    t -= 1

# The highest five bits of A[t] rotate back into the lowest five
# positions. Make those five bits of the partial sum all ones so
# subtracting the rotation cannot borrow into column five. This lets
# us solve the middle columns before either end.
-> wassat_column_start(a, data, fixed, rounds, rng) (i64[] i64[] i64[] i64 i64[]) bool
  i = 0 ## i64
  while i < 5
    x = data[rounds+i] ## i64
    y = rounds+5+i ## i64
    result = data[y] | (wassat_xorshift32(rng) & (4294967295 ^ fixed[y])) ## i64
    last = (result-x) & 4294967295 ## i64
    a[4-i] = i < 2 ? x : ((x<<2) | (x>>30)) & 4294967295
    a[rounds+4-i] = i < 2 ? last : ((last<<2) | (last>>30)) & 4294967295
    i += 1
  t = 1 ## i64
  while t <= rounds-5
    a[t+4] = wassat_xorshift32(rng) & 134217727
    t += 1
  t = 1
  while t < rounds-5
    low = (a[t+5]-wassat_column_sum(a,data,rounds,t)-1) & 31 ## i64
    a[t+5] = (a[t+5] & -32) | low
    t += 1
  return false if (wassat_column_sum(a,data,rounds,t) & 31) != 31
  p = 6 ## i64
  while p <= 25
    wassat_column_fill(a,data,rounds,p)
    p += 1
  true

# XOR the taps by round. A bit i in 'change' toggles word i.
-> wassat_column_taps(change) (i64) i64
  (change ^ (change>>2) ^ (change>>8) ^ (change>>13)) & 127

# Couple the high column p=25+k to the low column k+1. There are
# eleven free bits A[1..11] at position p+2. Their direct effect on
# the low checks comes from rotation by five. On the high checks they
# affect the oldest argument and the selected arm of the choice gate.
# All selector bits in column p are already known.
#
# For k<4, filling the next high column also changes A[16..18], whose
# rotations enter the first three low checks. In the last three rounds
# the choice gate has become XOR. Back substitution maps the changes
# (x,y,z) in checks 4..6 to (x^y,y^z,z). At k=4 there is no new pivot
# and column 30 must match directly. Finally test columns 31 and zero.
-> wassat_column_join(a, data, rounds, buckets, m, k) (i64[] i64[] i64 i32[] i64[] i64) bool
  if (m[1] & 255) == 0 && clock_ms() >= m[0]
    m[2] = 1
    return false
  m[1] += 1
  bit = 1<<(27+k) ## i64
  j = 1 ## i64
  while j <= 11
    a[4+j] &= 4294967295 ^ bit
    j += 1
  if k < 4
    wassat_column_fill(a,data,rounds,26+k)
  low = wassat_column_errors(a,data,rounds,k+1) ## i64
  high = k == 4 ? wassat_column_errors(a,data,rounds,30) : 0 ## i64
  sel = 0 ## i64
  j = 1
  while j < 16
    sel |= ((a[j+3]>>(25+k)) & 1)<<j
    j += 1
  mask = (1<<(rounds-16))-1 ## i64
  keep = k == 4 ? mask : (mask & 120) ## i64
  prev = 0 ## i64
  code = low & keep ## i64
  while code < 128
    if (code & keep) == (low & keep)
      j = code*16
      while j < (code+1)*16
        pattern = buckets[j] ## i64
        diff = ((pattern<<4) ^ ((pattern<<2) & sel) ^ ((pattern<<3) & (65535 ^ sel))) & 65535 ## i64
        delta = wassat_column_taps(diff) & mask ## i64
        if k == 4 ? high == delta : (low ^ (code & mask)) == ((delta>>4) ^ (delta>>5))
          changed = prev ^ pattern ## i64
          while changed != 0
            a[4+ctz(changed)] ^= bit
            changed &= changed-1
          prev = pattern
          if k == 4
            if wassat_column_errors(a,data,rounds,31) == 0 && wassat_column_errors(a,data,rounds,0) == 0
              return true
          else
            wassat_column_fill(a,data,rounds,26+k)
            return true if wassat_column_join(a,data,rounds,buckets,m,k+1)
            return false if m[2] != 0
        j += 1
    code += 1
  false

-> wassat_column_solve(a, data, fixed, rounds, m) (i64[] i64[] i64[] i64 i64[]) bool
  # The seven low checks have rank seven on the eleven free bits.
  # Group all 2048 settings into 128 buckets with 16 choices apiece.
  counts = i32[128]
  buckets = i32[2048]
  x = 0 ## i64
  while x < 4096
    code = wassat_column_taps(x) ## i64
    buckets[16*code+counts[code]] = x
    counts[code] += 1
    x += 2
  rng = i64[1]
  rng[0] = 1
  while m[3] < 2048 && clock_ms() < m[0]
    m[3] += 1
    if wassat_column_start(a,data,fixed,rounds,rng)
      if wassat_column_join(a,data,rounds,buckets,m,0)
        t = 16 ## i64
        while t < rounds
          return false if wassat_column_residual(a,data,rounds,t) != 0
          t += 1
        return true
      return false if m[2] != 0
  false

-> wassat_column_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  # Per round, one message word, one state word, the Boolean function
  # and two carry words. Five each for initial, final and feed-forward
  # carry words plus four additive constants.
  return nil if nv%32 != 0 || (nv / 32-19)%5 != 0 || formula["flat_lits_bits"] == 32
  rounds = (nv / 32-19) / 5
  return nil if rounds < 17 || rounds > 23 || nc < (rounds-16)*512 || nc > 500000
  data = i64[2*rounds+14]
  fixed = i64[2*rounds+14]
  return nil unless wassat_column_index(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],
    nc,rounds,data,fixed)
  a = i64[rounds+5]
  m = i64[4]
  m[0] = deadline
  return nil unless wassat_column_solve(a,data,fixed,rounds,m)
  values = i8[nv+1]
  t = 0
  while t < rounds
    word = wassat_column_word(a,data,rounds,t)
    j = 0
    while j < 32
      values[32*t+j+1] = (word & (1<<(t < 16 ? j : (j+1)%32))) == 0 ? -1 : 1
      values[32*(rounds+10+t)+j+1] = (a[t+5] & (1<<j)) == 0 ? -1 : 1
      j += 1
    t += 1
  model = wassat_proposal_complete(formula,values,deadline,128)
  return nil if model == nil
  return nil unless wassat_model_satisfies?(formula,model)
  {"lane": "word_columns", "model": model, "meta": [rounds,m[1]]}

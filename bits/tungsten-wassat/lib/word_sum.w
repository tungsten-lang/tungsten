# SAT proposals for modular equalities over seven-bit characters.
# The encoding is in gate order, with exclusions on individual characters.
# A batch of single-character perturbations measures the effect of each
# input on the equality word. A meet-in-the-middle search tries the linear
# approximation. Nonlinear gates and additional constraints are harmless
# because the resulting assignments must pass the original CNF.

# Read disjoint character supports into little-endian order. Index the
# positive clauses defining each gate. Two binary implications alongside
# an XOR, or a unit on an XOR, suggest one bit of the final comparison.
-> wassat_word_index(lits, offs, lens, nv, nc, chars, inputs, units, heads, links, lhs, rhs) (i64[] i64[] i64[] i64 i64 i32[] i32[] i8[] i32[] i32[] i32[] i32[]) i64
  binary = i32[nv+1]
  triples = i32[nv+1]
  low = i32[nv+1]
  high = i32[nv+1]
  ci = 0 ## i64
  while ci < nc
    n = lens[ci] ## i64
    start = offs[ci] ## i64
    if n == 7 || n <= 4
      first = nv+1 ## i64
      last = 0 ## i64
      j = start
      while j < start+n
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        first = v if v < first
        last = x if v > last && v > -last
        j += 1
      v = last < 0 ? -last : last
      if n == 7
        j = start
        while j < start+n
          u = lits[j] ## i64
          u = -u if u < 0
          return 0 if inputs[u] != 0 && inputs[u] != first
          inputs[u] = first
          j += 1
      elsif n == 1
        units[v] = last > 0 ? 1 : -1
      else
        if n == 2
          binary[v] += 1
          other = lits[start]+lits[start+1]-last ## i64
          if last < 0
            low[v] = other
          else
            high[v] = other
        triples[v] += 1 if n == 3
        if last > 0
          links[ci] = heads[v]
          heads[v] = ci+1
    ci += 1
  groups = 0 ## i64
  bits = 0 ## i64
  v = 1 ## i64
  while v <= nv
    if inputs[v] == v
      return 0 if groups >= 60
      found = 0 ## i64
      u = v
      while u <= nv
        if inputs[u] == v
          return 0 if found >= 7 || units[u] != 0
          chars[groups*7+found] = u
          found += 1
        u += 1
      return 0 if found != 7
      groups += 1
    if triples[v] == 4 && (binary[v] == 2 || units[v] != 0)
      return 0 if bits >= 32 || inputs[v] != 0
      if binary[v] == 2
        return 0 if low[v] == 0 || low[v] != -high[v]
        rhs[bits] = low[v]
      else
        return 0 unless units[v] == -1
        units[v] = 0
      lhs[bits] = v
      bits += 1
    v += 1
  return 0 if bits != 32 || groups < 7
  i = 0 ## i64
  while i < 7
    return 0 unless rhs[i] == chars[i]
    i += 1
  groups

# Pack one complete evaluation per bit. For a positive occurrence of
# the output, falsifying the other literals forces that output high.
# Omit comparison implications while evaluating the XOR itself.
-> wassat_word_eval(lits, offs, lens, nv, inputs, units, heads, links, lhs, values) (i64[] i64[] i64[] i64 i32[] i8[] i32[] i32[] i32[] i64[]) i64
  v = 1 ## i64
  bit = 0 ## i64
  while v <= nv
    compare = bit < 32 && lhs[bit] == v
    bit += 1 if compare
    if units[v] != 0
      values[v] = units[v] > 0 ? -1 : 0
    elsif inputs[v] == 0
      result = 0 ## i64
      next_row = heads[v] ## i64
      while next_row != 0
        ci = next_row-1
        next_row = links[ci]
        next if compare && lens[ci] == 2
        mask = -1 ## i64
        j = offs[ci] ## i64
        while j < offs[ci]+lens[ci]
          x = lits[j] ## i64
          if x < 0
            mask &= values[-x]
          elsif x != v
            mask &= values[x] ^ -1
          j += 1
        result |= mask
      values[v] = result
    v += 1
  0

-> wassat_word_set(values, chars, group, code, mask) (i64[] i32[] i64 i64 i64) i64
  j = 0 ## i64
  while j < 7
    v = chars[7*group+j] ## i64
    values[v] &= mask ^ -1
    values[v] |= mask if (code & (1 << j)) != 0
    j += 1
  0

# Probe one increment from a common printable character. The first
# character is the low seven bits of the requested word and stays zero
# until the other inputs have been chosen.
-> wassat_word_effects(values, lhs, rhs, effects) (i64[] i32[] i32[] i64[]) i64
  i = 0 ## i64
  while i < effects.size
    word = 0 ## i64
    j = 0 ## i64
    while j < 32
      v = rhs[j] ## i64
      other = v < 0 ? values[-v] ^ -1 : values[v] ## i64
      word |= ((values[lhs[j]] ^ other) >> i & 1) << j
      j += 1
    effects[i] = i == 0 ? word : word-effects[0]
    i += 1
  0

-> wassat_word_sum3(effects, i, code) (i64[] i64 i64) i64
  effects[i]*(code & 63)+effects[i+1]*((code >> 6) & 63)+effects[i+2]*(code >> 12)

# Each half varies three six-bit offsets. Hash by the upper bits of
# the partial sum. The missing low character can cross one bucket edge.
-> wassat_word_match(effects, start, values, chars, deadline) (i64[] i64 i64[] i32[] i64) i64
  head = i32[524288]
  links = i32[262144]
  sums = i64[262144]
  base = effects[0] ## i64
  j = start ## i64
  while j < start+6
    base -= effects[j]
    j += 1
  code = 0 ## i64
  while code < 262144
    sum = (base+wassat_word_sum3(effects,start,code)) & 4294967295 ## i64
    bucket = (sum >> 7) & 524287 ## i64
    links[code] = head[bucket]
    head[bucket] = code+1
    sums[code] = sum
    code += 1
  count = 0 ## i64
  code = 0
  while code < 262144
    return 0 if (code & 8191) == 0 && clock_ms() >= deadline
    right = wassat_word_sum3(effects,start+3,code) ## i64
    bucket = ((-right) & 4294967295) >> 7 ## i64
    delta = 0 ## i64
    while delta < 2
      item = head[(bucket+delta) & 524287] ## i64
      while item != 0
        left = item-1
        item = links[left]
        low = (sums[left]+right) & 4294967295 ## i64
        if low < 128
          mask = 1 << count ## i64
          wassat_word_set(values,chars,0,low,mask)
          j = 0
          while j < 3
            wassat_word_set(values,chars,start+j,64+((left >> (6*j)) & 63),mask)
            wassat_word_set(values,chars,start+3+j,64+((code >> (6*j)) & 63),mask)
            j += 1
          count += 1
          return count if count == 60
      delta += 1
    code += 1
  count

-> wassat_word_valid(lits, offs, lens, nc, values, valid) (i64[] i64[] i64[] i64 i64[] i64) i64
  ci = 0 ## i64
  while ci < nc && valid != 0
    sat = 0 ## i64
    j = offs[ci] ## i64
    while j < offs[ci]+lens[ci]
      x = lits[j] ## i64
      sat |= x > 0 ? values[x] : values[-x] ^ -1
      j += 1
    valid &= sat
    ci += 1
  valid

-> wassat_word_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 64 || nv > 100000 || nc > 500000 || formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  units = i8[nv+1]
  inputs = i32[nv+1]
  heads = i32[nv+1]
  links = i32[nc]
  chars = i32[7*60]
  lhs = i32[32]
  rhs = i32[32]
  groups = wassat_word_index(lits,offs,lens,nv,nc,chars,inputs,units,heads,links,lhs,rhs)
  return nil if groups == 0 || clock_ms() >= deadline
  values = i64[nv+1]
  effects = i64[groups]
  i = 1
  while i < groups
    wassat_word_set(values,chars,i,65,-1)
    wassat_word_set(values,chars,i,66,1 << i)
    i += 1
  wassat_word_eval(lits,offs,lens,nv,inputs,units,heads,links,lhs,values)
  wassat_word_effects(values,lhs,rhs,effects)
  start = groups-6
  while start >= 1 && clock_ms() < deadline
    i = 1
    while i < groups
      wassat_word_set(values,chars,i,65,-1)
      i += 1
    n = wassat_word_match(effects,start,values,chars,deadline)
    if n > 0
      wassat_word_eval(lits,offs,lens,nv,inputs,units,heads,links,lhs,values)
      valid = wassat_word_valid(lits,offs,lens,nc,values,(1 << n)-1)
      if valid != 0
        model = i64[nv]
        bit = ctz(valid)
        v = 1
        while v <= nv
          model[v-1] = (values[v] & (1 << bit)) != 0 ? v : -v
          v += 1
        return nil unless wassat_model_satisfies?(formula,model)
        return {"lane": "word_sum", "model": model, "meta": [groups,n]}
    start -= 3
  nil

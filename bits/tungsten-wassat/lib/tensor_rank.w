# SAT-only proposals for binary tensor decomposition circuits. The three
# factors of each term feed three-input AND gates. A tree of XORs combines
# one product from each term per output. A lexicographic comparator chain
# orders the terms. Infer these roles from the clauses, then propagate the
# proposed factors and require complete original-clause replay.
use model_proposal
use xorshift

# A product output occurs in one four-literal clause. Factor variables
# occur in several. The remaining variables are XORs or comparator flags.
# Store the phase of each factor so complemented encodings work too.
-> wassat_tensor_roles(lits, offs, lens, nc, occ, phase, dims) (i64[] i64[] i64[] i64 i64[] i64[] i64[]) bool
  cells = 0 ## i64
  gates = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 1
      cells += 1
    elsif lens[ci] == 4
      gates += 1
      j = offs[ci] ## i64
      while j < offs[ci]+4
        x = lits[j] ## i64
        occ[x < 0 ? -x : x] += 1
        j += 1
    ci += 1
  return false if cells < 8 || cells > 216 || gates%cells != 0
  terms = gates / cells ## i64
  return false if terms < 2 || terms > 24
  inputs = 0 ## i64
  ci = 0
  while ci < nc
    if lens[ci] == 4
      count = 0 ## i64
      j = offs[ci]
      while j < offs[ci]+4
        x = lits[j]
        v = x < 0 ? -x : x ## i64
        if occ[v] > 1
          count += 1
          sign = x < 0 ? 1 : -1 ## i64
          inputs += 1 if phase[v] == 0
          return false if phase[v] != 0 && phase[v] != sign
          phase[v] = sign
        j += 1
      return false if count != 3
    ci += 1
  return false if inputs%terms != 0 || inputs < 6*terms || inputs > 18*terms
  dims[0] = terms
  dims[1] = inputs / terms
  dims[2] = cells
  true

# The first bits of adjacent terms have an implication a -> b. Their
# equal-prefix flag s appears in (-a,s). On later bits, (-s,-a,t) and
# (-s,b,t) identify the aligned factor bits and the next prefix flag t.
# Index flags by signed literal to follow the chain in either polarity.
-> wassat_tensor_columns(lits, offs, lens, nc, nv, occ, phase, dims, inputs, col) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i64[] i64[]) bool
  succ = i64[nv+1]
  incoming = i8[nv+1]
  first = i64[nv+1]
  left = i64[2*nv+1]
  right = i64[2*nv+1]
  link = i64[2*nv+1]
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2 || lens[ci] == 3
      a = 0 ## i64
      b = 0 ## i64
      s = 0 ## i64
      t = 0 ## i64
      j = offs[ci] ## i64
      while j < offs[ci]+lens[ci]
        x = lits[j] ## i64
        v = x < 0 ? -x : x ## i64
        if phase[v] != 0
          if x*phase[v] < 0
            a = v
          else
            b = v
        elsif occ[v] == 0
          t = s
          s = x
        j += 1
      if lens[ci] == 2 && a > 0
        if b > 0
          succ[a] = b
          incoming[b] = 1
        elsif s != 0
          first[a] = s
      elsif s != 0 && t != 0 && (a != 0 || b != 0)
        link[nv-s] = t
        link[nv-t] = s
        if a != 0
          left[nv-s] = a
          left[nv-t] = a
        else
          right[nv-s] = b
          right[nv-t] = b
    ci += 1
  start = 1 ## i64
  while start <= nv && (succ[start] == 0 || incoming[start] != 0)
    start += 1
  return false if start > nv
  bits = dims[1] ## i64
  i = 0 ## i64
  while i+1 < dims[0]
    a = start
    b = succ[a]
    s = first[a]
    start = b
    j = 0
    while j < bits
      return false if a == 0 || b == 0 || col[b] != 0 || a == b
      if i == 0
        return false if col[a] != 0
        inputs[j] = a
        col[a] = j+1
      elsif inputs[i*bits+j] != a
        return false
      inputs[(i+1)*bits+j] = b
      col[b] = j+1
      a = left[nv+s]
      b = right[nv+s]
      s = link[nv+s]
      j += 1
    i += 1
  true

# XOR all equations in each output tree. Internal bits cancel. Each
# three-variable XOR has four clauses, all with the same sign parity.
# Only the first clause joins components and contributes its constant.
-> wassat_tensor_slices(lits, offs, lens, nc, nv, col, dims, slices) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[]) bool
  parent = i64[nv+1]
  parity = i64[nv+1]
  v = 1 ## i64
  while v <= nv
    parent[v] = v
    v += 1
  coord = i64[nv+1]
  roots = i64[nv+1]
  tuple = i64[3]
  bits = dims[1] ## i64
  stride = bits+1 ## i64
  ci = 0 ## i64
  while ci < nc
    off = offs[ci] ## i64
    if lens[ci] == 1
      x = lits[off] ## i64
      parity[x] ^= 1 if x > 0
    elsif lens[ci] == 3
      value = 1 ## i64
      j = 0 ## i64
      while j < 3
        x = lits[off+j]
        v = x < 0 ? -x : x
        break if col[v] != 0
        value ^= 1 if x < 0
        tuple[j] = wassat_proposal_root(parent,v)
        j += 1
      if j == 3
        a = tuple[0] ## i64
        b = tuple[1] ## i64
        c = tuple[2] ## i64
        if a != b || b != c
          return false if a == b || b == c || a == c
          parent[b] = a
          parent[c] = a
          parity[a] ^= value
    elsif lens[ci] == 4
      count = 0 ## i64
      output = 0 ## i64
      j = 0
      while j < 4
        x = lits[off+j]
        v = x < 0 ? -x : x
        if col[v] == 0
          output = v
          parity[v] ^= 1 if x < 0
        else
          return false if count == 3
          k = count ## i64
          while k > 0 && tuple[k-1] > col[v]
            tuple[k] = tuple[k-1]
            k -= 1
          tuple[k] = col[v]
          count += 1
        j += 1
      return false if count != 3 || output == 0
      dims[3] = tuple[0] if dims[3] < tuple[0]
      dims[4] = tuple[1] if dims[4] < tuple[1]
      coord[output] = (tuple[0]*stride+tuple[1])*stride+tuple[2]
    ci += 1
  dims[5] = bits-dims[4]
  dims[4] -= dims[3]
  j = 3
  while j <= 5
    return false if dims[j] < 2 || dims[j] > 6
    j += 1
  return false if dims[3]*dims[4]*dims[5] != dims[2]
  # Group products by the output they feed and check the rectangular grid.
  v = 1
  while v <= nv
    a = wassat_proposal_root(parent,v)
    parity[a] ^= parity[v] if a != v
    if coord[v] != 0
      return false if roots[a] != 0 && roots[a] != coord[v]
      roots[a] = coord[v]
    v += 1
  seen = i64[dims[3]]
  cells = 0 ## i64
  v = 1
  while v <= nv
    if roots[v] != 0
      x = roots[v]
      i = x / (stride*stride) - 1 ## i64
      j = (x / stride)%stride - dims[3] - 1
      k = x%stride - dims[3] - dims[4] - 1
      return false if i < 0 || i >= dims[3] || j < 0 || j >= dims[4] || k < 0 || k >= dims[5]
      bit = 1 << (j*dims[5]+k) ## i64
      return false if (seen[i] & bit) != 0
      seen[i] |= bit
      slices[i] |= bit if parity[v] != 0
      cells += 1
    v += 1
  cells == dims[2]

# Each slice is a packed b by c matrix over GF(2). Eliminate one low
# pivot per row. Scratch is reused across all the rank-one trials.
-> wassat_tensor_rank(matrix, c, pivots) (i64 i64 i64[]) i64
  i = 0 ## i64
  while i < c
    pivots[i] = 0
    i += 1
  rank = 0 ## i64
  while matrix != 0
    row = matrix & ((1<<c)-1) ## i64
    matrix >>= c
    while row != 0
      j = cttz(row) ## i64
      if pivots[j] == 0
        rank += 1
        pivots[j] = row
        break
      row ^= pivots[j]
  rank

# Pick independent linear combinations in order of increasing matrix
# rank. inverse[mask] expresses the original slice combination in this
# basis, so shared rank-one corrections can be mapped back afterwards.
-> wassat_tensor_basis(dims, sums, ranks, rows, inverse, rng) (i64[] i64[] i64[] i64[] i64[] i64[]) i64
  n = 1 << dims[3] ## i64
  mask = 1 ## i64
  while mask < n
    inverse[mask] = -1
    mask += 1
  i = 0 ## i64
  while i < dims[3]
    low = 100 ## i64
    ties = 0 ## i64
    chosen = 0 ## i64
    mask = 1
    while mask < n
      if inverse[mask] < 0
        if ranks[mask] < low
          ties = 0
          low = ranks[mask]
        if ranks[mask] == low
          ties += 1
          chosen = mask if wassat_xorshift32(rng)%ties == 0
      mask += 1
    rows[i] = sums[chosen]
    mask = 0
    while mask < n
      if inverse[mask] >= 0 && inverse[mask] < (1<<i)
        inverse[mask^chosen] = inverse[mask] | (1<<i)
      mask += 1
    i += 1
  0

# Subtract the same outer product from every basis slice where it
# reduces rank. Favor products that reduce the most slices at once.
# The three vectors, in comparator order, form one factor word.
-> wassat_tensor_trial(dims, rows, inverse, words, rng, deadline) (i64[] i64[] i64[] i64[] i64[] i64) bool
  a = dims[3] ## i64
  b = dims[4] ## i64
  c = dims[5] ## i64
  pivots = i64[c]
  ranks = i64[a]
  terms = 0 ## i64
  while true
    active = 0 ## i64
    i = 0 ## i64
    while i < a
      ranks[i] = wassat_tensor_rank(rows[i],c,pivots)
      active += 1 if ranks[i] > 0
      i += 1
    break if active == 0
    return false if terms >= dims[0] || clock_ms() >= deadline
    best = 0 ## i64
    ties = 0 ## i64
    support = 0 ## i64
    product = 0 ## i64
    factors = 0 ## i64
    u = 1 ## i64
    while u < (1<<b)
      # One set bit in each selected row. Multiplication by v copies
      # the column pattern to those rows without any overlapping bits.
      mask = 0 ## i64
      j = 0 ## i64
      while j < b
        mask |= 1 << (j*c) if (u & (1<<j)) != 0
        j += 1
      v = 1 ## i64
      while v < (1<<c)
        matrix = mask*v ## i64
        hit = 0 ## i64
        i = 0
        while i < a
          if ranks[i] > 0 && wassat_tensor_rank(rows[i]^matrix,c,pivots) < ranks[i]
            hit |= 1<<i
          i += 1
        gain = popcount(hit) ## i64
        if gain > best
          best = gain
          ties = 0
        if gain == best && gain > 0
          ties += 1
          if wassat_xorshift32(rng)%ties == 0
            support = hit
            product = matrix
            factors = (u << a) | (v << (a+b))
        v += 1
      u += 1
    return false if best == 0
    i = 0
    while i < a
      rows[i] ^= product if (support & (1<<i)) != 0
      factors |= (popcount(inverse[1<<i] & support) & 1) << i
      i += 1
    word = 0 ## i64
    i = 0
    while i < dims[1]
      word = (word<<1) | ((factors>>i)&1)
      i += 1
    words[terms] = word
    terms += 1
  dims[6] = terms
  while terms < dims[0]
    words[terms] = 0
    terms += 1
  i = 1
  while i < terms
    word = words[i]
    j = i
    while j > 0 && words[j-1] > word
      words[j] = words[j-1]
      j -= 1
    words[j] = word
    i += 1
  true

-> wassat_tensor_model(formula, deadline)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < 1 || nv > 32768 || nc < 1 || nc > 100000 || clock_ms() >= deadline
  return nil if formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"]
  offs = formula["flat_offs"]
  lens = formula["flat_lens"]
  dims = i64[8]
  occ = i64[nv+1]
  phase = i64[nv+1]
  return nil unless wassat_tensor_roles(lits,offs,lens,nc,occ,phase,dims)
  inputs = i64[dims[0]*dims[1]]
  col = i64[nv+1]
  return nil unless wassat_tensor_columns(lits,offs,lens,nc,nv,occ,phase,dims,inputs,col)
  slices = i64[6]
  return nil unless wassat_tensor_slices(lits,offs,lens,nc,nv,col,dims,slices)
  size = 1 << dims[3]
  sums = i64[size]
  ranks = i64[size]
  pivots = i64[dims[5]]
  mask = 1
  while mask < size
    sums[mask] = sums[mask & (mask-1)] ^ slices[cttz(mask)]
    ranks[mask] = wassat_tensor_rank(sums[mask],dims[5],pivots)
    mask += 1
  rows = i64[dims[3]]
  inverse = i64[size]
  words = i64[dims[0]]
  rng = i64[1]
  rng[0] = 1
  while dims[7] < 64 && clock_ms() < deadline
    dims[7] += 1
    wassat_tensor_basis(dims,sums,ranks,rows,inverse,rng)
    if wassat_tensor_trial(dims,rows,inverse,words,rng,deadline)
      values = i8[nv+1]
      i = 0
      while i < inputs.size
        v = inputs[i]
        bit = (words[i / dims[1]] >> (dims[1]-1-i%dims[1])) & 1
        values[v] = bit == 1 ? phase[v] : -phase[v]
        i += 1
      model = wassat_proposal_complete(formula,values,deadline)
      if model != nil
        return {"lane": "tensor_rank", "model": model, "meta": dims}
  nil

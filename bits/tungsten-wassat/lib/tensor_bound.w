# A sum of t three-factor products over GF(2) has matrix rank at
# most t whichever factor becomes the column index. Read grouped
# product and parity equations directly. The SAT proposal decoder
# makes weaker assumptions and cannot license this contradiction.

WASSAT_TENSOR_MAX_VARS = 4000000

# The compact parser supplies a final offset instead of a length array.
-> wassat_tensor_width(offs, lens, ci)
  lens.size == 0 ? offs[ci+1]-offs[ci] : lens[ci]

# Each block of four clauses must imply exactly one parity equation
# on three distinct wires. Bit i of forbidden excludes assignment i.
-> wassat_tensor_parity(lits,offs,lens,ci)
  return -1 if wassat_tensor_width(offs,lens,ci) != 3
  base = offs[ci] ## i64
  a = lits[base].abs ## i64
  b = lits[base+1].abs ## i64
  c = lits[base+2].abs ## i64
  return -1 if a == b || b == c || a == c
  forbidden = 0 ## i64
  stop = ci+4 ## i64
  while ci < stop
    return -1 if wassat_tensor_width(offs,lens,ci) != 3
    seen = 0 ## i64
    row = 0 ## i64
    j = offs[ci] ## i64
    while j < offs[ci]+3
      x = lits[j] ## i64
      v = x.abs ## i64
      bit = (v == a ? 1 : (v == b ? 2 : (v == c ? 4 : 0))) ## i64
      seen |= bit
      row |= bit if x < 0
      j += 1
    return -1 if seen != 7
    forbidden |= 1 << row
    ci += 1
  return 1 if forbidden == 105
  return 0 if forbidden == 150
  -1

# Check both implications of every product. Sum the XOR equations
# and the product outputs mod 2. All wires must cancel, leaving just
# the required parity of the products of the three signed factors.
-> wassat_tensor_equations(lits,offs,lens,nv,nc,terms,factors,bits)
  odd = i8[nv+1]
  ci = 0 ## i64
  cell = 0 ## i64
  while ci < nc
    active = 0 ## i64
    value = 0 ## i64
    term = 0 ## i64
    while term < terms
      return false if wassat_tensor_width(offs,lens,ci+3) != 4
      return false if wassat_tensor_width(offs,lens,ci) != 2
      output = -lits[offs[ci]] ## i64
      return false if output == 0 || output.abs > nv
      base = offs[ci+3] ## i64
      return false unless lits[base] == output
      j = 0 ## i64
      while j < 3
        return false if j > 0 && wassat_tensor_width(offs,lens,ci+j) != 2
        off = offs[ci+j] ## i64
        x = lits[off+1] ## i64
        return false if lits[off] != -output || x == 0 || x.abs > nv || lits[base+j+1] != -x
        factors[(cell*3+j)*terms+term] = x
        j += 1
      v = output.abs ## i64
      value ^= 1 if output < 0
      odd[v] ^= 1
      active += 2*odd[v]-1
      ci += 4
      term += 1
    j = 0
    while j < terms-2
      parity = wassat_tensor_parity(lits,offs,lens,ci)
      return false if parity < 0
      value ^= parity
      k = 0 ## i64
      while k < 3
        v = lits[offs[ci]+k].abs
        return false if v == 0 || v > nv
        odd[v] ^= 1
        active += 2*odd[v]-1
        k += 1
      ci += 4
      j += 1
    return false if active != 0
    bits[cell] = value
    cell += 1
  true

# An axis label is the whole ordered vector of factor literals, one
# per term. Equal labels must therefore take the same Boolean values
# under any assignment, even if wires were renamed or shared.
-> wassat_tensor_axes(factors,terms,cells,labels,dims) (i32[] i64 i64 i32[] i64[]) bool
  # Only the axis used for columns has to fit in a machine word.
  # The two row indices can have more distinct labels.
  limit = 256 ## i64
  reps = i32[3*limit]
  i = 0 ## i64
  while i < 3*cells
    d = i%3 ## i64
    j = 0 ## i64
    while j < dims[d]
      base = reps[d*limit+j] ## i64
      k = 0 ## i64
      while k < terms && factors[base+k] == factors[terms*i+k]
        k += 1
      break if k == terms
      j += 1
    if j == dims[d]
      return false if j >= limit
      reps[d*limit+j] = terms*i
      dims[d] += 1
    labels[i] = j
    i += 1
  dims[0]*dims[1]*dims[2] == cells

-> wassat_tensor_flat_rank(bits,labels,dims,d) (i8[] i32[] i64[] i64) i64
  return 0 if dims[d] > 60
  a = (d+1)%3 ## i64
  b = (d+2)%3 ## i64
  rows = i64[dims[a]*dims[b]]
  seen = i64[rows.size]
  i = 0 ## i64
  while i < bits.size
    r = labels[3*i+a]*dims[b]+labels[3*i+b] ## i64
    bit = 1 << labels[3*i+d] ## i64
    return 0 if (seen[r] & bit) != 0
    seen[r] |= bit
    rows[r] |= bit if bits[i] != 0
    i += 1
  pivots = i64[dims[d]]
  rank = 0 ## i64
  i = 0
  while i < rows.size
    return 0 if seen[i] != (1 << dims[d])-1
    row = rows[i] ## i64
    while row != 0
      j = cttz(row) ## i64
      if pivots[j] == 0
        pivots[j] = row
        rank += 1
        break
      row ^= pivots[j]
    i += 1
  rank

-> wassat_tensor_refute(lits,offs,lens,nv,nc,meta)
  return false if nv < 1 || nv > WASSAT_TENSOR_MAX_VARS || nc < 16 || nc > 16000000 || nc%8 != 0
  return false if offs.size < nc || (lens.size > 0 && lens.size < nc)
  if lens.size == 0
    return false if offs.size <= nc || offs[nc] > lits.size
  terms = 0 ## i64
  while 4*terms < nc && wassat_tensor_width(offs,lens,4*terms) == 2
    terms += 1
    return false if terms > 32
  return false if terms < 3
  stride = 8*(terms-1) ## i64
  return false if nc%stride != 0
  cells = nc / stride ## i64
  return false if cells > 524288 || cells < (terms+1)*(terms+1)
  factors = i32[3*cells*terms]; bits = i8[cells]
  return false unless wassat_tensor_equations(lits,offs,lens,nv,nc,terms,factors,bits)
  labels = i32[3*cells]
  return false unless wassat_tensor_axes(factors,terms,cells,labels,meta)
  meta[3] = terms
  d = 0 ## i64
  while d < 3
    if meta[d] > terms && cells / meta[d] > terms
      rank = wassat_tensor_flat_rank(bits,labels,meta,d)
      if rank > terms
        meta[4] = rank
        meta[5] = d
        return true
    d += 1
  false

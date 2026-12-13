# Recover a square congruence from an equality of two bit vectors. The
# numbering is a decoding hint. Every substitution needs a complete gate
# truth table, and every surviving coefficient is checked modulo the prime.
use gate_miter
use fermat

# Group consecutive clauses by the highest numbered wire. Put that
# output first on a private copy for the shared truth-table decoder.
-> wassat_square_gates(lits,offs,lens,last,nv,args,arity,table,zero) (i64[] i64[] i64[] i64 i64 i64[] i64[] i64[] i8[]) bool
  rows = i64[4*last]
  starts = i64[last]
  i = 0
  while i < last
    length = lens[i]
    return false if length < 1 || length > 4
    starts[i] = 4*i
    top = 0 ## i64
    j = 0
    while j < length
      lit = lits[offs[i]+j] ## i64
      return false if lit == 0 || lit < -nv || lit > nv
      if lit.abs > top
        top = lit.abs
        rows[4*i+j] = rows[4*i]
        rows[4*i] = lit
      else
        rows[4*i+j] = lit
      j += 1
    i += 1
  i = 0
  while i < last
    v = rows[4*i].abs ## i64
    if lens[i] == 1
      return false if rows[4*i] > 0
      zero[v] = 1
      i += 1
    else
      end_at = i+1
      while end_at < last && lens[end_at] > 1 && rows[4*end_at].abs == v
        end_at += 1
      return false if arity[v] != 0
      return false unless wassat_gm_decode_rows(rows,starts,lens,i,end_at,v,args,arity,table)
      return false if arity[v] < 1 || arity[v] > 3
      i = end_at
  true

# Sum and carry may list their (distinct) inputs in different orders.
-> wassat_square_pair(v,count,carry,args,arity,table) (i64 i64 i64 i64[] i64[] i64[]) bool
  return false if arity[v-1] != count || table[v-1] != carry
  j = 0
  while j < count
    i = 0
    while i < count && args[4*(v-1)+i] != args[4*v+j]
      i += 1
    return false if i == count
    j += 1
  true

# Start with the weighted difference of the equated bits. Eliminate
# wires in reverse topological order. For a full or half adder,
# sum = inputs - 2*carry. An XNOR/OR pair adds a constant one as well.
# All weights stay in [0,modulus), with modulus at most 2^40.
-> wassat_square_reduce(lits,offs,first,width,nv,args,arity,table,zero,modulus,weights,product) (i64[] i64[] i64 i64 i64 i64[] i64[] i64[] i8[] i64 i64[] i64[]) bool
  step = 1 ## i64
  i = 0
  while i < 2*width
    at = offs[first+2*i] ## i64
    a = -lits[at] ## i64
    b = lits[at+1] ## i64
    weights[a] = (weights[a]+step) % modulus
    weights[b] = (weights[b]+modulus-step) % modulus
    step = (step+step) % modulus
    i += 1
  v = nv
  while v > width
    z = weights[v] ## i64
    if zero[v] != 0
      weights[v] = 0
    elsif z != 0 && arity[v] != 0
      weights[v] = 0
      count = arity[v]
      code = table[v]
      a = args[4*v]
      b = args[4*v+1]
      if count == 1 && (code == 2 || code == 1)
        if code == 1
          weights[0] = (weights[0]+z) % modulus
          z = modulus-z
        weights[a] = (weights[a]+z) % modulus
      elsif count == 2 && code == 8
        return false if a > width || b > width || a == b
        at = a < b ? (a-1)*width+b-1 : (b-1)*width+a-1
        product[at] = (product[at]+z) % modulus
      else
        carry = 0 ## i64
        carry = 8 if count == 2 && code == 6
        carry = 14 if count == 2 && code == 9
        carry = 232 if count == 3 && code == 150
        return false if carry == 0 || !wassat_square_pair(v,count,carry,args,arity,table)
        weights[0] = (weights[0]+z) % modulus if carry == 14
        weights[v-1] = (weights[v-1]+2*modulus-2*z) % modulus
        i = 0
        while i < count
          a = args[4*v+i]
          weights[a] = (weights[a]+z) % modulus
          i += 1
    v -= 1
  true

# A square has coefficient 4^i on bit i and 2^(i+j+1) on the
# product of distinct bits i,j. No other terms may survive.
-> wassat_square_check(width,nv,weights,product,p) (i64 i64 i64[] i64[] i64) bool
  v = width+1
  while v <= nv
    return false if weights[v] != 0
    v += 1
  diagonal = 1 ## i64
  i = 0
  while i < width
    return false if weights[i+1] != diagonal
    diagonal = (4*diagonal) % p
    term = diagonal ## i64
    j = i+1
    while j < width
      return false if product[i*width+j] != term
      term = (2*term) % p
      j += 1
    i += 1
  true

# Euler's criterion is used only after an exact primality check.
-> wassat_square_nonresidue(p,target) (i64 i64) bool
  return false if p < 3 || p >= (1 << 40) || (p & 1) == 0 || target <= 0 || target >= p
  trial = 3 ## i64
  while trial*trial <= p
    return false if p % trial == 0
    trial += 2
  exponent = (p-1) / 2
  power = target
  value = 1 ## i64
  while exponent > 0
    value = wassat_fermat_mod_mul(value,power,p) if (exponent & 1) == 1
    power = wassat_fermat_mod_mul(power,power,p)
    exponent = exponent >> 1
  value == p-1

-> wassat_square_refute(lits,offs,lens,nv,nc,meta) (i64[] i64[] i64[] i64 i64 i64[]) bool
  return false if nv < 4 || nv > 65536 || nc < 8 || nc > 262144
  last = nc
  while last > 0 && lens[last-1] == 1
    last -= 1
  first = last
  while first >= 2 && lens[first-1] == 2 && lens[first-2] == 2
    u = offs[first-2]; v = offs[first-1]
    a = lits[u]; b = lits[u+1]
    break unless a < 0 && a >= -nv && b > 0 && b <= nv && lits[v] == -a && lits[v+1] == -b
    first -= 2
    return false if last-first > 160
  return false if last-first < 8 || (last-first)%4 != 0
  width = (last-first) / 4
  return false if width >= nv
  args = i64[4*(nv+1)]; arity = i64[nv+1]; table = i64[nv+1]
  zero = i8[nv+1]
  i = last
  while i < nc
    lit = lits[offs[i]]
    return false if lit >= 0 || lit < -nv
    zero[-lit] = 1
    i += 1
  return false unless wassat_square_gates(lits,offs,lens,first,nv,args,arity,table,zero)

  # The low bits of a remaining linear coefficient suggest a modulus.
  # It has no evidentiary role until the entire reduction is repeated
  # in that modulus and the square identity is checked.
  base = 1 << width
  probe = i64[nv+1]
  return false unless wassat_square_reduce(lits,offs,first,width,nv,args,arity,table,zero,base,probe,i64[width*width])
  v = width+1
  while v <= nv && probe[v] == 0
    v += 1
  return false if v > nv
  p = base-probe[v] ## i64
  return false if p < 3 || (p & 1) == 0
  weights = i64[nv+1]; product = i64[width*width]
  return false unless wassat_square_reduce(lits,offs,first,width,nv,args,arity,table,zero,p,weights,product)
  return false unless wassat_square_check(width,nv,weights,product,p)
  target = (p-weights[0]) % p
  return false unless wassat_square_nonresidue(p,target)
  meta[0] = width; meta[1] = p; meta[2] = target
  true

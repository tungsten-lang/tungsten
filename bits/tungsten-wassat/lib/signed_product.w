# Check an overflow miter over a topologically numbered AND/inverter graph.
# One side compares all the high bits of a double-width signed product.
# The other compares just two of those bits and tests the leading bits of
# the operands. The two predicates are equivalent only if the multiplication
# and the exact set of leading-bit tests are established from the clauses.
#
# left[v],right[v] are signed inputs, with zeroes for primary wires.
-> wassat_signed_graph(lits,offs,lens,nc,inputs,root,left,right) (i64[] i64[] i64[] i64 i64 i64 i32[] i32[]) bool
  i = 0
  v = inputs+1
  while v <= root
    return false if i+2 >= nc || lens[i] != 2 || lens[i+1] != 2 || lens[i+2] != 3
    a = offs[i]; b = offs[i+1]; c = offs[i+2]
    return false if lits[a] != -v || lits[b] != -v || lits[c] != v
    x = lits[a+1]; y = lits[b+1]
    return false if x == 0 || x <= -v || x >= v || y == 0 || y <= -v || y >= v
    return false if lits[c+1] != -x || lits[c+2] != -y
    left[v] = x; right[v] = y
    i += 3; v += 1
  true

# A pair of complementary ANDs with opposite literals computes equality.
# It must be false at the asserted output. Extract the two predicates, then
# check that the first is equality of all n+1 bits, including the sign bit.
-> wassat_signed_high(n,root,left,right,high) (i64 i64 i32[] i32[] i32[]) i64
  p = -left[root]; q = -right[root]
  return 0 if p <= 0 || q <= 0
  guard = left[p]; full = right[q]
  return 0 if guard <= 0 || full <= 0 || left[q] != -guard || right[p] != -full
  a = -left[full]; b = -right[full]
  return 0 if a <= 0 || b <= 0
  high[n] = right[b]
  return 0 if high[n] <= 0 || right[a] != -high[n]
  neg = -left[a]; pos = -left[b]
  i = n-1
  while i >= 2
    return 0 if pos <= 0 || neg <= 0
    high[i] = right[pos]
    return 0 if high[i] <= 0 || right[neg] != -high[i]
    pos = left[pos]; neg = left[neg]
    i -= 1
  return 0 if pos <= 0 || neg <= 0
  high[0] = right[pos]; high[1] = left[pos]
  return 0 if high[0] <= 0 || high[1] <= 0 || left[neg] != -high[1] || right[neg] != -high[0]
  # Both sides must compare the very same two lowest high bits.
  mismatch = -left[guard]
  return 0 if mismatch <= 0 || left[mismatch] != -neg || right[mismatch] != -pos
  right[guard]

# Return the positive product in an XOR of two primary wires.
-> wassat_signed_xor(v,inputs,left,right) (i64 i64 i32[] i32[]) i64
  return 0 if v <= 0
  p = -left[v]; q = -right[v]
  return 0 if p <= 0 || q <= 0
  x = left[p]; y = right[p]
  return 0 if x <= 0 || y <= 0 || x > inputs || y > inputs
  return 0 if left[q] != -x || right[q] != -y
  p

# For each i, the guard excludes bit i of X together with any bit
# j >= n-1-i of Y. Both words are XORed with their own sign.
-> wassat_signed_guard(n,chain,left,right,x,y) (i64 i64 i32[] i32[] i32[] i32[]) bool
  expected = 0 ## i64
  i = n-2
  while i >= 1
    if i == 1
      bad = -chain
    else
      return false if chain <= 0
      bad = -left[chain]
      chain = right[chain]
    return false if bad <= 0
    prefix = left[bad]
    bit = right[bad]
    if i < n-2 && bit == expected
      bit = prefix
      prefix = expected
    return false if i < n-2 && prefix != expected
    a = wassat_signed_xor(bit,2*n,left,right)
    if i == 1
      b = wassat_signed_xor(prefix,2*n,left,right)
    else
      return false if prefix >= 0
      b = wassat_signed_xor(-left[-prefix],2*n,left,right)
      expected = -right[-prefix]
    return false if a == 0 || b == 0
    if i == n-2
      x[n-1] = left[a]; y[n-1] = right[b]
    return false if left[a] != x[n-1] || right[b] != y[n-1]
    x[i] = right[a]; y[n-1-i] = left[b]
    i -= 1
  used = i8[2*n+1]
  i = 1
  while i < n
    return false if used[x[i]] != 0 || used[y[i]] != 0 || x[i] == y[i]
    used[x[i]] = 1; used[y[i]] = 1
    i += 1
  # Neither low bit occurs in the guard. The product check must
  # establish their roles along with every other input.
  i = 1
  while i <= 2*n
    if used[i] == 0
      if x[0] == 0
        x[0] = i
      else
        y[0] = i
    i += 1
  y[0] != 0

# Coefficients are residues modulo 2^(2n), in little-endian 32-bit
# limbs. Slot zero is the constant. Adding twice the base before
# dividing also handles a borrow without signed shift conventions.
-> wassat_signed_add(w,size,mask,dst,src,scale) (i64[] i64 i64 i64 i64 i64) i64
  carry = 0 ## i64
  i = 0
  while i < size
    t = w[dst*size+i]+scale*w[src*size+i]+carry+8589934592 ## i64
    w[dst*size+i] = t & 4294967295
    carry = (t >> 32)-2
    i += 1
  w[(dst+1)*size-1] &= mask
  0

-> wassat_signed_bit(w,size,mask,scratch,v,bit,sign) (i64[] i64 i64 i64 i64 i64 i64) i64
  slot = scratch*size+bit / 32
  w[slot] = 1 << (bit & 31)
  wassat_signed_add(w,size,mask,v,scratch,sign)
  w[slot] = 0
  0

# Verify d = x AND y, allowing a shared factor to be used just once.
# If x = a*b and y = a*c, the product can also be (a*b)*c.
-> wassat_signed_product_gate(d,x,y,left,right) (i64 i64 i64 i32[] i32[]) bool
  return false if d <= 0
  a = left[d]; b = right[d]
  return true if (a == x && b == y) || (a == y && b == x)
  return false if x <= 0 || y <= 0 || a != x && a != y
  other = a == x ? y : x
  return false if left[a] == 0 || left[other] == 0
  shared = 0 ## i64
  if left[other] == b
    shared = right[other]
  elsif right[other] == b
    shared = left[other]
  shared != 0 && (left[a] == shared || right[a] == shared)

# If a is a product containing a factor that implies !b, a*b = 0.
-> wassat_signed_disjoint(a,b,left,right) (i64 i64 i32[] i32[]) bool
  u = left[a]; v = right[a]
  (u > 0 && (left[u] == -b || right[u] == -b)) || (v > 0 && (left[v] == -b || right[v] == -b))

# Eliminate a sum or carry in the integer-weighted output. The weight
# of v is distributed to lower wires only. No pattern match may leave
# a term unaccounted for.
-> wassat_signed_expand(v,left,right,w,size,mask) (i64 i32[] i32[] i64[] i64 i64) bool
  p = -left[v]; q = -right[v]
  return false if p <= 0 || q <= 0
  # XOR(x,y) = x + y - 2*x*y. Orient the pair so x is positive.
  a = left[p] < 0 ? p : q
  d = a == p ? q : p
  x = -left[a]; y = -right[a]
  if x > 0 && y != 0 && wassat_signed_product_gate(d,x,y,left,right)
    wassat_signed_add(w,size,mask,x,v,1)
    if y < 0
      wassat_signed_add(w,size,mask,0,v,1)
      wassat_signed_add(w,size,mask,-y,v,-1)
    else
      wassat_signed_add(w,size,mask,y,v,1)
    wassat_signed_add(w,size,mask,d,v,-2)
    return true
  # A sign-extension column can reuse its product. With d=x*y,
  # a=!x*!y and a*q=0, !((!q*!d)*a)*!q equals x+y-d-q. Fold
  # the whole expression before attempting the single carry step.
  h = left[p]; a = right[p]
  if h > 0 && a > 0 && left[h] == -q && right[h] < 0
    d = -right[h]; x = -left[a]; y = -right[a]
    if x > 0 && y > 0 && wassat_signed_product_gate(d,x,y,left,right) && wassat_signed_disjoint(q,a,left,right)
      wassat_signed_add(w,size,mask,x,v,1)
      wassat_signed_add(w,size,mask,y,v,1)
      wassat_signed_add(w,size,mask,d,v,-1)
      wassat_signed_add(w,size,mask,q,v,-1)
      return true
  # Complement of an OR of mutually exclusive carry terms.
  if wassat_signed_disjoint(p,q,left,right) || wassat_signed_disjoint(q,p,left,right)
    wassat_signed_add(w,size,mask,0,v,1)
    wassat_signed_add(w,size,mask,p,v,-1)
    wassat_signed_add(w,size,mask,q,v,-1)
    return true
  false

# Check that the high wires, completed by Boolean low bits, equal
# X*Y modulo 2^(2n). The lowest product x[0]*y[0] cancels on the two
# sides. Higher omitted bits can be supplied as XORs of two wires.
-> wassat_signed_multiply(n,root,left,right,x,y,high,work) (i64 i64 i32[] i32[] i32[] i32[] i32[] i64[]) bool
  stride = 2*n+1
  products = i32[stride*stride]
  v = stride
  while v <= root
    a = left[v]; b = right[v]
    if a > 0 && b > 0 && a < stride && b < stride
      products[a*stride+b] = v
      products[b*stride+a] = v
    v += 1
  size = (2*n+31) / 32
  mask = (1 << (2*n-32*(size-1)))-1
  scratch = root+1
  w = i64[(root+2)*size]
  i = 0
  while i <= n
    wassat_signed_bit(w,size,mask,scratch,high[i],n-1+i,1)
    i += 1
  i = 1
  while i < n-1
    b = products[x[0]*stride+y[i]]
    return false if b == 0 || b >= root || left[b+1] != b || right[b+1] <= 0
    a = right[b+1]
    wassat_signed_bit(w,size,mask,scratch,a,i,1)
    wassat_signed_bit(w,size,mask,scratch,b,i,1)
    wassat_signed_bit(w,size,mask,scratch,b+1,i+1,-1)
    i += 1
  i = 0
  while i < n
    j = i == 0 ? 1 : 0
    while j < n
      v = products[x[i]*stride+y[j]]
      return false if v == 0
      sign = (i == n-1) != (j == n-1) ? 1 : -1
      wassat_signed_bit(w,size,mask,scratch,v,i+j,sign)
      j += 1
    i += 1
  v = root
  while v > 0
    j = 0
    while j < size && w[v*size+j] == 0
      j += 1
    if j < size
      return false unless wassat_signed_expand(v,left,right,w,size,mask)
      work[2] += 1
    v -= 1
  j = 0
  while j < size
    return false if w[j] != 0
    j += 1
  true

# If a sign-adjusted bit pair i+j >= n-1 is set, the magnitude
# reaches 2^(n-1), strictly exceeding it for a negative product.
# Otherwise the highest set bits give |X*Y| <= 2^n. In this interval
# equality of bits n-1 and n is exactly signed representability.
-> wassat_signed_refute(lits,offs,lens,nv,nc,work) (i64[] i64[] i64[] i64 i64 i64[]) bool
  return false if nv < 10 || nv > 300000 || nc < 10 || lens[nc-1] != 1
  root = -lits[offs[nc-1]]
  return false if root <= 0 || root > nv
  count = nc-1
  count -= 1 if lens[count-1] == 1
  return false if count%3 != 0
  inputs = root-count / 3
  return false if inputs < 8 || inputs > 256 || inputs%2 != 0
  n = inputs / 2
  left = i32[root+1]; right = i32[root+1]
  return false unless wassat_signed_graph(lits,offs,lens,count,inputs,root,left,right)
  high = i32[n+1]; x = i32[n]; y = i32[n]
  chain = wassat_signed_high(n,root,left,right,high)
  return false if chain == 0 || !wassat_signed_guard(n,chain,left,right,x,y)
  work[0] = n; work[1] = root-inputs
  wassat_signed_multiply(n,root,left,right,x,y,high,work)

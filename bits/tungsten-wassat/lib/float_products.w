# Certify the raw significand products without building a second multiplier
# in SAT. Project exponent-only cones onto the hidden bit and evaluate the
# resulting gates on all 2^24 significands, 64 assignments per machine word.
use float_circuit

# Specialize a single argument to each possible bounded exponent. Of the
# resulting truth tables keep only constants, hidden and its complement.
# Other exponent-dependent wires must stay outside the multiplier cut.
-> wassat_fp_exponents(g,ord,first,base,src,addr) (i32[] i32[] i64 i64 i32[] i32[]) i64
  v = first+23
  while v < first+31
    src[v] = 1
    v += 1
  pure = i32[ord.size]
  count = 0 ## i64
  i = 0 ## i64
  while i < ord.size
    v = ord[i] ## i64
    if v < base
      j = 0 ## i64
      while j < g[6*v+1] && src[g[6*v+2+j]] == 1
        j += 1
      if j == g[6*v+1]
        src[v] = 1
        pure[count] = v
        count += 1
    i += 1
  a = i32[addr.size]
  fn_mask = i32[addr.size]
  e = 0 ## i64
  while e <= 130
    k = 0 ## i64
    while k < 8
      v = first+23+k
      a[v] = (e >> k) & 1
      fn_mask[v] |= 1 << (a[v]+(e == 0 ? 0 : 2))
      k += 1
    i = 0
    while i < count
      v = pure[i] ## i64
      ix = 0 ## i64
      k = 0
      while k < g[6*v+1]
        ix |= a[g[6*v+2+k]] << k
        k += 1
      a[v] = (g[6*v] >> ix) & 1
      fn_mask[v] |= 1 << (a[v]+(e == 0 ? 0 : 2))
      i += 1
    e += 1
  i = 0
  while i < ord.size
    v = ord[i] ## i64
    addr[v] = -1
    if src[v] == 1
      f = fn_mask[v] ## i64
      addr[v] = 0 if f == 5
      addr[v] = 1 if f == 10
      addr[v] = 25 if f == 9
      addr[v] = 26 if f == 6
    i += 1
  k = 0
  while k < 23
    addr[first+k] = k+2
    k += 1
  0

# Compile each admitted lookup table into a few selects. Addresses 0 and
# 1 are constants, 2..25 the operand, and 26 the inverted hidden bit.
-> wassat_fp_program(g,ord,base,src,addr,code,wires) (i32[] i32[] i64 i32[] i32[] i32[] i32[]) i64
  pool = i32[16]
  pc = 27 ## i64
  i = 0 ## i64
  n = 0 ## i64
  while i < ord.size
    v = ord[i] ## i64
    if v < base && src[v] == 0
      w = g[6*v+1] ## i64
      j = 0 ## i64
      while j < w && addr[g[6*v+2+j]] >= 0
        j += 1
      if j == w
        j = 0
        while j < (1 << w)
          pool[j] = (g[6*v] >> j) & 1
          j += 1
        k = 0 ## i64
        while k < w
          t = addr[g[6*v+2+k]] ## i64
          j = 0
          while j < (1 << (w-k-1))
            a = pool[2*j] ## i64
            b = pool[2*j+1] ## i64
            if a == b || t == 0
              pool[j] = a
            elsif t == 1
              pool[j] = b
            elsif a == 0 && b == 1
              pool[j] = t
            else
              return 0 if 3*pc+2 >= code.size
              code[3*pc] = t
              code[3*pc+1] = a
              code[3*pc+2] = b
              pool[j] = pc
              pc += 1
            j += 1
          k += 1
        addr[v] = pool[0]
    if addr[v] >= 2
      n += 1
      wires[n] = v
    i += 1
  wires[0] = n
  pc

# Transpose 64 ordinary products so a whole bit slice can be compared
# by one equality. Each stage swaps a row index bit with a column bit.
-> wassat_fp_transpose(a) (i64[]) i64
  k = 32 ## i64
  mask = 4294967295 ## i64
  while k > 0
    j = 0 ## i64
    while j < 64
      z = ((a[j] >> k) ^ a[j+k]) & mask
      a[j] ^= z << k
      a[j+k] ^= z
      j = (j+k+1) & (0-k-1)
    k /= 2
    mask ^= mask << k
  0

-> wassat_fp_batch(code,pc,buf,start,lanes) (i32[] i64 i64[] i64 i64[]) i64
  h = 0 ## i64
  while h < 16
    i = 0 ## i64
    while i < 64
      # The first batch is for finding candidates only.
      x = start+64*h+i
      if start < 0
        x = ((i+64*h+1)*11306237) & 16777215
      lanes[i] = x
      i += 1
    wassat_fp_transpose(lanes)
    buf[16+h] = -1
    i = 0
    while i < 24
      buf[16*(i+2)+h] = lanes[i]
      i += 1
    buf[16*26+h] = -1 ^ lanes[23]
    h += 1
  v = 27 ## i64
  while v < pc
    t = code[3*v]*16
    a = code[3*v+1]*16
    b = code[3*v+2]*16
    h = 0
    while h < 16
      buf[v*16+h] = buf[a+h] ^ (buf[t+h] & (buf[a+h] ^ buf[b+h]))
      h += 1
    v += 1
  0

# Each row has 48 lists of candidate literals. Remove a candidate on its
# first unequal slice. Only survivors of the entire exhaustive pass may
# be used by the word proofs. Literal -1 names constant zero.
-> wassat_fp_compare(addr,wires,buf,m,start,lanes,links,first,lit,expected) (i32[] i32[] i64[] i64[] i64 i64[] i32[] i32[] i32[] i64[]) bool
  used = 0 ## i64
  r = 0 ## i64
  while r < m.size
    h = 0 ## i64
    while h < 16
      j = 0 ## i64
      while j < 64
        x = start+64*h+j
        if start < 0
          x = ((j+64*h+1)*11306237) & 16777215
        lanes[j] = x*m[r]
        j += 1
      wassat_fp_transpose(lanes)
      j = 0
      while j < 48
        expected[j*16+h] = lanes[j]
        j += 1
      h += 1
    j = 0
    while j < 48
      key = r*48+j
      if start < 0
        # Include both trailing zeros and any leading zero above the
        # largest possible product, even when no gate names that bit.
        if (m[r] & ((1 << (j+1))-1)) == 0 || (16777215*m[r] >> j) == 0
          used += 1
          if used >= lit.size
            return false
          lit[used] = -1
          first[key] = used
        else
          ix = 1 ## i64
          while ix <= wires[0]
            v = wires[ix] ## i64
            diff = buf[16*addr[v]] ^ expected[16*j]
            if diff == 0 || diff == -1
              used += 1
              return false if used >= lit.size
              lit[used] = diff == 0 ? v : 0-v
              links[used] = first[key]
              first[key] = used
            ix += 1
      a = first[key] ## i64
      prev = 0 ## i64
      while a != 0
        v = lit[a] ## i64
        pos = v == -1 ? 0 : 16*addr[v.abs]
        sign = v < -1 ? -1 : 0
        h = 0
        while h < 16 && (buf[pos+h] ^ sign) == expected[16*j+h]
          h += 1
        if h == 16
          prev = a
        elsif prev == 0
          first[key] = links[a]
        else
          links[prev] = links[a]
        a = links[a] ## i64
      return false if first[key] == 0
      j += 1
    r += 1
  true

-> wassat_fp_products(graph,rows,column,deadline,owner)
  n = graph.n
  src = wassat_query_i32(owner,n+1)
  addr = wassat_query_i32(owner,n+1)
  wassat_fp_exponents(graph.g,graph.order,graph.input+32*column,graph.base,src,addr)
  code = wassat_query_i32(owner,3*(n+27))
  wires = wassat_query_i32(owner,n+1)
  pc = wassat_fp_program(graph.g,graph.order,graph.base,src,addr,code,wires)
  return false if pc == 0
  factors = i64[rows.size]
  cells = []
  r = 0
  while r < rows.size
    terms = rows[r][0]
    j = 0
    while j < terms.size && terms[j][0] != column
      j += 1
    return false if j == terms.size
    factors[r] = terms[j][1]
    cells.push(terms[j])
    r += 1
  buf = wassat_query_i64(owner,16*pc)
  lanes = i64[64]
  expected = i64[768]
  links = i32[65536]
  lit = i32[65536]
  first = i32[48*rows.size]
  start = -1024
  while start < 16777216
    return false if clock_ms() >= deadline
    wassat_fp_batch(code,pc,buf,start,lanes)
    if !wassat_fp_compare(addr,wires,buf,factors,start,lanes,links,first,lit,expected)
      wassat_prof_note("product mismatch column=[column] start=[start] gates=[pc]")
      return false
    start += 1024
  r = 0
  while r < rows.size
    x = []
    j = 0
    while j < 48
      x.push(lit[first[48*r+j]])
      j += 1
    cells[r].push(x)
    r += 1
  wassat_prof_note("products verified column=[column] gates=[pc] rows=[r]")
  true

-> wassat_fp_verify_products(graph,rows,deadline)
  j = 0
  while j < graph.width
    owner = wassat_query_storage()
    ok = false
    begin
      ok = wassat_fp_products(graph,rows,j,deadline,owner)
    ensure
      z = wassat_query_destroy(owner)
    return false unless ok
    j += 1
  true

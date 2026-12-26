# SAT proposals for a table of distinct binary words. A full row pair
# contributes one XOR per bit and a clause requiring some bit to differ.
# Other clauses can constrain the table and add arbitrary auxiliary wires.
use solver
use preprocess

-> wassat_table_pairs(lits, offs, lens, width, rows) (i64[] i64[] i64[] i64 i64) bool
  ci = 0
  a = 0
  while a < rows
    b = a+1
    while b < rows
      last = ci+4*width
      return false unless lens[last] == width
      bit = 0
      while bit < width
        v = lits[offs[last]+bit]
        return false if v <= rows*width
        x = a*width+bit+1
        y = b*width+bit+1
        i = 0
        while i < 4
          return false unless lens[ci] == 3
          p = offs[ci]
          return false unless lits[p] == (i == 0 || i == 3 ? -v : v)
          return false unless lits[p+1] == ((i & 1) == 0 ? x : -x)
          return false unless lits[p+2] == (i < 2 ? y : -y)
          ci += 1
          i += 1
        bit += 1
      ci += 1
      b += 1
    a += 1
  true

# Multiply two bit polynomials modulo a monic polynomial. Try small
# moduli in order and check the permutation directly, so no field table
# or irreducibility assumption is needed.
-> wassat_table_product(x, y, modulus, rows) (i64 i64 i64 i64) i64
  value = 0
  while y != 0
    value ^= x if (y & 1) != 0
    y >>= 1
    x <<= 1
    x ^= modulus if x >= rows
  value

# Cubing permutes a binary field of odd degree. Relabel the output
# coordinates so that the images of the basis vectors are fixed, a
# common symmetry convention in permutation designs. Enumerate all
# subset sums of those images to invert that change of coordinates.
-> wassat_table_proposal(width, modulus)
  rows = 1 << width
  cube = i64[rows]
  seen = i8[rows]
  x = 0
  while x < rows
    square = wassat_table_product(x,x,modulus,rows)
    y = wassat_table_product(square,x,modulus,rows)
    return nil if seen[y] != 0
    seen[y] = 1
    cube[x] = y
    x += 1
  sums = i64[rows]
  inverse = i64[rows]
  bit = 1
  while bit < rows
    x = 0
    while x < bit
      y = sums[x] ^ cube[bit]
      return nil if y == 0 || inverse[y] != 0
      sums[bit+x] = y
      inverse[y] = bit+x
      x += 1
    bit <<= 1
  assumptions = []
  x = 0
  while x < rows
    y = inverse[cube[x]]
    i = 0
    while i < width
      v = x*width+i+1
      assumptions.push((y & (1 << i)) == 0 ? -v : v)
      i += 1
    x += 1
  assumptions

-> wassat_permutation_table_model(formula, width, deadline)
  return nil unless width >= 3 && width <= 7 && (width & 1) != 0
  rows = 1 << width
  pairs = (rows*(rows-1)) >> 1
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return nil if nv < width*(rows+pairs) || nv > 500000 || nc < (4*width+1)*pairs || nc > 2000000
  return nil unless wassat_table_pairs(formula["flat_lits"],formula["flat_offs"],formula["flat_lens"],width,rows)
  solver = nil
  modulus = rows+1
  begin
    while modulus < 2*rows && clock_ms() < deadline
      candidate = wassat_table_proposal(width,modulus)
      modulus += 2
      if candidate != nil
        solver = Wassat.from_flat(nv,wassat_raw_artifact(formula,nv),WASSAT_PROOF_NONE) if solver == nil
        result = solver.solve_assuming_budget(candidate,64)
        if result["status"] == 1 && wassat_model_satisfies?(formula,result["model"])
          return {"lane": "permutation_table", "model": result["model"], "meta": [rows]}
  ensure
    solver.release_arenas unless solver == nil
  nil

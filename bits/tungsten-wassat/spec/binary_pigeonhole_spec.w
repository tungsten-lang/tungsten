use spec
use ../lib/solver
use ../lib/binary_pigeonhole

# Encode binary pigeonhole BPHP(pigeons, holes) with k-bit blocks.
# If drop_pair is true, omit one equal-code exclusion clause between pigeons 0 and 1.
-> build_bphp_cnf(pigeons, holes, k, drop_pair = false)
  nv = pigeons * k
  ncodes = 1 << k
  lines = []
  # Forbid codes >= holes on every pigeon.
  p = 0
  while p < pigeons
    code = holes
    while code < ncodes
      lits = []
      j = 0
      while j < k
        v = p * k + j + 1
        lits.push(((code >> j) & 1) != 0 ? -v : v)
        j += 1
      lines.push(lits.join(" "))
      code += 1
    p += 1
  # Forbid equal valid codes on every pair of pigeons.
  dropped = false
  p1 = 0
  while p1 < pigeons
    p2 = p1 + 1
    while p2 < pigeons
      code = 0
      while code < holes
        if drop_pair && !dropped && p1 == 0 && p2 == 1 && code == 0
          dropped = true
        else
          lits = []
          j = 0
          while j < k
            v1 = p1 * k + j + 1
            v2 = p2 * k + j + 1
            if ((code >> j) & 1) != 0
              lits.push(-v1); lits.push(-v2)
            else
              lits.push(v1); lits.push(v2)
            j += 1
          lines.push(lits.join(" "))
        code += 1
      p2 += 1
    p1 += 1
  "p cnf [nv] [lines.size]\n" + lines.join(" 0\n") + " 0\n"

describe "Binary-code pigeonhole refuter" ->
  it "refutes UNSAT BPHP(5, 4) and BPHP(7, 6)" ->
    expect(wassat_bphp_unsat?(wassat_parse_cnf_native(build_bphp_cnf(5, 4, 3)))).to eq(true)
    expect(wassat_bphp_unsat?(wassat_parse_cnf_native(build_bphp_cnf(7, 6, 3)))).to eq(true)

  it "declines SAT BPHP(4, 4)" ->
    expect(wassat_bphp_unsat?(wassat_parse_cnf_native(build_bphp_cnf(4, 4, 3)))).to eq(false)

  it "declines a SAT mutant with one missing equal-code exclusion clause" ->
    # Dropping code=0 mutex between pigeons 0 and 1 lets both take hole 0 -> SAT.
    expect(wassat_bphp_unsat?(wassat_parse_cnf_native(build_bphp_cnf(5, 4, 3, true)))).to eq(false)

  it "declines formulas without disjoint binary blocks" ->
    # Two 3-clauses sharing a variable across different blocks.
    cnf = "p cnf 6 3\n1 2 3 0\n3 4 5 0\n1 2 3 4 5 6 0\n"
    expect(wassat_bphp_unsat?(wassat_parse_cnf_native(cnf))).to eq(false)

spec_summary

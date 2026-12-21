use spec
use ../lib/xor_and_gauss

-> xa_formula(nv, cs)
  count = 0
  cs.each -> (c) count += c.size
  lits = i64[count]
  offs = i64[cs.size]
  lens = i64[cs.size]
  p = 0
  ci = 0
  cs.each -> (c)
    offs[ci] = p
    lens[ci] = c.size
    c.each -> (l)
      lits[p] = l
      p += 1
    ci += 1
  {
    "nvars": nv, "flat_ncl": ci, "flat_nlits": count,
    "flat_lits": lits, "flat_offs": offs, "flat_lens": lens
  }

-> xa_add_xor(cs, vars, rhs)
  k = vars.size
  total = 1 << k
  mask = 0
  while mask < total
    par = 0
    j = 0
    while j < k
      par = par ^ ((mask >> j) & 1)
      j += 1
    if par != rhs
      cl = []
      j = 0
      while j < k
        v = vars[j]
        cl.push(((mask >> j) & 1) == 1 ? 0 - v : v)
        j += 1
      cs.push(cl)
    mask += 1

# Encode o <=> a_0 & a_1 & ... & a_{k-1} (signed literals!)
-> xa_add_and(cs, o, ins)
  long_cl = [o]
  ins.each -> (a)
    cs.push([0 - o, a])
    long_cl.push(0 - a)
  cs.push(long_cl)

-> xa_model_ok?(f, model)
  return false if model.size != f["nvars"]
  ci = 0
  while ci < f["flat_ncl"]
    sat = false
    j = 0
    while j < f["flat_lens"][ci]
      l = f["flat_lits"][f["flat_offs"][ci] + j]
      v = l < 0 ? 0 - l : l
      sat = true if model[v - 1] == l
      j += 1
    return false unless sat
    ci += 1
  true

# Exact brute-force oracle for small nv (<= 10)
-> xa_bruteforce_sat?(nv, cs)
  total = 1 << nv
  m = 0
  while m < total
    all_ok = true
    ci = 0
    while ci < cs.size
      c = cs[ci]
      c_ok = false
      j = 0
      while j < c.size
        l = c[j]
        v = l < 0 ? 0 - l : l
        val = (m >> (v - 1)) & 1
        if (l > 0 && val == 1) || (l < 0 && val == 0)
          c_ok = true
          break
        j += 1
      unless c_ok
        all_ok = false
        break
      ci += 1
    return true if all_ok
    m += 1
  false

describe "General XOR+AND GF(2)-Gauss solver" ->
  it "enforces all 13 single-gate rules including Y == A ^ B and zero-gate normalizations" ->
    # 1. Y == A ^ B on Y = A & B uniquely forces A = 0, B = 0, Y = 0
    cs = []
    xa_add_and(cs, 3, [1, 2])
    xa_add_xor(cs, [1, 2, 3], 0)
    f = xa_formula(3, cs)
    r = wassat_xor_and_solve(f, 5000, 1, true, 0)
    expect(r["status"]).to eq(1)
    expect(xa_model_ok?(f, r["model"])).to eq(true)
    expect(r["model"]).to eq([-1, -2, -3])

    # Adding A = 1 makes Y == A ^ B immediately UNSAT at root propagation
    cs.push([1])
    r_u = wassat_xor_and_solve(xa_formula(3, cs), 5000, 1, true, 0)
    expect(r_u["status"]).to eq(-1)

    # 2. Y == A ^ B ^ 1 on Y = A & B forbids ONLY (0,0); forcing A=0, B=0 is UNSAT
    cs2 = []
    xa_add_and(cs2, 3, [1, 2])
    xa_add_xor(cs2, [1, 2, 3], 1)
    r2 = wassat_xor_and_solve(xa_formula(3, cs2), 5000, 1, true, 0)
    expect(r2["status"]).to eq(1)
    expect(xa_model_ok?(xa_formula(3, cs2), r2["model"])).to eq(true)
    cs2.push([-1])
    cs2.push([-2])
    expect(wassat_xor_and_solve(xa_formula(3, cs2), 5000, 1, true, 0)["status"]).to eq(-1)

    # 3. Y == ~A on Y = A & B forces A = 1, B = 0, Y = 0
    cs3 = []
    xa_add_and(cs3, 3, [1, 2])
    xa_add_xor(cs3, [1, 3], 1)
    r3 = wassat_xor_and_solve(xa_formula(3, cs3), 5000, 1, true, 0)
    expect(r3["status"]).to eq(1)
    expect(r3["model"]).to eq([1, -2, -3])
    cs3.push([2])
    expect(wassat_xor_and_solve(xa_formula(3, cs3), 5000, 1, true, 0)["status"]).to eq(-1)

    # 4. Y == ~B on Y = A & B forces B = 1, A = 0, Y = 0
    cs4 = []
    xa_add_and(cs4, 3, [1, 2])
    xa_add_xor(cs4, [2, 3], 1)
    r4 = wassat_xor_and_solve(xa_formula(3, cs4), 5000, 1, true, 0)
    expect(r4["status"]).to eq(1)
    expect(r4["model"]).to eq([-1, 2, -3])

    # 5. Y == A (0 = A & ~B), Y == B (0 = ~A & B), Y == 0 (0 = A & B), Y == 1 (A=B=1)
    cs5 = []
    xa_add_and(cs5, 3, [1, 2])
    xa_add_xor(cs5, [1, 3], 0)
    cs5.push([1])
    cs5.push([-2])
    expect(wassat_xor_and_solve(xa_formula(3, cs5), 5000, 1, true, 0)["status"]).to eq(-1)

    cs6 = []
    xa_add_and(cs6, 3, [1, 2])
    xa_add_xor(cs6, [2, 3], 0)
    cs6.push([-1])
    cs6.push([2])
    expect(wassat_xor_and_solve(xa_formula(3, cs6), 5000, 1, true, 0)["status"]).to eq(-1)

    cs7 = []
    xa_add_and(cs7, 3, [1, 2])
    cs7.push([3])
    r7 = wassat_xor_and_solve(xa_formula(3, cs7), 5000, 1, true, 0)
    expect(r7["status"]).to eq(1)
    expect(r7["model"]).to eq([1, 2, 3])

    # 6. A == ~B => Y = 0; A == B => Y = A
    cs8 = []
    xa_add_and(cs8, 3, [1, 2])
    xa_add_xor(cs8, [1, 2], 1)
    cs8.push([3])
    expect(wassat_xor_and_solve(xa_formula(3, cs8), 5000, 1, true, 0)["status"]).to eq(-1)

    cs9 = []
    xa_add_and(cs9, 3, [1, 2])
    xa_add_xor(cs9, [1, 2], 0)
    xa_add_xor(cs9, [1, 3], 1)
    expect(wassat_xor_and_solve(xa_formula(3, cs9), 5000, 1, true, 0)["status"]).to eq(-1)

  it "handles k=3 and k=4 AND/OR/NAND/NOR gates across all polarities" ->
    # All 8 polarities of 2-input gates (AND, NAND, OR, NOR, mixed negations)
    mask = 0
    while mask < 8
      o = (mask & 1) == 1 ? -3 : 3
      a = (mask & 2) == 2 ? -1 : 1
      b = (mask & 4) == 4 ? -2 : 2
      cs = []
      xa_add_and(cs, o, [a, b])
      cs.push([o])
      f = xa_formula(3, cs)
      r = wassat_xor_and_solve(f, 5000, 1, true, 0)
      expect(r["status"]).to eq(1)
      expect(r["and2"]).to eq(1)
      expect(xa_model_ok?(f, r["model"])).to eq(true)
      mask += 1

    # 3-input AND gate with Y == ~x1 => x1 = 1 and 0 = x2 & x3
    cs3 = []
    xa_add_and(cs3, 4, [1, 2, 3])
    xa_add_xor(cs3, [1, 4], 1)
    cs3.push([2])
    cs3.push([3])
    expect(wassat_xor_and_solve(xa_formula(4, cs3), 5000, 1, true, 0)["status"]).to eq(-1)

    # 3-input AND gate with Y == x1 => 0 = x1 & ~x2 and 0 = x1 & ~x3
    cs3b = []
    xa_add_and(cs3b, 4, [1, 2, 3])
    xa_add_xor(cs3b, [1, 4], 0)
    cs3b.push([1])
    cs3b.push([-3])
    expect(wassat_xor_and_solve(xa_formula(4, cs3b), 5000, 1, true, 0)["status"]).to eq(-1)

    # 4-input AND gate demoting cleanly to 2-AND and solving
    cs4 = []
    xa_add_and(cs4, 5, [1, 2, 3, 4])
    cs4.push([1])
    cs4.push([2])
    cs4.push([5])
    f4 = xa_formula(5, cs4)
    r4 = wassat_xor_and_solve(f4, 5000, 1, true, 0)
    expect(r4["status"]).to eq(1)
    expect(r4["model"]).to eq([1, 2, 3, 4, 5])

  it "defends against extraction traps: dup literals, tautologies, fake XORs, full var sets" ->
    # Duplicate clauses MUST NOT fake a 3-XOR (only 2 distinct even clauses duplicated twice)
    cs_fake = [[1, 2, 3], [1, 2, 3], [-1, -2, 3], [-1, -2, 3]]
    r_fake = wassat_xor_and_solve(xa_formula(3, cs_fake), 5000, 1, true, 0)
    expect(r_fake["xors"]).to eq(0)

    # Duplicate literals and tautologies normalize cleanly
    cs_norm = []
    xa_add_and(cs_norm, 3, [1, 2])
    cs_norm.push([1, 1])           # normalizes to unit [1]
    cs_norm.push([2, -2, 3])       # tautology: dropped
    cs_norm.push([2, 2])           # normalizes to unit [2]
    f_norm = xa_formula(3, cs_norm)
    r_norm = wassat_xor_and_solve(f_norm, 5000, 1, true, 0)
    expect(r_norm["status"]).to eq(1)
    expect(r_norm["model"]).to eq([1, 2, 3])

    # Full 2^2 var-set (all 4 binary clauses on {1,2}) -> instant UNSAT
    cs_full = [[1, 2], [-1, 2], [1, -2], [-1, -2]]
    expect(wassat_xor_and_solve(xa_formula(2, cs_full), 5000, 1, true, 0)["status"]).to eq(-1)

    # Contradictory units -> instant UNSAT
    expect(wassat_xor_and_solve(xa_formula(2, [[1], [-1]]), 5000, 1, true, 0)["status"]).to eq(-1)

    # Empty clause -> instant UNSAT
    expect(wassat_xor_and_solve(xa_formula(2, [[]]), 5000, 1, true, 0)["status"]).to eq(-1)

  it "preserves bit 62 of word W-2 across safe width narrowing boundaries (F=64 and F=127)" ->
    # F = 64 -> w_root = 2; free vars 0..62 in word 0, free var 63 in word 1.
    # Bit 62 of word 0 is free var 62 (orig var 63)! Eliminate var 64 (free var 63),
    # while keeping var 63 (bit 62 of word 0) live inside a non-trivial AND gate.
    cs64 = []
    # Keep vars 1..64 active via trivial self-XORs on pairs? Better: 64 free vars by
    # making 64 independent AND outputs y_i = x_i & x_i? No, add x_i ^ d_i = 0 for i=1..64
    # (gives 64 free vars x_1..x_64), then unit x_64 = 1 eliminates word 1, while
    # AND gate y = x_63 & x_1 with y = 1 forces x_63 = 1 and x_1 = 1!
    i = 1
    while i <= 64
      xa_add_xor(cs64, [i, 64 + i], 0)
      i += 1
    xa_add_and(cs64, 129, [63, 1])
    xa_add_and(cs64, 130, [64, 2])
    cs64.push([-64])   # forces free var 63 = 0 -> word 1 becomes 0!
    cs64.push([129])   # forces x_63 (bit 62 of word 0!) = 1 AND x_1 = 1!
    f64 = xa_formula(130, cs64)
    r64 = wassat_xor_and_solve(f64, 5000, 1, true, 0)
    expect(r64["status"]).to eq(1)
    expect(xa_model_ok?(f64, r64["model"])).to eq(true)
    expect(r64["model"][62]).to eq(63)

    # Same boundary at F = 127 (w_root = 3 -> word 2 has var 126, bit 62 of word 1 is var 125!)
    cs127 = []
    i = 1
    while i <= 127
      xa_add_xor(cs127, [i, 127 + i], 0)
      i += 1
    xa_add_and(cs127, 255, [126, 1])   # x_126 is free var 125 = bit 62 of word 1!
    xa_add_and(cs127, 256, [127, 2])   # x_127 is free var 126 = bit 0 of word 2!
    cs127.push([-127])
    cs127.push([255])
    f127 = xa_formula(256, cs127)
    r127 = wassat_xor_and_solve(f127, 5000, 1, true, 0)
    expect(r127["status"]).to eq(1)
    expect(xa_model_ok?(f127, r127["model"])).to eq(true)
    expect(r127["model"][125]).to eq(126)

    # F > 503 declines cleanly
    cs504 = []
    i = 1
    while i <= 504
      xa_add_xor(cs504, [i, 504 + i], 0)
      i += 1
    xa_add_and(cs504, 1009, [1, 2])
    r504 = wassat_xor_and_solve(xa_formula(1009, cs504), 5000, 1, true, 0)
    expect(r504["status"]).to eq(0)
    expect(r504["reason"]).to eq("f_too_large")

  it "handles exact residuals (k<=8) and safely falls back on relaxed residuals (k>8)" ->
    # Exact 3-literal residual makes SAT relaxation UNSAT
    cs_res = []
    xa_add_and(cs_res, 4, [1, 2])
    xa_add_xor(cs_res, [1, 2, 4], 0)  # forces x1 = x2 = x4 = 0
    xa_add_xor(cs_res, [3, 4], 0)     # forces x3 = 0
    cs_res.push([1, 2, 3])            # residual 3-clause forbids (0,0,0)!
    r_res = wassat_xor_and_solve(xa_formula(4, cs_res), 5000, 1, true, 0)
    expect(r_res["status"]).to eq(-1)
    expect(r_res["resk"]).to eq(1)

    # Exact 3-literal residual blocks (0,0,0) but allows another solution
    cs_res2 = []
    xa_add_and(cs_res2, 4, [1, 2])
    cs_res2.push([-4])                # 0 = x1 & x2 -> allows (0,0), (0,1), (1,0)
    cs_res2.push([1, 2, 3])           # forbids x1=x2=x3=0
    cs_res2.push([-3])                # forces x3 = 0 -> must pick (0,1) or (1,0)!
    f_res2 = xa_formula(4, cs_res2)
    r_res2 = wassat_xor_and_solve(f_res2, 5000, 1, true, 0)
    expect(r_res2["status"]).to eq(1)
    expect(xa_model_ok?(f_res2, r_res2["model"])).to eq(true)

    # Relaxed 9-literal residual falsified by unique relaxation model -> spurious_sat fallback (status 0!)
    cs_rel = []
    xa_add_and(cs_rel, 10, [1, 2])
    xa_add_xor(cs_rel, [1, 2, 10], 0) # forces 1=2=10=0
    i = 3
    while i <= 9
      xa_add_xor(cs_rel, [i, 10], 0)  # forces 3..9 = 0
      i += 1
    cs_rel.push([1, 2, 3, 4, 5, 6, 7, 8, 9]) # 9-literal clause (relaxed!), falsified by all-0!
    r_rel = wassat_xor_and_solve(xa_formula(10, cs_rel), 5000, 1, true, 0)
    expect(r_rel["status"]).to eq(0)
    expect(r_rel["reason"]).to eq("spurious_sat")
    expect(r_rel["relaxed"]).to eq(1)

    # Relaxed 9-literal residual on an UNSAT core -> UNSAT remains sound!
    cs_rel.push([1])
    r_rel_u = wassat_xor_and_solve(xa_formula(10, cs_rel), 5000, 1, true, 0)
    expect(r_rel_u["status"]).to eq(-1)

  it "matches brute-force truth table on 25 random mixed-polarity XOR+AND formulas" ->
    seed = 1234567
    trial = 0
    while trial < 25
      nv = 8
      cs = []
      # Add 3 random XORs of width 2..4
      xi = 0
      while xi < 3
        seed = (seed * 1103515245 + 12345) & 2147483647
        k = 2 + (seed % 3)
        vs = []
        while vs.size < k
          seed = (seed * 1103515245 + 12345) & 2147483647
          cand = 1 + (seed % nv)
          dup = false
          vs.each -> (u) dup = true if u == cand
          vs.push(cand) unless dup
        seed = (seed * 1103515245 + 12345) & 2147483647
        xa_add_xor(cs, vs, seed & 1)
        xi += 1
      # Add 3 random AND/OR/NAND/NOR gates (arity 2 or 3)
      gi = 0
      while gi < 3
        seed = (seed * 1103515245 + 12345) & 2147483647
        ar = 2 + (seed & 1)
        vs = []
        while vs.size < ar + 1
          seed = (seed * 1103515245 + 12345) & 2147483647
          cand = 1 + (seed % nv)
          dup = false
          vs.each -> (u) dup = true if u == cand
          vs.push(cand) unless dup
        seed = (seed * 1103515245 + 12345) & 2147483647
        o = (seed & 1) == 1 ? 0 - vs[0] : vs[0]
        ins = []
        j = 1
        while j <= ar
          seed = (seed * 1103515245 + 12345) & 2147483647
          ins.push((seed & 1) == 1 ? 0 - vs[j] : vs[j])
          j += 1
        xa_add_and(cs, o, ins)
        gi += 1
      # Add 1 random unit or residual clause
      seed = (seed * 1103515245 + 12345) & 2147483647
      if (seed & 1) == 0
        v = 1 + ((seed >> 1) % nv)
        cs.push((seed & 4) == 0 ? [v] : [0 - v])
      f = xa_formula(nv, cs)
      r = wassat_xor_and_solve(f, 5000, 1, true, 0)
      bf = xa_bruteforce_sat?(nv, cs)
      if bf
        expect(r["status"]).to eq(1)
        expect(xa_model_ok?(f, r["model"])).to eq(true)
      else
        expect(r["status"]).to eq(-1)
      trial += 1

  it "rejects negative controls cleanly in Stage A (PHP, random 3-SAT, pure Tseitin AND)" ->
    # PHP(4,3)
    php = []
    p = 0
    while p < 4
      php.push([p * 3 + 1, p * 3 + 2, p * 3 + 3])
      p += 1
    h = 0
    while h < 3
      p1 = 0
      while p1 < 4
        p2 = p1 + 1
        while p2 < 4
          php.push([0 - (p1 * 3 + h + 1), 0 - (p2 * 3 + h + 1)])
          p2 += 1
        p1 += 1
      h += 1
    r_php = wassat_xor_and_solve(xa_formula(12, php), 5000, 1, false, 0)
    expect(r_php["status"]).to eq(0)
    expect(r_php["admitted"]).to eq(false)

    # Pure 3-SAT (no binaries -> Stage A rejects immediately)
    cs3 = []
    i = 0
    while i < 40
      cs3.push([(i % 15) + 1, ((i + 3) % 15) + 1, 0 - (((i + 7) % 15) + 1)])
      i += 1
    r_3sat = wassat_xor_and_solve(xa_formula(15, cs3), 5000, 1, false, 0)
    expect(r_3sat["status"]).to eq(0)
    expect(r_3sat["admitted"]).to eq(false)

    # Large pure Tseitin AND circuit (> 4096 non-unit clauses, 0 XOR collisions -> Stage A rejects!)
    tcs = []
    g = 0
    while g < 1500
      y = 100 + g
      a = (g % 99) + 1
      b = ((g * 7 + 13) % 99) + 1
      b = (b % 99) + 1 if b == a
      xa_add_and(tcs, y, [a, b])
      g += 1
    r_ts = wassat_xor_and_solve(xa_formula(1600, tcs), 5000, 1, false, 0)
    expect(r_ts["status"]).to eq(0)
    expect(r_ts["admitted"]).to eq(false)

  it "agrees across 1-thread and 4-thread cube splitting on nonlinear XOR+AND circuits" ->
    # 20-bit state with 28 nonlinear AND-feedback steps (triggers MT cube split when nthreads > 1)
    state = []
    i = 1
    while i <= 20
      state.push(i)
      i += 1
    # Deterministic ground-truth key
    vals = i8[200]
    i = 1
    while i <= 20
      vals[i] = ((i * 7 + 3) % 5 == 0) ? 1 : 0
      i += 1
    nv = 20
    cs = []
    step = 0
    while step < 28
      a = state[step % 20]
      b = state[(step + 3) % 20]
      c = state[(step + 7) % 20]
      d = state[(step + 13) % 20]
      nv += 1
      y = nv
      xa_add_and(cs, y, [a, b])
      vals[y] = vals[a] & vals[b]
      nv += 1
      nxt = nv
      xa_add_xor(cs, [c, d, y, nxt], 0)
      vals[nxt] = vals[c] ^ vals[d] ^ vals[y]
      state[step % 20] = nxt
      step += 1
    # Fix 14 keystream outputs + 6 state bits -> nontrivial search space, unique/few solutions
    i = 0
    while i < 6
      v = i + 1
      cs.push(vals[v] == 1 ? [v] : [0 - v])
      i += 1
    i = 0
    while i < 14
      v = state[i]
      cs.push(vals[v] == 1 ? [v] : [0 - v])
      i += 1
    f_sat = xa_formula(nv, cs)
    r1 = wassat_xor_and_solve(f_sat, 5000, 1, false, 0)
    r4 = wassat_xor_and_solve(f_sat, 5000, 4, false, 0)
    expect(r1["status"]).to eq(1)
    expect(r4["status"]).to eq(1)
    expect(xa_model_ok?(f_sat, r1["model"])).to eq(true)
    expect(xa_model_ok?(f_sat, r4["model"])).to eq(true)

    # Flip one final-state observation + force remaining outputs to make UNSAT
    cs_u = []
    cs.each -> (c) cs_u.push(c)
    i = 14
    while i < 20
      v = state[i]
      want = i == 19 ? (1 - vals[v]) : vals[v]
      cs_u.push(want == 1 ? [v] : [0 - v])
      i += 1
    f_unsat = xa_formula(nv, cs_u)
    ru1 = wassat_xor_and_solve(f_unsat, 5000, 1, false, 0)
    ru4 = wassat_xor_and_solve(f_unsat, 5000, 4, false, 0)
    expect(ru1["status"]).to eq(-1)
    expect(ru4["status"]).to eq(-1)

spec_summary

use spec
use ../lib/cnf
use ../lib/policy
use ../lib/solver
use ../lib/preprocess
use ../lib/dislog

# Build a synthetic modular-exponentiation circuit CNF encoding:
#   acc_0 = (x_0 ? a : 1)
#   for i = 1..k-1:
#     rem_i < n  (strict prefix-equality comparator with witnesses)
#     acc_i = (x_i ? rem_i : acc_{i-1})
#   and for a fixed witness x_true, also pins the exact relational equality
#   constraints for rem_i on the satisfying branch (so a single BSGS solve
#   recovers a, n, r, x and completes all variables cleanly).
-> build_synth_dislog_cnf(a, n, x_true, k, w, extra_target = -1)
  clauses = []
  # Variables 1..k are exponent bits x_0..x_{k-1}.
  next_v = k + 1
  acc_regs = []
  rem_regs = []
  # Stage 0: acc_0[0..w-1]
  acc0 = []
  b = 0
  while b < w
    acc0.push(next_v)
    next_v += 1
    b += 1
  acc_regs.push(acc0)
  rem_regs.push([])
  # x_0 = 0 => acc_0 = 1
  b = 0
  while b < w
    clauses.push([1, b == 0 ? acc0[b] : (0 - acc0[b])])
    b += 1
  # x_0 = 1 => acc_0 = a
  b = 0
  while b < w
    bit = (a >> b) & 1
    clauses.push([-1, bit == 1 ? acc0[b] : (0 - acc0[b])])
    b += 1

  # Stages 1..k-1
  stage = 1
  while stage < k
    prev_acc = acc_regs[stage - 1]
    cur_acc = []
    b = 0
    while b < w
      cur_acc.push(next_v)
      next_v += 1
      b += 1
    # Pass-through mux: x_stage = 0 => cur_acc == prev_acc
    sel = stage + 1
    b = 0
    while b < w
      clauses.push([sel, 0 - cur_acc[b], prev_acc[b]])
      clauses.push([sel, cur_acc[b], 0 - prev_acc[b]])
      b += 1
    # Remainder register rem_stage
    cur_rem = []
    b = 0
    while b < w
      cur_rem.push(next_v)
      next_v += 1
      b += 1
    # Strict `< n` prefix-equality comparator on cur_rem (MSB down to bit 1)
    eq_vars = []
    b = 0
    while b < w
      eq_vars.push(0)
      b += 1
    b = w - 1
    while b >= 1
      ev = next_v
      next_v += 1
      eq_vars[b] = ev
      nbit = (n >> b) & 1
      clauses.push([0 - ev, nbit == 1 ? cur_rem[b] : (0 - cur_rem[b])])
      if b < w - 1
        clauses.push([0 - ev, eq_vars[b + 1]])
      b -= 1
    # Witness variables for every 1-bit of n
    wits = []
    b = w - 1
    while b >= 0
      if ((n >> b) & 1) == 1
        wv = next_v
        next_v += 1
        wits.push(wv)
        clauses.push([0 - wv, 0 - cur_rem[b]])
        if b < w - 1
          clauses.push([0 - wv, eq_vars[b + 1]])
      b -= 1
    clauses.push(wits)
    # Add auxiliary commander-AMO binary implications on witnesses (mirroring
    # real Tseitin comparator encodings where witnesses have extra binary heads).
    if wits.size >= 2
      cmd0 = next_v
      cmd1 = next_v + 1
      next_v += 2
      wi = 0
      while wi < wits.size
        clauses.push([0 - wits[wi], cmd0])
        clauses.push([0 - wits[wi], cmd1])
        wi += 1
    # Multiply mux: x_stage = 1 => cur_acc == cur_rem
    b = 0
    while b < w
      clauses.push([0 - sel, 0 - cur_acc[b], cur_rem[b]])
      clauses.push([0 - sel, cur_acc[b], 0 - cur_rem[b]])
      b += 1
    acc_regs.push(cur_acc)
    rem_regs.push(cur_rem)
    stage += 1

  # Pin final register acc_{k-1} to r = a^{x_true} mod n (or override)
  r = extra_target >= 0 ? extra_target : wassat_dislog_powmod(a, x_true, n)
  last_acc = acc_regs[k - 1]
  b = 0
  while b < w
    bit = (r >> b) & 1
    clauses.push([bit == 1 ? last_acc[b] : (0 - last_acc[b])])
    b += 1

  nv = next_v - 1
  count = 0
  clauses.each -> (c) count += c.size
  lits = i64[count]
  offs = i64[clauses.size]
  lens = i64[clauses.size]
  p = 0
  ci = 0
  clauses.each -> (c)
    offs[ci] = p
    lens[ci] = c.size
    c.each -> (l)
      lits[p] = l
      p += 1
    ci += 1
  { "nvars": nv, "nclauses": ci, "clauses": clauses, "boxed": true,
    "flat_lits": lits, "flat_offs": offs, "flat_lens": lens,
    "flat_ncl": ci, "flat_nlits": count }

describe "Wassat discrete-logarithm BSGS shortcut" ->
  it "computes overflow-safe mulmod and powmod for small and large moduli" ->
    expect(wassat_dislog_mulmod(123456, 789012, 11110621)).to eq((123456 * 789012) % 11110621)
    # Large modulus > 2^31.5 triggers the Russian-peasant path
    big_n = 1000000000039
    expect(wassat_dislog_mulmod(999999999, 888888888, big_n)).to eq(888888887111111112 % big_n)
    expect(wassat_dislog_powmod(9133, 9419, 11110621)).to eq(3407943)

  it "solves discrete logs via BSGS including edge cases and non-coprime bases" ->
    sols = i64[8]
    # Exact SC2025-scale 24-bit modulus, 14-bit exponent
    ns = wassat_dislog_bsgs(9133, 3407943, 11110621, 14, sols, 8)
    expect(ns >= 1).to eq(true)
    expect(sols[0]).to eq(9419)
    # x = 0 case (r == 1)
    ns0 = wassat_dislog_bsgs(5, 1, 97, 8, sols, 8)
    expect(ns0 >= 1).to eq(true)
    expect(sols[0]).to eq(0)
    # Non-coprime base a=6, n=100, x=7 -> 6^7 mod 100 = 36
    ns2 = wassat_dislog_bsgs(6, 36, 100, 6, sols, 8)
    expect(ns2 >= 1).to eq(true)
    expect(wassat_dislog_powmod(6, sols[0], 100)).to eq(36)
    # No solution in [0, 2^4) for 2^x == 3 (mod 11): 2^8 = 3 so x < 16 has 8, x < 8 has none
    ns3 = wassat_dislog_bsgs(2, 3, 11, 3, sols, 8)
    expect(ns3).to eq(0)

  it "decodes and solves synthetic modular-exponentiation CNFs" ->
    f1 = build_synth_dislog_cnf(37, 1009, 173, 10, 12)
    r1 = wassat_dislog_solve_budget(f1, 256)
    expect(r1["status"]).to eq(1)
    expect(r1["a"]).to eq(37)
    expect(r1["n"]).to eq(1009)
    expect(r1["k"]).to eq(10)
    expect(r1["w"]).to eq(12)
    expect(wassat_dislog_powmod(37, r1["x"], 1009)).to eq(r1["r"])
    expect(wassat_model_satisfies?(f1, r1["model"])).to eq(true)

    # Even modulus (bit 0 of n is 0!)
    f2 = build_synth_dislog_cnf(7, 2000, 51, 8, 12)
    r2 = wassat_dislog_solve_budget(f2, 256)
    expect(r2["status"]).to eq(1)
    expect(r2["n"]).to eq(2000)
    expect(wassat_dislog_powmod(7, r2["x"], 2000)).to eq(r2["r"])
    expect(wassat_model_satisfies?(f2, r2["model"])).to eq(true)

  it "falls through cleanly on impossible targets and unrelated formulas" ->
    # 2^x mod 1019 has no solution for r=0
    f_none = build_synth_dislog_cnf(2, 1019, 1, 8, 12, 0)
    r_none = wassat_dislog_solve_budget(f_none, 256)
    expect(r_none["status"]).to eq(0)
    # Random unrelated CNF rejected in O(1) prefix guard
    olits = i64[12]
    ooffs = i64[4]
    olens = i64[4]
    ooffs[0] = 0; olens[0] = 3; olits[0] = 1; olits[1] = 2; olits[2] = 3
    ooffs[1] = 3; olens[1] = 3; olits[3] = -1; olits[4] = 4; olits[5] = 5
    ooffs[2] = 6; olens[2] = 3; olits[6] = 2; olits[7] = -3; olits[8] = 6
    ooffs[3] = 9; olens[3] = 3; olits[9] = -4; olits[10] = -5; olits[11] = 7
    f_other = { "nvars": 40, "nclauses": 4, "clauses": [], "boxed": false,
      "flat_lits": olits, "flat_offs": ooffs, "flat_lens": olens,
      "flat_ncl": 4, "flat_nlits": 12 }
    r_other = wassat_dislog_solve_budget(f_other, 256)
    expect(r_other["status"]).to eq(0)

spec_summary

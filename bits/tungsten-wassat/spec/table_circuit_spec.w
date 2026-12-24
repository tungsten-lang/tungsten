use spec
use ../lib/table_circuit

-> table_check(text)
  f = wassat_parse_cnf_native(text)
  work = i64[6]
  model = wassat_table_circuit(f,clock_ms()+10000,work)
  { "found": model != nil && wassat_model_satisfies?(f,model), "work": work, "model": model }

-> table_all_high(n)
  # A chain of AND definitions. Only the very last assignment succeeds.
  text = "p cnf [2*n-1] [3*(n-1)+1]\n"
  a = 1; b = 2
  while b <= n
    y = n+b-1
    text += "[-y] [a] 0\n[y] [-b] [-a] 0\n[-y] [b] 0\n"
    a = y; b += 1
  text + "[a] 0\n"

describe "Truth table circuit proposals" ->
  it "schedules disordered output numbers and checks multiple assertions" ->
    text = "p cnf 4 9\n-2 4 0\n-2 1 0\n2 -1 -4 0\n-3 1 4 0\n-3 -1 -4 0\n3 -1 4 0\n3 1 -4 0\n3 0\n-2 0\n"
    r = table_check(text)
    expect(r["found"]).to eq(true)
    expect(r["work"][0]).to eq(2)
    expect(r["work"][1]).to eq(2)
    expect(r["work"][5]).to eq(2)

  it "uses the high bit of the last batch and handles more than one block" ->
    r = table_check(table_all_high(13))
    expect(r["found"]).to eq(true)
    expect(r["work"][3]).to eq(128)
    expect(r["work"][4]).to eq(64)
    expect(r["model"][12]).to eq(13)

  it "folds constants and rejects incompatible assertions" ->
    a = table_check("p cnf 3 6\n1 0\n-2 0\n-3 1 0\n-3 2 0\n3 -1 -2 0\n-3 0\n")
    expect(a["found"]).to eq(true)
    expect(a["work"][2]).to eq(0)
    b = table_check("p cnf 3 6\n1 0\n-2 0\n-3 1 0\n-3 2 0\n3 -1 -2 0\n3 0\n")
    expect(b["found"]).to eq(false)

  it "declines partial, ambiguous and cyclic definitions" ->
    expect(table_check("p cnf 3 2\n-3 1 0\n3 -1 -2 0\n")["found"]).to eq(false)
    expect(table_check("p cnf 2 3\n-2 1 0\n2 1 0\n2 -1 0\n")["found"]).to eq(false)
    expect(table_check("p cnf 2 4\n-1 2 0\n1 -2 0\n2 -1 0\n-2 1 0\n")["found"]).to eq(false)

  it "respects the input and time bounds" ->
    expect(table_check(table_all_high(33))["found"]).to eq(false)
    f = wassat_parse_cnf_native(table_all_high(4))
    expect(wassat_table_circuit(f,clock_ms()-1,i64[6]) == nil).to eq(true)

# A three-bit incrementer. The fourth primary input is unused.
-> table_words(duplicate, missing)
  rows = []
  8.times -> (x)
    8.times -> (y)
      if y != (x+1)%8
        bits = 8*x+y
        lits = []
        6.times -> (j)
          v = j < 3 ? j+1 : j+2
          lits.push((bits & (1 << (5-j))) == 0 ? v : -v)
        rows.push(lits.join(" "))
  rows[1] = rows[0] if duplicate
  rows.pop if missing
  rows.push("-5")
  rows.push("-6")
  rows.push("-7")
  "p cnf 7 [rows.size]\n"+rows.join(" 0\n")+" 0\n"

describe "Multi-output truth tables" ->
  it "evaluates the omitted rows and counts only inputs feeding assertions" ->
    r = table_check(table_words(false,false))
    expect(r["found"]).to eq(true)
    expect(r["work"][0]).to eq(3)
    expect(r["work"][1]).to eq(1)
    expect(r["model"][2]).to eq(3)
    expect(r["model"][3]).to eq(-4)
    expect(r["model"][4]).to eq(-5)

  it "declines duplicate exclusions and incomplete blocks" ->
    expect(table_check(table_words(true,false))["found"]).to eq(false)
    expect(table_check(table_words(false,true))["found"]).to eq(false)

  it "evaluates rectangular (in_w != out_w) multi-output truth tables" ->
    # 4-bit input (1..4) -> 2-bit output (5..6): out0 = x1^x2^x3^x4, out1 = (x1&x2)^(x3&x4).
    rows = []
    16.times -> (x)
      b0 = (x >> 3) & 1; b1 = (x >> 2) & 1; b2 = (x >> 1) & 1; b3 = x & 1
      y0 = b0 ^ b1 ^ b2 ^ b3
      y1 = (b0 & b1) ^ (b2 & b3)
      want = (y0 << 1) | y1
      4.times -> (y)
        if y != want
          bits = (x << 2) | y
          lits = []
          6.times -> (j)
            v = j + 1
            lits.push((bits & (1 << (5 - j))) == 0 ? v : -v)
          rows.push(lits.join(" "))
    rows.push("5")
    rows.push("6")
    r = table_check("p cnf 6 [rows.size]\n" + rows.join(" 0\n") + " 0\n")
    expect(r["found"]).to eq(true)
    expect(r["work"][0]).to eq(4)
    expect(r["work"][1]).to eq(1)
    expect(r["model"][4]).to eq(5)
    expect(r["model"][5]).to eq(6)

# The last variable is fixed by a unit. Its opposite literal guards
# the disjunction that the circuit must satisfy.
-> ordered_check(text)
  wassat_table_refute(wassat_parse_cnf_native(text),clock_ms()+10000,i64[6])

describe "Exhaustive circuit disjunctions" ->
  it "refutes bare wide output disjunctions without a trailing unit" ->
    # v3 = v1 & v2, v4 = v1 & v2, v5..v10 = v3 ^ v4 (all identically 0).
    # Bare 6-literal disjunction (5 6 7 8 9 10) is UNSAT; flipping -10 is SAT.
    lines = [
      "-3 1 0", "-3 2 0", "3 -1 -2 0",
      "-4 1 0", "-4 2 0", "4 -1 -2 0"
    ]
    g = 5
    while g <= 10
      lines.push("-[g] 3 4 0")
      lines.push("-[g] -3 -4 0")
      lines.push("[g] 3 -4 0")
      lines.push("[g] -3 4 0")
      g += 1
    unsat_cnf = "p cnf 10 [lines.size + 1]\n" + lines.join("\n") + "\n5 6 7 8 9 10 0\n"
    sat_cnf = "p cnf 10 [lines.size + 1]\n" + lines.join("\n") + "\n5 6 7 8 9 -10 0\n"
    expect(ordered_check(unsat_cnf)).to eq(true)
    expect(ordered_check(sat_cnf)).to eq(false)

  it "checks every primary input, including the last batch" ->
    # Either copy of the same AND can be asserted alone. Requiring
    # different values for them is inconsistent.
    f = table_all_high(8)
    expect(ordered_check(f)).to eq(false)
    gates = "-3 1 0\n-3 2 0\n3 -1 -2 0\n-4 2 0\n4 -2 -1 0\n-4 1 0\n"
    xor = "-5 3 4 0\n-5 -3 -4 0\n5 3 -4 0\n5 -3 4 0\n"
    expect(ordered_check("p cnf 6 12\n"+gates+xor+"6 5 0\n-6 0\n")).to eq(true)
    expect(ordered_check("p cnf 6 12\n"+gates+xor+"6 -5 0\n-6 0\n")).to eq(false)

  it "reuses registers and deduplicates complemented-edge subexpressions" ->
    # v4 = !v1 & v2, v5 = !v1 & !v2, v6 = MUX(v3, v4, v5), v7 = !(v4 | v5) ^ v6
    # Verify SAT model reconstruction recovers all original gate variables.
    lines = [
      "-4 -1 0", "-4 2 0", "4 1 -2 0",
      "-5 -1 0", "-5 -2 0", "5 1 2 0",
      "-6 3 5 0", "6 3 -5 0", "-6 -3 4 0", "6 -3 -4 0",
      "-7 -4 6 0", "7 -4 -6 0", "-7 -5 6 0", "7 -5 -6 0", "-7 4 5 -6 0", "7 4 5 6 0",
      "7 0"
    ]
    r = table_check("p cnf 7 [lines.size]\n"+lines.join("\n")+"\n")
    expect(r["found"]).to eq(true)
    expect(r["work"][2] <= 6).to eq(true)

  it "uses the favorable free value only for one-sided occurrences" ->
    expect(ordered_check("p cnf 3 4\n1 0\n2 -1 0\n3 -2 0\n-3 0\n")).to eq(true)
    expect(ordered_check("p cnf 3 4\n-1 0\n2 -1 0\n3 -2 0\n-3 0\n")).to eq(false)
    expect(ordered_check("p cnf 3 4\n-1 0\n2 -1 0\n3 2 0\n-3 0\n")).to eq(false)
    expect(ordered_check("p cnf 4 5\n-1 0\n2 -1 0\n3 -2 0\n4 2 -3 0\n-4 0\n")).to eq(false)

  it "declines a missing output unit, forward dependency or expired clock" ->
    expect(ordered_check("p cnf 3 2\n2 1 0\n3 -2 0\n")).to eq(false)
    expect(ordered_check("p cnf 3 4\n-1 2 0\n2 -1 0\n3 2 0\n-3 0\n")).to eq(false)
    f = wassat_parse_cnf_native("p cnf 3 4\n1 0\n2 -1 0\n3 -2 0\n-3 0\n")
    expect(wassat_table_refute(f,clock_ms()-1,i64[6])).to eq(false)

spec_summary

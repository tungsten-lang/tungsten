use spec
use ../lib/parity_factor

# Construct the falsifying words independently, rotating literal order.
-> pf_table(vars, rhs)
  lines = []
  word = 0
  while word < (1 << vars.size)
    bits = 0
    row = []
    j = 0
    while j < vars.size
      i = (j + word) % vars.size
      bit = (word >> i) & 1
      row.push(bit == 1 ? 0-vars[i] : vars[i])
      bits += bit
      j += 1
    lines.push(row.join(" ") + " 0") if bits % 2 != rhs
    word += 1
  lines

-> pf_input(n, rows)
  wassat_parse_cnf_native("p cnf [n] [rows.size]\n" + rows.join("\n") + "\n")

-> pf_holds?(clauses, word)
  i = 0
  while i < clauses.size
    row = clauses[i]
    hit = false
    j = 0
    while j < row.size
      x = row[j]
      bit = (word >> (x.abs-1)) & 1
      hit = true if (x > 0) == (bit == 1)
      j += 1
    return false unless hit
    i += 1
  true

describe "Factoring complete parity encodings" ->
  it "shares a pair and has exactly one extension of each original model" ->
    rows = pf_table([4,3,1,2],1) + pf_table([5,1,6,2],0)
    f = pf_input(6,rows)
    work = i64[4]
    out = wassat_parity_factor(f,clock_ms()+10000,work)
    expect(work[0]).to eq(2)
    expect(work[1]).to eq(1)
    expect(work[2]).to eq(1)
    expect(work[3]).to eq(12)
    expect(out["nvars"]).to eq(7)
    old = wassat_formula_clauses(f)
    fresh = wassat_formula_clauses(out)
    expect(old.size).to eq(16)
    word = 0
    models = 0
    while word < 64
      count = 0
      count += 1 if pf_holds?(fresh,word)
      count += 1 if pf_holds?(fresh,word+64)
      expect(count).to eq(pf_holds?(old,word) ? 1 : 0)
      models += count
      word += 1
    expect(models).to eq(16)

  it "keeps incomplete, repeated-variable and residual clauses intact" ->
    rows = pf_table([1,2,3,4],0)
    rows[1] = rows[0]
    rows.push("1 -1 3 4 0")
    rows.push("1 1 -3 4 0")
    rows.push("-3 0")
    f = pf_input(5,rows)
    work = i64[4]
    work[0] = 1
    expect(wassat_parity_factor(f,clock_ms()+10000,work)).to eq(nil)
    expect(work[0]).to eq(0)
    g = pf_input(5,rows + pf_table([2,3,4,5],1))
    out = wassat_parity_factor(g,clock_ms()+10000,i64[4])
    old = wassat_formula_clauses(f)
    fresh = wassat_formula_clauses(out)
    expect(fresh.size).to eq(rows.size+8)
    i = 0
    while i < old.size
      expect(fresh[i].join(" ")).to eq(old[i].join(" "))
      i += 1

  it "retains both sides when the same support forbids both parities" ->
    vars = [1,2,3,4]
    f = pf_input(4,pf_table(vars,0) + pf_table(vars,1))
    out = wassat_parity_factor(f,clock_ms()+10000,i64[4])
    expect(out["nvars"]).to eq(5)
    fresh = wassat_formula_clauses(out)
    word = 0
    while word < 32
      expect(pf_holds?(fresh,word)).to eq(false)
      word += 1

  it "recognizes every mask through width eight and respects the deadline" ->
    vars = [8,6,4,3,5,7,1,2]
    rows = pf_table(vars,1)
    rows.push(rows[0])
    f = pf_input(8,rows)
    expect(wassat_parity_factor(f,clock_ms(),i64[4])).to eq(nil)
    out = wassat_parity_factor(f,clock_ms()+10000,i64[4])
    expect(out["nvars"]).to eq(13)
    expect(out["flat_ncl"]).to eq(24)
    expect(out["flat_nlits"]).to eq(72)

  it "declines narrow or inconsistent input buffers without changing the source" ->
    f = pf_input(4,pf_table([1,2,3,4],1))
    f["flat_lits_bits"] = 32
    expect(wassat_parity_factor(f,clock_ms()+10000,i64[4])).to eq(nil)
    f["flat_lits_bits"] = 64
    f["flat_nlits"] = 31
    expect(wassat_parity_factor(f,clock_ms()+10000,i64[4])).to eq(nil)
    f["flat_nlits"] = 32
    f["flat_offs"][2] = 1
    expect(wassat_parity_factor(f,clock_ms()+10000,i64[4])).to eq(nil)
    expect(f["flat_offs"][2]).to eq(1)
    expect(f["nvars"]).to eq(4)

spec_summary

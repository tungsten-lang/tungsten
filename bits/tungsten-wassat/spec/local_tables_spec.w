use spec
use ../lib/local_tables

# Shuffled parity with a second assertion about the same four wires.
# Equal operands cancel, so wire 2 must equal wire 3.
-> local_table_formula(agree)
  rows = [
    [-4,2,1,3], [-1,4,3,2], [1,4,-3,2], [4,-2,1,3],
    [-1,2,-3,-4], [4,-3,-1,-2], [-3,-4,-2,1], [-2,3,-4,-1],
    [-1,4], [1,-4]
  ]
  rows.push(agree ? [2,-3] : [2,3])
  rows.push(agree ? [-2,3] : [-2,-3])
  lits = i64[40]
  offs = i64[rows.size]
  lens = i64[rows.size]
  pos = 0
  rows.size.times -> (i)
    offs[i] = pos
    lens[i] = rows[i].size
    rows[i].each -> (x)
      lits[pos] = x
      pos += 1
  { "nvars": 4, "flat_ncl": rows.size, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens }

describe "Local truth tables" ->
  it "checks every residual constraint after recovering definitions" ->
    work = i64[11]
    expect(wassat_local_tables(local_table_formula(false),clock_ms()+5000,work)).to eq(true)
    expect(work[1] < 4).to eq(true)
    expect(work[6]).to eq(1)

  it "declines refutation if any word contains a model" ->
    expect(wassat_local_tables(local_table_formula(true),clock_ms()+5000,i64[11])).to eq(false)

  it "rejects repeated variables and an expired budget" ->
    f = local_table_formula(false)
    expect(wassat_local_tables(f,clock_ms()-1,i64[11])).to eq(false)
    f["flat_lits"][0] = 2
    expect(wassat_local_tables(f,clock_ms()+5000,i64[11])).to eq(false)
spec_summary

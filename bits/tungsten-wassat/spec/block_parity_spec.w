use spec
use ../lib/block_parity

# Two selectors, each followed in the binary clauses by restrictions
# to one column from each of two pairs. Each restriction prescribes
# the parity of the two chosen columns. Match corresponding rows
# across selectors with optional exchanges of the two halves.
-> block_example(pattern, omit = -1)
  rows = []
  rules = []
  2.times -> (g)
    base = 16*g+1
    rows.push([base,base+1,base+2,base+3])
    rows.push([base+4,base+5,base+6,base+7])
    selector = []
    4.times -> (j) rules.push([-base-j,-base-4-j])
    8.times -> (k)
      v = base+8+k
      selector.push(v)
      4.times -> (j)
        keep = (k & 1) ^ ((j & 1) & (pattern >> g))
        if keep != j / 2
          rules.push([-v,-base-j])
          rules.push([-v,-base-4-j])
    rows.push(selector)
  2.times -> (r)
    flip = ((pattern >> (r+2)) & 1)*2
    4.times -> (i)
      4.times -> (j)
        rules.push([-1-4*r-i,-17-4*r-j]) if j != (i ^ flip)
  lines = []
  rows.each -> (row) lines.push(row.join(" ")+" 0")
  k = 0
  rules.each -> (row)
    lines.push(row.join(" ")+" 0") unless k == omit
    k += 1
  wassat_parse_cnf_native("p cnf 32 [lines.size]\n"+lines.join("\n")+"\n")

describe "Parity of disjoint rows linked by binary exclusions" ->
  it "closes exactly the inconsistent selector and exchange parities" ->
    16.times -> (pattern)
      work = i64[3]
      f = block_example(pattern)
      result = wassat_block_parity_refute(f,clock_ms()+10000,work)
      expect(work[0]).to eq(2)
      expect(work[1]).to eq(4)
      expect(result).to eq(popcount(pattern)%2 == 1)

  it "requires column exclusions and common support for every alternative" ->
    expect(wassat_block_parity_refute(block_example(1,0),clock_ms()+10000,i64[3])).to eq(false)
    expect(wassat_block_parity_refute(block_example(1,4),clock_ms()+10000,i64[3])).to eq(false)
    expect(wassat_block_parity_refute(block_example(1,73),clock_ms()+10000,i64[3])).to eq(false)

  it "declines overlapping rows, incomplete blocks and expired budgets" ->
    f = block_example(1)
    expect(wassat_block_parity_refute(f,clock_ms()-1,i64[3])).to eq(false)
    f["flat_lits"][4] = 1
    expect(wassat_block_parity_refute(f,clock_ms()+10000,i64[3])).to eq(false)
    f = block_example(1)
    f["flat_ncl"] = 6
    expect(wassat_block_parity_refute(f,clock_ms()+10000,i64[3])).to eq(false)

spec_summary

use spec
use ../lib/assumption_regions
use ../lib/permutation_table

-> permutation_table_fixture(extra)
  clauses = []
  v = 24
  (0...8).each -> (a)
    (a+1...8).each -> (b)
      different = []
      (1..3).each -> (i)
        x = 3*a+i
        y = 3*b+i
        v += 1
        clauses.push([-v,x,y])
        clauses.push([v,-x,y])
        clauses.push([v,x,-y])
        clauses.push([-v,-x,-y])
        different.push(v)
      clauses.push(different)
  wassat_region_flat_input({"nvars": v, "clauses": clauses+extra})

describe "Permutation table proposals" ->
  it "builds a bijection fixing the basis at several widths" ->
    [3,5,7].each -> (width)
      rows = 1 << width
      candidate = nil
      poly = rows+1
      while candidate == nil && poly < 2*rows
        candidate = wassat_table_proposal(width,poly)
        poly += 2
      expect(candidate.size).to eq(rows*width)
      values = []
      (0...rows).each -> (x)
        value = 0
        (0...width).each -> (i)
          value |= 1 << i if candidate[x*width+i] > 0
        expect(value).to eq(x) if (x & (x-1)) == 0
        values.push(value)
      expect(values.sort).to eq((0...rows).to_a)

  it "completes and checks every auxiliary variable" ->
    f = permutation_table_fixture([[4],[-5],[-6]])
    result = wassat_permutation_table_model(f,3,clock_ms()+30000)
    expect(result["lane"]).to eq("permutation_table")
    expect(result["model"].size).to eq(f["nvars"])
    expect(wassat_model_satisfies?(f,result["model"])).to eq(true)

  it "declines an incompatible proposal, a changed pair and an expired budget" ->
    # A bijection can send zero to a nonzero value. The proposal cannot.
    expect(wassat_permutation_table_model(permutation_table_fixture([[1]]),3,clock_ms()+30000)).to eq(nil)
    f = permutation_table_fixture([])
    expect(wassat_permutation_table_model(f,3,0)).to eq(nil)
    f["flat_lits"][1] = -1
    expect(wassat_permutation_table_model(f,3,clock_ms()+30000)).to eq(nil)

spec_summary

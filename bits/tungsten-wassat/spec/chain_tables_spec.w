use spec
use ../lib/chain_tables
use circuit_cone_fixtures

# Encode each forbidden valuation with fresh linking variables. The two
# final clauses are inconsistent if and only if the first bit is true.
-> chain_fixture(width, missing, second = -1)
  rows = []
  nv = width+1
  (1 << width).times -> (code)
    unless code == missing || code == second
      lits = []
      width.times -> (j)
        lits.push((code & (1 << j)) == 0 ? j+1 : 0-j-1)
      nv += 1
      rows.push([lits[0],lits[1],nv])
      j = 2
      while j < width-2
        rows.push([0-nv,lits[j],nv+1])
        nv += 1
        j += 1
      rows.push([0-nv,lits[width-2],lits[width-1]])
  rows.push([-1,width+1])
  rows.push([-1,0-width-1])
  cone_fixture_flat(rows,nv)

describe "Resolvents as small truth tables" ->
  it "forces all bits including a surviving high bit of the sixth input" ->
    [4,5,6].each -> (width)
      work = i64[4]
      mask = (1 << width)-1
      expect(wassat_chain_table_refute(chain_fixture(width,mask),clock_ms()+10000,work)).to eq(true)
      expect(work[0]).to eq(mask)
      expect(work[1]).to eq(width)
      expect(work[3]).to eq(2)

  it "leaves a satisfiable remainder or an incomplete table alone" ->
    expect(wassat_chain_table_refute(chain_fixture(5,4),clock_ms()+10000,i64[4])).to eq(false)
    expect(wassat_chain_table_refute(chain_fixture(5,3,4),clock_ms()+10000,i64[4])).to eq(false)

  it "rejects all valuations only when every pattern has a resolvent" ->
    full = chain_fixture(4,-1)
    expect(wassat_chain_table_refute(full,clock_ms()+10000,i64[4])).to eq(true)
    full["flat_lits"][3] = full["flat_lits"][2]
    expect(wassat_chain_table_refute(full,clock_ms()+10000,i64[4])).to eq(false)
    expect(wassat_chain_table_refute(chain_fixture(4,-1),clock_ms()-1,i64[4])).to eq(false)

  it "separates records with distinct outer tuples in the same slot" ->
    pins = i8[7]
    keys = i32[7]
    masks = i64[1]
    work = i64[4]
    row = i32[4]
    16.times -> (i)
      4.times -> (j) row[j] = (i & (1 << j)) == 0 ? j+1 : 0-j-1
      row[3] = -5 if i == 15
      expect(wassat_chain_table_record(row,4,keys,masks,pins,work)).to eq(true)
    expect(work[2]).to eq(2)
    expect(pins[5]).to eq(0)

spec_summary

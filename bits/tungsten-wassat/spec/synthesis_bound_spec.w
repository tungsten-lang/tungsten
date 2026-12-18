use spec
use ../lib/synthesis_bound
use circuit_cone_fixtures

# Small unrestricted synthesis instance. A pair of selector lists
# chooses one of the ordered pairs of preceding wires at each gate.
-> synthesis_rows(a,b)
  rows = []
  3.times -> (g)
    base = 1+12*g
    left = []; right = []
    (3+g).times -> (i)
      left.push(base+i)
      right.push(base+6+i)
      (i+1).times -> (j) rows.push([-base-6-j,-base-i])
    rows.push(left)
    rows.push(right)
  rows.push([37,38,39])
  rows.push([40,41,42])
  8.times -> (r)
    3.times -> (i)
      pin = 60+8*i+r
      rows.push([(r & (1<<i)) == 0 ? -pin : pin])
    3.times -> (g)
      v = 84+8*g+r
      rows.push([-37-g, (a & (1<<r)) == 0 ? -v : v])
      rows.push([-40-g, (b & (1<<r)) == 0 ? -v : v])
      (3+g).times -> (j)
        j.times -> (i)
          4.times -> (k)
            x = 60+8*i+r; y = 60+8*j+r
            x = -x if k >= 2
            y = -y if (k & 1) != 0
            u = -1-12*g-i; w = -7-12*g-j; t = 43+4*g+k
            rows.push([u,w,x,y,t,-v])
            rows.push([u,w,x,y,-t,v])
  rows

-> synthesis_test(rows)
  wassat_synthesis_bound(cone_fixture_flat(rows,107),clock_ms()+30000,i64[5])

describe "Binary synthesis lower bound" ->
  it "excludes a full adder in three gates" ->
    expect(synthesis_test(synthesis_rows(150,232))).to eq(true)

  it "keeps a three-gate circuit computing parity and the first partial sum" ->
    expect(synthesis_test(synthesis_rows(150,102))).to eq(false)

  it "requires the complete implications and shared function bits" ->
    rows = synthesis_rows(150,232)
    rows[rows.size-1][4] = -43
    expect(synthesis_test(rows)).to eq(false)
    rows = synthesis_rows(150,232)
    rows.pop
    expect(synthesis_test(rows)).to eq(false)
    rows = synthesis_rows(150,232)
    rows[0][0] = 7
    expect(synthesis_test(rows)).to eq(false)

  it "tests distinct cofactors and both free inversions" ->
    work = i64[3]
    work[1] = clock_ms()+30000
    expect(wassat_synth_lower(3,3,105,23,work)).to eq(true)
    expect(wassat_synth_lower(3,5,150,232,work)).to eq(false)
    expect(wassat_synth_lower(3,3,170,232,work)).to eq(false)
    work[1] = clock_ms()-1
    expect(wassat_synth_lower(3,3,150,232,work)).to eq(false)

spec_summary

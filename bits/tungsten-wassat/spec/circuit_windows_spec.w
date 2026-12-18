use spec
use ../lib/circuit_sweep
use circuit_cone_fixtures

describe "Equivalence checks on bounded AND-inverter cones" ->
  it "proves both directions, clearing the local names between windows" ->
    # 4 = a & b, 5 = b & c, 6 = 4 & c, 7 = a & 5.
    node = i64[24]
    args = i64[8]
    [1,2,2,3,4,3,1,5].each_with_index -> (x,i) args[i] = x
    4.times -> (i)
      node[12+3*i] = 1
      node[13+3*i] = 2*i
      node[14+3*i] = 2
    ids = i64[8]
    q = i64[18]
    expect(wassat_window_query(node,args,ids,q,6,7,2,100)).to eq(false)
    expect(wassat_window_query(node,args,ids,q,6,7,8,100)).to eq(true)
    expect(wassat_window_query(node,args,ids,q,6,4,8,100)).to eq(false)
    expect(wassat_window_query(node,args,ids,q,6,-7,8,100)).to eq(false)
    expect(wassat_window_query(node,args,ids,q,7,-7,8,100)).to eq(false)
    8.times -> (i) expect(ids[i]).to eq(0)

  it "requires a proof for every comparison in the reduction tree" ->
    work = i64[3]
    rows = cone_fixture_rows(3)
    f = cone_fixture_flat(rows,15)
    expect(wassat_window_miter(f,clock_ms()+10000,work)).to eq(true)
    expect(work[1]).to eq(3)
    rows[6][1] = 1
    rows[8][1] = -1
    expect(wassat_window_miter(cone_fixture_flat(rows,15),clock_ms()+10000,i64[3])).to eq(false)

  it "declines a rare disagreement, damaged gate and expired deadline" ->
    f = cone_fixture_flat(cone_rare_rows,66)
    expect(wassat_window_miter(f,clock_ms()+30000,i64[3])).to eq(false)
    good = cone_fixture_rows
    expect(wassat_window_miter(cone_fixture_flat(good,7),clock_ms()-1,i64[3])).to eq(false)
    good[2][1] = 1
    expect(wassat_window_miter(cone_fixture_flat(good,7),clock_ms()+10000,i64[3])).to eq(false)

spec_summary

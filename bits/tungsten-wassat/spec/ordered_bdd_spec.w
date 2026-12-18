use spec
use ../lib/ordered_bdd
use circuit_cone_fixtures

# 4 = 2 & !3. 6 = if 2 then !3 else false. The final gate
# witnesses a disagreement between 4 and 6 under an arbitrary pin 5.
-> diagram_rows
  [[1], [-2,3,4], [-4,2], [-4,-3],
   [-6,2,-1], [-6,-2,-3], [6,2,1], [6,-2,3],
   [-7,4,6], [-7,-4,-6], [7,-4,6], [7,4,-6], [7]]

describe "Ordered AND and multiplexer diagrams" ->
  it "checks the disjunction of two signed disagreement cases" ->
    work = i64[6]
    f = cone_fixture_flat(diagram_rows,7)
    expect(wassat_ordered_bdd(f,clock_ms()+10000,work,128)).to eq(true)
    expect(work[4]).to eq(3)
    expect(work[5]).to eq(3)
    f["flat_lits"][f["flat_nlits"]-1] = -7
    expect(wassat_ordered_bdd(f,clock_ms()+10000,work,128)).to eq(false)

  it "preserves a counterexample using a later input" ->
    rows = diagram_rows
    rows[5][2] = 5
    rows[7][2] = -5
    expect(wassat_ordered_bdd(cone_fixture_flat(rows,7),clock_ms()+10000,i64[6],128)).to eq(false)

  it "declines damaged definitions, a full table and an expired deadline" ->
    rows = diagram_rows
    f = cone_fixture_flat(rows,7)
    work = i64[6]
    expect(wassat_ordered_bdd(f,clock_ms()+10000,work,2)).to eq(false)
    expect(work[2]).to eq(1)
    expect(wassat_ordered_bdd(f,clock_ms()-1,work,128)).to eq(false)
    rows[7][2] = -3
    expect(wassat_ordered_bdd(cone_fixture_flat(rows,7),clock_ms()+10000,work,128)).to eq(false)
    rows = diagram_rows
    rows[2][1] = -2
    expect(wassat_ordered_bdd(cone_fixture_flat(rows,7),clock_ms()+10000,work,128)).to eq(false)

spec_summary

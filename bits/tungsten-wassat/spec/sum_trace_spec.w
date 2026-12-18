use spec
use ../lib/sum_trace
use circuit_cone_fixtures

# Each two-bit count is at least two, so all four leaves must be
# true. Resolving on 9 rules out taking 3, 7 and 8 together.
-> sum_trace_rows
  [[-3,1,2],[4,-1],[3,-4,2],[-3,-4,1],[3,4,-2],
   [-7,5,6],[8,-5],[7,-8,6],[-7,-8,5],[7,8,-6],
   [1,2],[1,-2],[5,6],[5,-6],[9,-3,-7],[-9,-8],[-1,-2],[-5,-6]]

-> sum_trace_test(rows, work)
  wassat_sum_refute(cone_fixture_flat(rows,9),clock_ms()+10000,work)

describe "Local sum identities" ->
  it "combines bounded binary counts with a resolved triple" ->
    work = i64[3]
    expect(sum_trace_test(sum_trace_rows,work)).to eq(true)
    expect(work[0]).to eq(2)
    expect(work[1]).to eq(6)
    expect(work[2]).to eq(5)

  it "declines an incomplete half adder" ->
    rows = sum_trace_rows
    rows[1] = [4,-4]
    expect(sum_trace_test(rows,i64[3])).to eq(false)

  it "needs the lower bound on each word" ->
    rows = sum_trace_rows
    rows[13] = [5,-5]
    expect(sum_trace_test(rows,i64[3])).to eq(false)

  it "declines a missing implication or the wrong sign" ->
    rows = sum_trace_rows
    rows[15] = [9,-9]
    expect(sum_trace_test(rows,i64[3])).to eq(false)
    rows[15] = [9,-8]
    expect(sum_trace_test(rows,i64[3])).to eq(false)

  it "does not charge the same occurrence twice" ->
    rows = sum_trace_rows
    rows[14] = [9,-3,-3]
    expect(sum_trace_test(rows,i64[3])).to eq(false)

  it "checks the deadline before indexing" ->
    f = cone_fixture_flat(sum_trace_rows,9)
    expect(wassat_sum_refute(f,clock_ms()-1,i64[3])).to eq(false)

spec_summary

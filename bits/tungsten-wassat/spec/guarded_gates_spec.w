use spec
use ../lib/guarded_gates
use circuit_cone_fixtures

-> guarded_fixture_and(rows, v, a, b)
  rows.push([-a,-b,v])
  rows.push([-v,a])
  rows.push([-v,b])

# 2, 3 and 4 guard nested choices. The fourth control is (5 == 6).
# Complementary implications force both 7 and 8. Requiring !(7 & 8)
# conflicts, while requiring all four controls leaves exactly one case.
-> guarded_fixture(open)
  rows = [[1],[-9,5,-6],[-9,-5,6],[9,5,6],[9,-5,-6]]
  guarded_fixture_and(rows,10,4,-7)
  guarded_fixture_and(rows,11,-4,-8)
  guarded_fixture_and(rows,12,-10,-11)
  guarded_fixture_and(rows,13,3,-12)
  guarded_fixture_and(rows,14,-3,-7)
  guarded_fixture_and(rows,15,-13,-14)
  guarded_fixture_and(rows,16,2,-15)
  rows.push([-16])
  i = 17
  while i <= 23
    selector = i < 22 ? 2 : 9
    guarded_fixture_and(rows,i,i%2 == 0 ? selector : -selector,i < 22 ? -7 : -8)
    rows.push([-i])
    i += 1
  guarded_fixture_and(rows,24,2,3)
  guarded_fixture_and(rows,25,4,9)
  guarded_fixture_and(rows,26,open ? 24 : 7,open ? 25 : 8)
  rows.push([open ? 26 : -26])
  cone_fixture_flat(rows,26)

describe "Guarded circuit equations" ->
  it "requires every cofactor to close" ->
    work = i64[3]
    expect(wassat_guarded_gates(guarded_fixture(false),10,clock_ms()+15000,work)).to eq(true)
    expect(work[0]).to eq(16)
    expect(work[1]).to eq(16)
    expect(wassat_guarded_gates(guarded_fixture(true),10,clock_ms()+15000,work)).to eq(false)
    expect(work[1]).to eq(15)

  it "recognizes a complementary pair only under opposite guards" ->
    gates = i32[39]
    gates[30] = 4; gates[31] = -7
    gates[33] = -4; gates[34] = -8
    gates[36] = -10; gates[37] = -11
    expect(wassat_guard_choices(gates,12,i32[8],i32[8])).to eq(4)
    gates[33] = 4
    expect(wassat_guard_choices(gates,12,i32[8],i32[8])).to eq(0)

  it "propagates cancellation through a repeated XOR" ->
    # Two copies of x XOR y encoded as ANDs with reversed pins.
    # Equating their outputs with different third operands is impossible.
    g = WassatGuardedGates.new(12)
    g.append(5,2,3,0)
    g.append(6,-2,-3,0)
    g.append(7,-5,-6,0)
    g.append(7,2,-3,3)
    g.append(7,4,-2,2)
    g.allocate
    g.reset
    g.merge(3,-4)
    g.step(4)
    g.step(5)
    expect(g.clash).to eq(true)

  it "forces the other pin low on a false AND with a true input" ->
    g = WassatGuardedGates.new(5)
    g.append(4,2,3,0)
    g.allocate
    g.reset
    g.merge(4,-1)
    g.merge(2,1)
    g.step(1)
    expect(g.clash).to eq(false)
    g.merge(3,1)
    expect(g.clash).to eq(true)

  it "compacts signed classes, dropping satisfied clauses and duplicates" ->
    f = cone_fixture_flat([[1,4],[2,3],[-1,3,-2],[-3,-4],[4]],4)
    parent = i32[5]
    parent[1] = 1; parent[2] = 2; parent[3] = -2; parent[4] = 4
    small = i32[10]; starts = i32[6]; work = i64[1]
    n = wassat_guarded_reduce(f["flat_lits"],f["flat_offs"],f["flat_lens"],5,parent,i32[5],small,starts,work)
    expect(n).to eq(3)
    expect(work[0]).to eq(2)
    expect(starts[1]).to eq(1)
    expect(starts[2]).to eq(3)
    expect(starts[3]).to eq(4)
    expect(small[0]).to eq(-1)
    expect(small[1]).to eq(1)
    expect(small[2]).to eq(-2)
    expect(small[3]).to eq(2)

  it "rejects an incomplete gate or an expired query" ->
    f = guarded_fixture(false)
    expect(wassat_guarded_gates(f,10,clock_ms()-1,i64[3])).to eq(false)
    f["flat_lits"][5] = -8
    expect(wassat_guarded_gates(f,10,clock_ms()+1000,i64[3])).to eq(false)

spec_summary

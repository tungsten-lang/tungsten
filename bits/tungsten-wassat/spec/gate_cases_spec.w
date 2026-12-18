use spec
use ../lib/gate_cases
use circuit_cone_fixtures

# The last assertion requires a false gate or the disjunction of two
# pins. A separate assertion on 7 can exclude either or both pins.
-> case_formula(guard, compact = false)
  rows = [[1],[-2,2,4],[-4,2],[-4,-2],
    [2,3,5],[-5,-2],[-5,-3],[5,-1,6],[-6,-5],[-6,1],
    [2,3,7],[-7,-2],[-7,-3],[guard],[4,6,8],[-8,-4],[-8,-6],[-8]]
  f = cone_fixture_flat(rows,8)
  if compact
    lits = i32[f["flat_nlits"]]
    offs = i32[rows.size+1]
    lits.size.times -> (i) lits[i] = f["flat_lits"][i]
    rows.size.times -> (i) offs[i] = f["flat_offs"][i]
    offs[rows.size] = lits.size
    f["flat_lits"] = lits
    f["flat_offs"] = offs
    f["flat_lens"] = i32[0]
    f["flat_lits_bits"] = 32
  f

-> case_literal(x, bits)
  return false if x == 0
  bit = x.abs == 1 || (bits & (1 << (x.abs-2))) != 0
  x > 0 ? bit : !bit

describe "Cases under a circuit disjunction" ->
  it "refutes every case in both flat representations" ->
    [false,true].each -> (compact)
      work = i64[3]
      expect(wassat_gate_cases(case_formula(7,compact),clock_ms()+10000,work)).to eq(true)
      expect(work[0]).to eq(2)
      expect(work[1]).to eq(2)

  it "keeps either surviving branch and declines an expired deadline" ->
    [-2,-3,-7].each -> (guard)
      expect(wassat_gate_cases(case_formula(guard),clock_ms()+10000,i64[3])).to eq(false)
    expect(wassat_gate_cases(case_formula(7),clock_ms()-1,i64[3])).to eq(false)

  it "declines a broken definition and a malformed offset" ->
    f = case_formula(7)
    f["flat_lits"][5] = -3
    expect(wassat_gate_cases(f,clock_ms()+10000,i64[3])).to eq(false)
    f = case_formula(7,true)
    f["flat_offs"][3] += 1
    expect(wassat_gate_cases(f,clock_ms()+10000,i64[3])).to eq(false)

  it "propagates equality and disequality through a complementary mux" ->
    [1,-1].each -> (sign)
      parent = i32[5]; gate = i32[15]; state = i64[2]
      5.times -> (i) parent[i] = i
      gate[12] = 2
      gate[13] = -3
      gate[14] = 3
      parent[4] = sign
      wassat_case_step(gate,parent,4,state)
      expect(wassat_case_find(parent,3)).to eq(-2*sign)

  it "shrinks clauses without losing all-false rows or fabricating conflicts on overflow" ->
    buf = i32[3]
    expect(wassat_case_emit(buf,0,-1,-1,0)).to eq(-1)
    expect(wassat_case_emit(buf,0,2,-2,-1)).to eq(0)
    expect(wassat_case_emit(buf,0,-1,3,3)).to eq(3)
    expect(buf[0]).to eq(3)
    expect(buf[1]).to eq(0)
    expect(wassat_case_emit(buf,3,2,3,4)).to eq(-2)

  it "preserves all valuations of binary and ternary clauses after aliasing" ->
    buf = i32[3]
    pins = [-3,-2,-1,1,2,3]
    pins.each -> (a)
      pins.each -> (b)
        [-3,-2,-1,0,1,2,3].each -> (c)
          rc = wassat_case_emit(buf,0,a,b,c)
          4.times -> (bits)
            before = case_literal(a,bits) || case_literal(b,bits) || case_literal(c,bits)
            after = rc == 0
            if rc == 3
              after = case_literal(buf[0],bits) || case_literal(buf[1],bits) || case_literal(buf[2],bits)
            expect(after).to eq(before)

spec_summary

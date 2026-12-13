use spec
use ../lib/split_adders

# Four-bit odd operands. Encode the first half-sum by its truth table,
# with the three output wires in reverse order. The other operand is
# only needed to identify the two nontriviality clauses.
-> split_adder_example(mode)
  rows = [[4,2,3],[7,6,8]]
  t = 0
  while t < 8
    a = t & 1; b = (t >> 1) & 1; c = (t >> 2) & 1
    value = 1+2*a+b+2*c
    j = 0
    while j < 3
      bit = (value >> j) & 1
      rows.push([a == 0 ? 2 : -2,b == 0 ? 3 : -3,c == 0 ? 4 : -4,bit == 1 ? 17-j : j-17])
      j += 1
    t += 1
  rows.push([-17,18]); rows.push([-16,19])
  rows.push([-15,20]) unless mode == "missing"
  rows.push([-2,-6,15]) if mode == "mixed"
  rows.push([2,3,4,-17]) if mode == "conflict"
  lits = i64[4*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  p = 0; i = 0
  rows.each -> (row)
    offs[i] = p; lens[i] = row.size; i += 1
    row.each -> (x)
      lits[p] = x; p += 1
  part = i8[21]; drop = i64[rows.size]; side = i8[rows.size]; uses = i32[21]
  split = wassat_adder_cut(lits,offs,lens,20,4,part,drop,side,uses)
  return 0 if split == 0
  word = i32[4]; sum = i32[3]
  return 0 if wassat_adder_order(lits,offs,lens,part,side,uses,split,1,word,sum) == 0
  return 0 unless word[1] == 2 && word[2] == 3 && word[3] == 4
  return 0 unless sum[0] == 17 && sum[1] == 16 && sum[2] == 15
  1

describe "Half-sum probe" ->
  it "orders the private query without changing the original literals" ->
    lits = i64[9]; offs = i64[4]; lens = i64[4]; drop = i64[4]
    lits[0] = 4; lits[1] = -2; lits[2] = 3
    lits[3] = 1; lits[4] = -4
    lits[5] = -2; lits[6] = 3
    lits[7] = 3; lits[8] = -1
    offs[1] = 3; offs[2] = 5; offs[3] = 7
    lens[0] = 3; lens[1] = 2; lens[2] = 2; lens[3] = 2
    drop[1] = 1
    rows = wassat_adder_clauses(lits,offs,lens,4,drop)
    expect(rows.size).to eq(3)
    expect(rows[0].size).to eq(2)
    expect(rows[0][0]).to eq(-2); expect(rows[0][1]).to eq(3)
    expect(rows[1][2]).to eq(4); expect(rows[2][0]).to eq(-1)
    expect(lits[0]).to eq(4); expect(lits[7]).to eq(3)

  it "orders a pair of input bits by tracing the carry it generates" ->
    expect(split_adder_example("complete")).to eq(1)

  it "declines a partial cut or a cut mixing the two factors" ->
    expect(split_adder_example("missing")).to eq(0)
    expect(split_adder_example("mixed")).to eq(0)

  it "rejects conflicting outputs in the isolated adder" ->
    expect(split_adder_example("conflict")).to eq(0)

spec_summary

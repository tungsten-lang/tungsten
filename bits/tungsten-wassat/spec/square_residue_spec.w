use spec
use ../lib/wassat

# Two input bits x,y represent x+2y. Its square has bits x,0,
# (xy XOR y),(xy AND y). Compare against 3z+2 or 3z+1.
-> square_fixture(nonresidue)
  rows = [
    [-4,1],[-4,2],[4,-1,-2],
    [-5,4],[-5,2],[5,-4,-2],
    [-6,2,4],[-6,-2,-4],[6,-2,4],[6,2,-4],
    [-7,-3],[7,3]
  ]
  rhs = nonresidue ? [3,7,3,9] : [7,8,3,9]
  lhs = [1,8,6,5]
  i = 0
  while i < 4
    rows.push([-lhs[i],rhs[i]])
    rows.push([lhs[i],-rhs[i]])
    i += 1
  rows.push([-8])
  rows.push([-9])
  rows

-> square_trial(rows,meta)
  lits = i64[4*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  i = 0
  rows.each -> (clause)
    offs[i] = 4*i
    lens[i] = clause.size
    j = 0
    clause.each -> (lit)
      lits[4*i+j] = lit
      j += 1
    i += 1
  wassat_square_refute(lits,offs,lens,9,rows.size,meta)

describe "Square congruences from adder circuits" ->
  it "derives a nonresidue from the original gates" ->
    meta = i64[3]
    expect(square_trial(square_fixture(true),meta)).to eq(true)
    expect([meta[0],meta[1],meta[2]]).to eq([2,3,2])

  it "preserves both squares at residue one" ->
    expect(square_trial(square_fixture(false),i64[3])).to eq(false)

  it "declines a missing gate clause, equivalence or fixed bit" ->
    rows = square_fixture(true)
    i = 0
    while i < rows.size
      copy = []
      j = 0
      while j < rows.size
        copy.push(rows[j]) if j != i
        j += 1
      expect(square_trial(copy,i64[3])).to eq(false)
      i += 1

  it "rejects an unrelated carry and a changed comparison" ->
    rows = square_fixture(true)
    rows[3] = [-5,1]; rows[5] = [5,-1,-2]
    expect(square_trial(rows,i64[3])).to eq(false)
    rows = square_fixture(true)
    rows[12] = [-2,3]; rows[13] = [2,-3]
    expect(square_trial(rows,i64[3])).to eq(false)

  it "checks primes, zero, and every residue of small odd moduli" ->
    p = 3
    while p < 50
      prime = true
      a = 2
      while a < p
        prime = false if p%a == 0
        a += 1
      squares = i8[p]
      a = 0
      while a < p
        squares[(a*a)%p] = 1
        a += 1
      a = 0
      while a < p
        expect(wassat_square_nonresidue(p,a)).to eq(prime && squares[a] == 0)
        a += 1
      p += 2

spec_summary

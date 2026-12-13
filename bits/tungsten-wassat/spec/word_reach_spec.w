use spec
use ../lib/word_reach

# Two slots must contain 0 and 1. A transition can assign 0 to the
# first one. The final slot requires either 0 again, or a 1 produced
# from a previous 0. The free word starts with its low bit set.
-> reach_and(rows,x,y)
  v = 62+rows.size/3
  rows.push([v,-x,-y])
  rows.push([-v,x])
  rows.push([-v,y])
  v

-> reach_fixture(allow)
  rows = []
  units = [1]
  last = 0
  while last < 2
    equal = []
    slot = 0
    while slot < 2
      v = -(2+12*slot)
      j = 1
      while j <= 11
        bit = 2+12*slot+j
        bit = -bit unless j == 11 && last == 1
        v = reach_and(rows,v,bit)
        j += 1
      equal.push(v)
      slot += 1
    units.push(-reach_and(rows,-equal[0],-equal[1]))
    last += 1
  j = 0
  while j < 6
    units.push(-reach_and(rows,26+4*j,27+4*j))
    j += 1
  a = reach_and(rows,61,26)
  b = reach_and(rows,61,-26)
  units.push(-reach_and(rows,-a,-b))
  a = reach_and(rows,-13,34)
  b = reach_and(rows,-13,-34)
  units.push(-reach_and(rows,-a,-b))
  target = reach_and(rows,allow ? 25 : -25,-13)
  a = reach_and(rows,target,42)
  b = reach_and(rows,target,-42)
  units.push(-reach_and(rows,-a,-b))
  units.each -> (u)
    rows.push([u])
  rows

-> reach_trial(rows,m,deadline)
  lits = i64[3*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  i = 0
  rows.each -> (c)
    offs[i] = 3*i
    lens[i] = c.size
    j = 0
    c.each -> (x)
      lits[3*i+j] = x
      j += 1
    i += 1
  wassat_reach_refute(lits,offs,lens,61+(rows.size-12)/3,rows.size,12,m,deadline)

describe "Reachability of required words" ->
  it "blocks every start when no transition can reach one" ->
    m = i64[14]
    expect(reach_trial(reach_fixture(false),m,clock_ms()+60000)).to eq(true)
    expect([m[6],m[7]]).to eq([2048,1])

  it "declines a complete closure" ->
    expect(reach_trial(reach_fixture(true),i64[14],clock_ms()+60000)).to eq(false)

  it "requires all defining clauses, unique values and bounded controls" ->
    rows = reach_fixture(false)
    rows[1] = rows[2]
    expect(reach_trial(rows,i64[14],clock_ms()+60000)).to eq(false)
    rows = reach_fixture(false)
    rows[rows.size-10] = rows[rows.size-11]
    expect(reach_trial(rows,i64[14],clock_ms()+60000)).to eq(false)
    rows = reach_fixture(false)
    rows[rows.size-9] = rows[rows.size-8]
    expect(reach_trial(rows,i64[14],clock_ms()+60000)).to eq(false)

  it "never certifies an interrupted simulation" ->
    m = i64[14]
    expect(wassat_reach_ask(0,0,0,0,i32[4],i32[4],i32[9],i64[24],i64[45],m)).to eq(false)
    expect(m[13]).to eq(1)
    expect(reach_trial(reach_fixture(false),i64[14],0)).to eq(false)

spec_summary

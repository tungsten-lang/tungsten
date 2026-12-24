use spec
use ../lib/periodic_orders

# Three cyclic variables. Demand equality on two edges and
# inequality on the third. A missed absolute pair on the third
# edge must restore that displacement even at a different origin.
-> periodic_triangle(d,omit)
  rows = i32[18*d*d]
  labels = i32[3]
  used = 0
  i = 0
  while i < 3
    labels[i] = i+1
    x = 0
    while x < d
      y = 0
      while y < d
        if (i < 2 && x != y) || (i == 2 && x == y && x != omit)
          rows[used] = i; rows[used+1] = (i+1)%3
          rows[used+2] = x; rows[used+3] = x
          rows[used+4] = y; rows[used+5] = y
          used += 6
        y += 1
      x += 1
    i += 1
  allow = i64[18*d]
  work = i64[4]
  work[0] = clock_ms()+30000
  anchor = wassat_periodic_project(rows,used,labels,3,d,allow,work[0])
  stack = i64[18]
  3.times -> (j)
    stack[2*j] = (1 << d)-1
  stack[2*anchor] = 1
  wassat_periodic_dfs(allow,stack,3,d,0,7,work)

describe "Cyclic order encoding" ->
  it "recognizes a signed path cover but declines a broken chain" ->
    lits = i64[4]; offs = i64[2]; lens = i64[2]; pos = i32[4]
    lits[0] = 3; lits[1] = 1; lits[2] = -1; lits[3] = -2
    offs[1] = 2; lens[0] = 2; lens[1] = 2
    expect(wassat_periodic_chains(lits,offs,lens,3,2,4,pos)).to eq(true)
    expect(pos[3]).to eq(-1)
    expect(pos[2]).to eq(-3)
    expect(wassat_periodic_chains(lits,offs,lens,3,1,4,pos)).to eq(false)

  it "skips a back edge before completing a path" ->
    lits = i64[10]; offs = i64[5]; lens = i64[5]; pos = i32[6]
    5.times -> (i)
      offs[i] = 2*i; lens[i] = 2
    lits[0] = -1; lits[1] = 2
    lits[2] = -2; lits[3] = 1
    lits[4] = -2; lits[5] = 3
    lits[6] = -3; lits[7] = 4
    lits[8] = -4; lits[9] = 5
    expect(wassat_periodic_chains(lits,offs,lens,5,5,6,pos)).to eq(true)
    expect(pos[5]).to eq(5)

  it "requires every shift of a forbidden pair" ->
    expect(periodic_triangle(5,-1)).to eq(-1)
    expect(periodic_triangle(5,3)).to eq(1)

  it "keeps candidates in the high word" ->
    allow = i64[2*2*2*64]
    allow[2*64+1] = 4
    stack = i64[8]; stack[0] = 1; stack[3] = 4
    expect(wassat_periodic_dfs(allow,stack,2,64,0,3,i64[4])).to eq(1)
spec_summary

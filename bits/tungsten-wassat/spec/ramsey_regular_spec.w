use spec
use ../lib/ramsey_regular

# A cycle of five meets the clique exclusions and the counters.
# Decode degree two here to test the premises separately from the
# degree-twelve obstruction. Put the positive clique first.
-> regular_cycle_rows
  rows = [[1,2,3,4,5,6,7,8,9,10]]
  skip = 0
  while skip < 5
    row = []
    i = 0
    edge = 1
    while i < 5
      j = i+1
      while j < 5
        row.push(-edge) if i != skip && j != skip
        edge += 1
        j += 1
      i += 1
    rows.push(row)
    skip += 1
  u = 0
  while u < 5
    edges = []
    v = 0
    while v < 5
      if u != v
        a = u < v ? u : v
        b = u < v ? v : u
        edges.push(a*(9-a)/2+b-a)
      v += 1
    base = 11+10*u
    x = edges[0]
    rows.push([base,-x])
    rows.push([x,-base])
    rows.push([-base-1,x])
    rows.push([-base-1])
    rows.push([-base-2,x])
    rows.push([-base-2])
    t = 1
    while t < 4
      x = edges[t]
      y = base+3*t
      z = y-3
      rows.push([y,-z])
      rows.push([y,-x])
      rows.push([-y,x,z])
      j = 1
      while t < 3 && j <= 2
        rows.push([-z-j,y+j])
        rows.push([-x,-z-j+1,y+j])
        rows.push([-y-j,x,z+j])
        rows.push([-y-j,z+j-1])
        j += 1
      t += 1
    rows.push([x,base+7])
    rows.push([base+6])
    rows.push([-base-8])
    rows.push([-x,-base-7])
    u += 1
  rows

-> regular_cycle_decode(rows)
  lits = i64[10*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  i = 0
  rows.each -> (clause)
    offs[i] = 10*i
    lens[i] = clause.size
    j = 0
    clause.each -> (x)
      lits[10*i+j] = x
      j += 1
    i += 1
  work = i64[6]
  work[0] = clock_ms()+5000
  wassat_regular_decode(lits,offs,lens,60,rows.size,2,work)

describe "Regular Ramsey neighborhoods" ->
  it "accepts both clique families with a counter at each endpoint" ->
    expect(regular_cycle_decode(regular_cycle_rows)).to eq(true)

  it "requires every clique and both implications of the unary thresholds" ->
    rows = regular_cycle_rows
    rows[1] = rows[2]
    expect(regular_cycle_decode(rows)).to eq(false)
    rows = regular_cycle_rows
    rows[13] = rows[12]
    expect(regular_cycle_decode(rows)).to eq(false)
    rows = regular_cycle_rows
    rows[rows.size-1] = rows[rows.size-4]
    expect(regular_cycle_decode(rows)).to eq(false)

  it "rejects a partial search at the deadline" ->
    work = i64[6]
    work[0] = clock_ms()-1
    expect(wassat_regular_obstruction(work)).to eq(false)

  it "exhausts local graphs and rejects every exact degree completion" ->
    work = i64[6]
    work[0] = clock_ms()+300000
    expect(wassat_regular_obstruction(work)).to eq(true)
    expect([work[1],work[3]]).to eq([63,222])

spec_summary

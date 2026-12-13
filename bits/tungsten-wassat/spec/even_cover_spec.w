use spec
use ../lib/even_cover

# At most one of six inputs. Every pair of the first three crossed
# with every pair of the other three must contain a selected input.
-> even_cover_rows
  rows = []
  left = 1
  i = 2
  while i <= 6
    out = i+5
    rows.push([-left,-i])
    rows.push([-out,left,i])
    rows.push([out,-left])
    rows.push([out,-i])
    left = out
    i += 1
  [[1,2],[1,3],[2,3]].each -> (a)
    [[4,5],[4,6],[5,6]].each -> (b)
      rows.push([a[0],a[1],b[0],b[1]])
  rows

-> even_cover_trial(rows,m,deadline)
  lits = i64[4*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  i = 0
  rows.each -> (clause)
    offs[i] = 4*i
    lens[i] = clause.size
    j = 0
    clause.each -> (x)
      lits[4*i+j] = x
      j += 1
    i += 1
  wassat_even_refute(lits,offs,lens,11,rows.size,m,deadline)

describe "Exhaustive cover with an even partition" ->
  it "sums the counter and rules out selecting just one vertex" ->
    m = i64[6]
    expect(even_cover_trial(even_cover_rows,m,clock_ms()+5000)).to eq(true)
    expect([m[0],m[1]]).to eq([6,1])

  it "charges slack when a comparator permits two selected inputs" ->
    rows = even_cover_rows
    rows[0] = [-1,2]
    m = i64[6]
    expect(even_cover_trial(rows,m,clock_ms()+5000)).to eq(false)
    expect(m[1]).to eq(2)

  it "charges consecutive truncated ANDs separately" ->
    # x1+x2 <= 1+x5, x5+x3 <= 1+x6, x6+x4 <= 1.
    rows = [[5,-1,-2],[-5,1],[-5,2],[6,-5,-3],[-6,5],[-6,3],[-6,-4],[1,2,3,4]]
    m = i64[6]
    expect(even_cover_trial(rows,m,clock_ms()+5000)).to eq(false)
    expect([m[0],m[1]]).to eq([4,3])

  it "finds a possible cover when every edge contains one vertex" ->
    rows = even_cover_rows
    i = 26
    while i < 29
      rows[i] = rows[i-6]
      i += 1
    expect(even_cover_trial(rows,i64[6],clock_ms()+5000)).to eq(false)

  it "declines a foreign wire, repeated vertex, or expired search" ->
    rows = even_cover_rows
    rows[2] = [7,-3]
    expect(even_cover_trial(rows,i64[6],clock_ms()+5000)).to eq(false)
    rows = even_cover_rows
    rows[20] = [1,1,4,5]
    expect(even_cover_trial(rows,i64[6],clock_ms()+5000)).to eq(false)
    expect(even_cover_trial(even_cover_rows,i64[6],clock_ms()-1)).to eq(false)

  it "checks both monochromatic and mixed edges against exhaustive subsets" ->
    edges = i64[6]
    edges[0] = 15; edges[1] = 240
    edges[2] = 51; edges[3] = 204
    edges[4] = 85; edges[5] = 170
    best = 8
    x = 0
    while x < 256
      j = 0
      while j < edges.size && (edges[j] & x) != 0
        j += 1
      best = popcount(x) if j == edges.size && popcount(x) < best
      x += 1
    m = i64[6]
    m[0] = 8; m[4] = clock_ms()+5000
    m[1] = best-1
    expect(wassat_even_impossible(edges,255,m)).to eq(true)
    m[1] = best
    expect(wassat_even_impossible(edges,255,m)).to eq(false)

spec_summary

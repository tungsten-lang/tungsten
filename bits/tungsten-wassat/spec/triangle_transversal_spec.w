use spec
use ../lib/triangle_transversal

# On five vertices, a square-free union of triangles covering every
# vertex consists of two triangles with a common vertex. The last
# five clauses each require a triangle missing a particular vertex.
-> transversal_example(duplicate)
  rows = [
    [-2,-4,-3,-5], [-1,-4,-3,-6], [-1,-2,-5,-6],
    [-2,-7,-3,-8], [-1,-7,-3,-9], [-1,-2,-8,-9],
    [-4,-7,-5,-8], [-1,-7,-5,-10], [-1,-4,-8,-10],
    [-4,-7,-6,-9], [-2,-7,-6,-10], [-2,-4,-9,-10],
    [-5,-8,-6,-9], [-3,-8,-6,-10], [-3,-5,-9,-10]
  ]
  triangles = [[1,2,3],[1,4,5],[1,7,8],[2,4,6],[2,7,9],
               [4,7,10],[3,5,6],[3,8,9],[5,8,10],[6,9,10]]
  t = 11
  triangles.each -> (edges)
    edges.each -> (e) rows.push([0-t,e])
    t += 1
  rows.push([11,12,13,14,15,16])
  rows.push([11,12,13,17,18,19])
  rows.push([11,14,15,17,18,20])
  rows.push([12,14,16,17,19,20])
  rows.push([13,15,16,18,19,20])
  rows.push([17,18,19,20])
  rows.push([14,15,16,20])
  rows.push([12,13,16,19])
  rows.push([11,13,15,18])
  rows.push([11,12,14,17])
  lits = i64[180]
  offs = i64[rows.size]
  lens = i64[rows.size]
  pos = 0
  rows.size.times -> (i)
    row = rows[i == duplicate ? i-1 : i]
    offs[i] = pos
    lens[i] = row.size
    row.each -> (x)
      lits[pos] = x
      pos += 1
  { "flat_lits": lits, "flat_offs": offs, "flat_lens": lens, "flat_ncl": rows.size }

describe "Square-free graphs with forbidden triangle transversals" ->
  it "refutes the checked five-vertex clauses" ->
    work = i64[6]
    expect(wassat_triangle_transversal(transversal_example(-1),0,work)).to eq(true)
    expect(work[3]).to eq(1)
    expect(work[1] > 0).to eq(true)

  it "requires complete squares, triangle implications, coverage and exclusions" ->
    [1,16,46,54].each -> (row)
      expect(wassat_triangle_transversal(transversal_example(row),0,i64[6])).to eq(false)

  it "considers disconnected pairs of triangles" ->
    work = i64[6]
    work[2] = 63
    work[3] = 1
    work[4] = 1
    expect(wassat_tt_extend(i64[6],i64[36],0,6,0,0,1,2,work)).to eq(false)
    work[3] = 2
    expect(wassat_tt_extend(i64[6],i64[36],0,6,0,0,1,2,work)).to eq(true)

  it "declines a search past its deadline" ->
    expect(wassat_triangle_transversal(transversal_example(-1),clock_ms()-1,i64[6])).to eq(false)

spec_summary

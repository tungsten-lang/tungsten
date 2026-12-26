use spec
use ../lib/paired_cover

# Two cycles of four rows. Opposite pairs either agree or cross.
-> paired_example(cross,omit)
  rows = [[1,2,7,8],[1,2,3,4],[3,4,5,6],[5,6,7,8]]
  if cross
    rows.push([1,2,5,6])
    rows.push([1,2,3,4])
    rows.push([3,4,7,8])
    rows.push([5,6,7,8])
  else
    4.times -> (i) rows.push(rows[i])
  count = rows.size
  count.times -> (i)
    row = rows[i]
    4.times -> (j)
      j.times -> (k)
        x = row[k]
        y = row[j]
        rows.push([0-x,0-y]) unless omit && x == 1 && y == 2
  lits = i64[2*rows.size+16]
  offs = i64[rows.size]
  lens = i64[rows.size]
  pos = 0
  rows.size.times -> (i)
    offs[i] = pos
    lens[i] = rows[i].size
    rows[i].each -> (x)
      lits[pos] = x
      pos += 1
  { "nvars": 8, "flat_ncl": rows.size, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens }

describe "Paired exactly-one cover" ->
  it "chooses a common pair of opposite groups" ->
    r = wassat_paired_cover(paired_example(false,false),clock_ms()+10000,i64[2])
    expect(r["status"]).to eq(1)
    expect(r["model"][0]).to eq(1)
    expect(r["model"][4]).to eq(5)

  it "refutes incompatible orientations" ->
    r = wassat_paired_cover(paired_example(true,false),clock_ms()+10000,i64[2])
    expect(r["status"]).to eq(-1)

  it "requires all pair exclusions within a row" ->
    r = wassat_paired_cover(paired_example(true,true),clock_ms()+10000,i64[2])
    expect(r == nil).to eq(true)

  it "reports an expired search as inconclusive" ->
    r = wassat_paired_cover(paired_example(true,false),clock_ms()-1,i64[2])
    expect(r["status"]).to eq(0)

spec_summary

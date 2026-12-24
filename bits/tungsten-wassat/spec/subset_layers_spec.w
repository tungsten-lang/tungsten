use spec
use ../lib/subset_layers

-> layer_example(omit,reuse)
  # The first branch is impossible. Continuing from the second
  # requires variables 2 and 3 as well as variable 1.
  rows = [[1,9],[-1,10],[-9],[-10,2,11],[-10,-2,12],[-11],
          [-12,3,13],[-12,-3,14],[-13]]
  if reuse
    rows[6] = [-12,2,13]
    rows[7] = [-12,-2,14]
  8.times -> (x)
    x.times -> (y)
      if popcount(x & (7 ^ y)) <= 1 && popcount(y & (7 ^ x)) <= 1
        rows.push([0-x-1,0-y-1]) unless omit && x == 4 && y == 1
  lits = i64[3*rows.size]
  offs = i64[rows.size]
  lens = i64[rows.size]
  p = 0
  rows.size.times -> (i)
    offs[i] = p
    lens[i] = rows[i].size
    rows[i].each -> (x)
      lits[p] = x
      p += 1
  { "nvars": 14, "flat_ncl": rows.size, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens }

describe "Subset layers" ->
  it "separates the ordered demand from the shadow bound" ->
    work = i64[3]
    expect(wassat_subset_layers(layer_example(false,false),work)).to eq(true)
    expect(work[1]).to eq(2)
    expect(work[2]).to eq(3)

  it "requires all exchanges and never charges a repeated decision twice" ->
    expect(wassat_subset_layers(layer_example(true,false),i64[3])).to eq(false)
    expect(wassat_subset_layers(layer_example(false,true),i64[3])).to eq(false)

  it "counts singletons at an even matching and misses at an odd matching" ->
    expect(wassat_layer_pair(9,3,4,10)).to eq(false)
    expect(wassat_layer_pair(9,3,4,9)).to eq(true)
    expect(wassat_layer_triple(9,4,4,10,18)).to eq(false)
    expect(wassat_layer_triple(9,4,2,10,18)).to eq(true)
    expect(wassat_layer_bound(5)).to eq(6)

  it "only charges a completion when the section bounds justify it" ->
    expect(wassat_layer_completion_ok(5,28,34)).to eq(true)
    expect(wassat_layer_completion_ok(4,29,34)).to eq(false)
    expect(wassat_layer_completion_ok(0,32,34)).to eq(true)
    expect(wassat_layer_completion_ok(4,28,35)).to eq(false)
    expect(wassat_layer_completion_ok(4,26,36)).to eq(true)
spec_summary

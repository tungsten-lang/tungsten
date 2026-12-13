use spec
use ../lib/tensor_rank

describe "Low rank binary tensors" ->
  it "eliminates repeated and dependent matrix rows over GF(2)" ->
    pivots = i64[3]
    expect(wassat_tensor_rank(0,3,pivots)).to eq(0)
    expect(wassat_tensor_rank(7+7*8,3,pivots)).to eq(1)
    expect(wassat_tensor_rank(3+5*8+6*64,3,pivots)).to eq(2)
    expect(wassat_tensor_rank(1+2*8+4*64,3,pivots)).to eq(3)

  it "maps shared corrections back to the original slices and pads in lexical order" ->
    dims = i64[8]
    dims[0] = 4
    dims[1] = 6
    dims[3] = 2
    dims[4] = 2
    dims[5] = 2
    sums = i64[4]
    sums[1] = 9
    sums[2] = 1
    sums[3] = sums[1]^sums[2]
    ranks = i64[4]
    ranks[1] = 2
    ranks[2] = 1
    ranks[3] = 1
    rows = i64[2]
    inverse = i64[4]
    rng = i64[1]
    rng[0] = 1
    words = i64[4]
    wassat_tensor_basis(dims,sums,ranks,rows,inverse,rng)
    expect(wassat_tensor_trial(dims,rows,inverse,words,rng,clock_ms()-1)).to eq(false)
    expect(wassat_tensor_trial(dims,rows,inverse,words,rng,clock_ms()+10000)).to eq(true)
    expect(dims[6]).to eq(2)
    expect(words[1]).to eq(0)
    expect(words[2] < words[3]).to eq(true)
    i = 0
    while i < 8
      bit = 0
      j = 0
      while j < 4
        w = words[j]
        bit ^= (w >> (5-i/4)) & (w >> (3-(i/2)%2)) & (w >> (1-i%2)) & 1
        j += 1
      expect(bit).to eq((sums[1+i/4] >> (i%4)) & 1)
      i += 1

spec_summary

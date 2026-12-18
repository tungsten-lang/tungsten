use spec
use ../lib/layered_triples

describe "Split-end pyramid rings" ->
  it "enumerates both inner axes, placing one end on each" ->
    n = 7
    axes = i32[56]
    count = 5*5*120*120*6*6
    [0,1,36,1000,count-1].each -> (rank)
      expect(wassat_ring_split_axes(n,axes,rank)).to eq(true)
      2.times -> (side)
        start = side*28
        mask = 0
        5.times -> (i) mask |= 1<<axes[start+8+i]
        expect((mask & 65)).to eq(1<<(side*6))
        mask = 0
        3.times -> (i) mask |= 1<<axes[start+16+i]
        expect(mask).to eq(34+(1<<(side*6)))
    expect(wassat_ring_split_axes(n,axes,count)).to eq(false)
    expect(wassat_ring_split_axes(5,axes,0)).to eq(false)

  it "preserves the fixed perimeter and the triples under reflection" ->
    n = 7
    axes = i32[56]
    grid = i32[49]
    expect(wassat_ring_split_axes(n,axes,0)).to eq(true)
    7.times -> (i)
      7.times -> (j) grid[7*i+j] = j
    grid[8] = 6
    grid[40] = 3
    axes[24] = 6
    axes[52] = 0
    expect(wassat_ring_first_use(n,axes,grid)).to eq(true)
    7.times -> (i)
      expect(axes[i]).to eq(i)
      expect(axes[28+i]).to eq(i)
      expect(grid[i]).to eq(i)
      expect(grid[42+i]).to eq(i)
      expect(grid[7*i]).to eq(0)
      expect(grid[7*i+6]).to eq(6)
    expect(grid[8]).to eq(0)
    expect(axes[24]).to eq(0)
    expect(axes[52]).to eq(6)

  it "leaves an incompatible order untouched" ->
    axes = i32[56]
    grid = i32[49]
    49.times -> (i) grid[i] = 3
    expect(wassat_ring_first_use(7,axes,grid)).to eq(false)
    expect(grid[8]).to eq(3)

describe "Fixed-center pyramid rings" ->
  it "varies the off-center entries independently of the prefix" ->
    axes = i32[56]
    used = i32[134]
    codes = wassat_layer_codes(7)
    stride = 24*24*24*2*2
    [0,1,24,576,1000,stride-1].each -> (rank)
      expect(wassat_ring_center_axes(7,axes,2,rank)).to eq(true)
      expect(wassat_ring_center_prefix(7,axes,codes,used)).to eq(3)
      expect(axes[3]).to eq(1)
      expect(axes[31]).to eq(2)
      mask = 0
      7.times -> (i) mask |= 1<<axes[i]
      expect(mask).to eq(127)
    expect(wassat_ring_center_axes(7,axes,2,stride)).to eq(false)
    expect(wassat_ring_center_axes(7,axes,4*9*25*9,0)).to eq(false)
    expect(wassat_ring_center_axes(5,axes,0,0)).to eq(false)

  it "prunes a repeated triple or a skipped label before exact cover" ->
    axes = i32[56]
    used = i32[134]
    codes = wassat_layer_codes(7)
    expect(wassat_ring_center_axes(7,axes,2,0)).to eq(true)
    axes[10] = axes[38]
    expect(wassat_ring_center_prefix(7,axes,codes,used)).to eq(-1)
    axes[10] = 5
    expect(wassat_ring_center_prefix(7,axes,codes,used)).to eq(-1)

  it "admits repeated labels on the inner axes for a third vertical label" ->
    axes = i32[56]
    used = i32[134]
    codes = wassat_layer_codes(7)
    expect(wassat_ring_center_axes(7,axes,0,0,2)).to eq(true)
    expect(wassat_ring_center_prefix(7,axes,codes,used,2)).to eq(6)
    expect(axes[3]).to eq(0)
    expect(axes[31]).to eq(1)
    2.times -> (side)
      start = side*28
      zero = 0
      middle = 0
      5.times -> (i)
        zero += 1 if axes[start+8+i] == 0
      3.times -> (i)
        middle += 1 if axes[start+16+i] == 3
      expect(zero).to eq(1)
      expect(middle).to eq(2)
    expect(wassat_ring_center_axes(7,axes,8*25*9,0,2)).to eq(false)
    expect(wassat_ring_center_axes(7,axes,0,0,1)).to eq(false)

spec_summary

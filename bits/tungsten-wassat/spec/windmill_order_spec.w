use spec
use ../lib/windmill_order
use ../lib/windmill_decode

# The implications are deliberately out of order. The last two clauses
# leave an exclusive choice for the residual solver.
-> order_test_formula(compact)
  lits = compact ? i32[9] : i64[9]
  offs = compact ? i32[6] : i64[6]
  lens = compact ? i32[0] : i64[5]
  raw = [-2,3,-1,2,1,4,5,-4,-5]
  starts = [0,2,4,5,7,9]
  i = 0
  while i < 9
    lits[i] = raw[i]
    i += 1
  i = 0
  while i < 6
    offs[i] = starts[i]
    lens[i] = starts[i+1]-starts[i] if !compact && i < 5
    i += 1
  {"nvars": 5, "flat_ncl": 5, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens,
   "flat_lits_bits": compact ? 32 : 64, "offs_sentinel": true}

-> orbit_test_modes
  modes = i32[12]
  i = 0
  while i < 12
    modes[i] = (i%4 == 2) != (i / 4 == 1) ? -5 : 5
    i += 1
  modes

-> orbit_test_meta
  m = i64[25]
  m[0] = 33
  m[1] = 12
  m[2] = 3
  m[4] = clock_ms()+10000
  m

# Independent check of the proposed line memberships. No pair crosses
# twice, successive lines share the median, and every point has an
# image with its membership rotated by one sector.
-> orbit_test_valid(blocks)
  words = i64[33]
  pairs = i8[33*33]
  d = 0
  while d < 12
    shared = 0
    i = 0
    while i < 5
      x = blocks[12*d+i]
      return false if x < 0 || x >= 33
      words[x] |= 1<<d
      j = 0
      while j < i
        y = blocks[12*d+j]
        return false if y >= x || pairs[x*33+y] != 0
        pairs[x*33+y] = 1
        j += 1
      j = 0
      while j < 5
        shared += 1 if x == blocks[12*((d+1)%12)+j]
        j += 1
      i += 1
    return false if shared != 1
    d += 1
  i = 0
  while i < 33
    return false if words[i] == 0
    rotated = ((words[i]<<4) & 4095) | (words[i] >> 8)
    j = 0
    while j < 33 && words[j] != rotated
      j += 1
    return false if j == 33
    i += 1
  true

describe "Allowable sequence search" ->
  it "requires one change in the known order at a shared row" ->
    tracks = i64[16]
    rank = i8[10]
    tracks[2] = 4
    tracks[3] = 3
    tracks[4] = 24
    tracks[10] = 4
    tracks[11] = 24
    tracks[12] = 3
    rank[7] = 2
    expect(wassat_track_compatible(tracks,rank,5,0,1)).to eq(true)
    expect(wassat_track_compatible(tracks,rank,5,1,0)).to eq(true)
    rank[2] = 3
    expect(wassat_track_compatible(tracks,rank,5,0,1)).to eq(false)
    rank[2] = 1
    tracks[2] = 5
    tracks[10] = 5
    expect(wassat_track_compatible(tracks,rank,5,0,1)).to eq(false)
    tracks[2] = 0
    tracks[10] = 0
    expect(wassat_track_compatible(tracks,rank,5,0,1)).to eq(true)
    tracks[3] = 11
    tracks[4] = 20
    tracks[11] = 20
    tracks[12] = 11
    expect(wassat_track_compatible(tracks,rank,5,0,1)).to eq(false)

  it "removes tracks whose only compatible witness was itself removed" ->
    # A, B, C and AB. B needs a thin row that C uses at full width.
    # Once B is removed, A loses its only disjoint way to cover B.
    m = i64[12]
    m[1] = 5
    m[4] = clock_ms()+10000
    m[6] = 1
    m[7] = 3
    m[9] = 4
    tracks = i64[32]
    tracks[0] = 1
    tracks[8] = 2
    tracks[13] = 1
    tracks[16] = 4
    tracks[22] = 1
    tracks[24] = 3
    live = i32[4]
    counts = i32[3]
    i = 0
    while i < 4
      live[i] = i
      wassat_track_count(counts,0,tracks[8*i],0)
      i += 1
    expect(wassat_track_filter(m,tracks,i8[20],live,counts,7,0)).to eq(2)
    expect(live[0]).to eq(2)
    expect(live[1]).to eq(3)
    expect(counts[0]+counts[1]+counts[2]).to eq(3)
    m[4] = clock_ms()-1
    m[9] = 2
    expect(wassat_track_filter(m,tracks,i8[20],live,counts,7,0)).to eq(0)
    expect(m[5]).to eq(1)

  it "covers chains on both sides of a word boundary with an odd-row budget" ->
    m = i64[12]
    m[1] = 5
    m[4] = clock_ms()+10000
    m[7] = 64
    m[9] = 3
    parts = i32[5*64]
    tracks = i64[24]
    rank = i8[15]
    tracks[0] = 1<<61
    tracks[5] = 2
    tracks[9] = 3
    tracks[14] = 2
    tracks[17] = 3
    tracks[23] = 2
    live = i32[12]
    live[1] = 1
    live[2] = 2
    counts = i32[64*4]
    counts[61] = 1
    counts[62] = 2
    counts[63] = 2
    picks = i32[3]
    expect(wassat_track_cover(m,parts,tracks,rank,live,counts,picks,0,3,1<<61,3,2,0)).to eq(false)
    expect(wassat_track_cover(m,parts,tracks,rank,live,counts,picks,0,3,1<<61,3,0,1)).to eq(false)
    expect(wassat_track_cover(m,parts,tracks,rank,live,counts,picks,0,3,1<<61,3,2,1)).to eq(true)
    expect(m[10]).to eq(2)
    expect(picks[1]).to eq(2)

  it "gathers the chosen points, reverses them and skips previously crossed pairs" ->
    order = i32[14]
    i = 0
    while i < 7
      order[i] = i
      i += 1
    expect(wassat_order_reverse(order,0,7,31,3,1)).to eq(4)
    expect(order[7]).to eq(4)
    expect(order[10]).to eq(1)
    expect(order[13]).to eq(6)
    records = i64[9]
    expect(wassat_order_records(order,10,-1,3,records,0)).to eq(0)
    expect(wassat_order_records(order,10,1,3,records,0)).to eq(2)
    expect(records[0]).to eq(32)
    expect(records[1]).to eq(64)

  it "finds a three-sector sequence without prescribed point labels" ->
    m = orbit_test_meta
    blocks = i32[144]
    expect(wassat_orbit_trial(m,orbit_test_modes,blocks)).to eq(true)
    expect(orbit_test_valid(blocks)).to eq(true)
    blocks[1] = blocks[0]
    expect(orbit_test_valid(blocks)).to eq(false)

  it "declines an inconsistent sector or an expired search" ->
    m = orbit_test_meta
    widths = orbit_test_modes
    widths[4] = widths[0]
    expect(wassat_orbit_trial(m,widths,i32[144])).to eq(false)
    m[4] = clock_ms()-1
    expect(wassat_orbit_trial(m,orbit_test_modes,i32[144])).to eq(false)
    expect(m[5]).to eq(1)
    expect(wassat_order_trial(15,6,2,0,0,i64[6],i64[6],i64[2],clock_ms()-1)).to eq(false)

  it "propagates the proposal and lifts an exclusive choice in both clause layouts" ->
    [false,true].each -> (compact)
      f = order_test_formula(compact)
      model = wassat_residual_model(f,i8[6],clock_ms()+10000)
      expect(model != nil).to eq(true)
      expect(model[0]).to eq(1)
      expect(model[1]).to eq(2)
      expect(model[2]).to eq(3)
      expect((model[3] > 0) != (model[4] > 0)).to eq(true)
      bad = i8[6]
      bad[3] = -1
      expect(wassat_residual_model(f,bad,clock_ms()+10000) == nil).to eq(true)

  it "rolls back a new point and its rotated equalities" ->
    parent = i32[6]
    labels = i32[6]
    first = i32[2]
    changes = i32[12]
    images = i32[18]
    rows = i64[6]
    first[0] = -1
    i = 0
    while i < 6
      parent[i] = i
      labels[i] = -1
      rows[i] = 1<<i
      j = 0
      while j < 3
        images[3*i+j] = (i+2*j)%6
        j += 1
      i += 1
    expect(wassat_orbit_assign(parent,labels,first,rows,changes,images,3,0,0)).to eq(true)
    expect(wassat_orbit_assign(parent,labels,first,rows,changes,images,3,1,0)).to eq(true)
    expect(rows[4]).to eq(48)
    wassat_orbit_undo(parent,labels,first,rows,changes,0)
    expect(first[0]).to eq(-1)
    expect(labels[0]).to eq(-1)
    expect(rows[4]).to eq(16)
    expect(parent[5]).to eq(5)

spec_summary

use spec
use ../lib/solver

# Two surviving clauses separated by dead input slots. Moving the first
# survivor overlaps its old body, so retaining literal order matters.
-> reduction_storage_fixture(remap)
  cm = i32[8]
  alive = i8[4]
  ar = i32[16]
  lbd = i32[4]
  used = i32[4]
  gid = remap ? i64[4] : i64[1]
  rsn = i32[5]
  state = i64[70]
  clauses = [[-1], [1, 2, 3, 4], [2], [-3, 4]]
  pos = 0
  ci = 0
  clauses.each -> (c)
    wassat_hdr_put(ar, pos, ci, c.size)
    pos += 2
    cm[2 * ci] = pos
    cm[2 * ci + 1] = c.size
    c.each -> (lit)
      ar[pos] = lit
      pos += 1
    ci += 1
  alive[1] = 1
  alive[3] = 1
  lbd[1] = 4
  lbd[3] = 8
  used[1] = 41
  used[3] = 43
  gid[0] = 77
  rsn[0] = -1
  rsn[1] = 1
  rsn[2] = 3
  rsn[3] = 2
  rsn[4] = -1
  [cm, alive, ar, lbd, used, gid, rsn, state]

# The first clause shares a watch with a newly dead clause. The last
# survivor must move over two deletions, a binary and an old tombstone.
-> reduction_watch_fixture(sparse)
  clauses = [[1, -2, 3], [-2, 4, 5], [], [1, -4, 2], [-3, 4], [6, -4, 3], [1, -4, 6]]
  cm = i32[14]
  alive = i8[7]
  ar = i32[36]
  pos = 0
  ci = 0
  clauses.each -> (c)
    cm[2 * ci] = -1
    if c.size > 0
      alive[ci] = 1
      wassat_hdr_put(ar, pos, ci, c.size)
      pos += 2
      cm[2 * ci] = pos
      cm[2 * ci + 1] = c.size
      c.each -> (lit)
        ar[pos] = lit
        pos += 1
    ci += 1
  wd = i32[64]
  wp = i64[48]
  ws = i64[14]
  ws[1] = wp.size
  wassat_ws_rebuild(cm, alive, ar, wd, wp, ws, 7, 16)
  alive[1] = 0
  alive[5] = 0
  wassat_reduce_stamp_stx_from(cm, alive, ar, 7, 1, 5)
  if sparse
    touched = i64[12]
    count = wassat_ws_flush_sparse(ar, wd, wp, cm, touched, 1, 7, 5)
    expect(count).to eq(5)
  else
    wassat_ws_flush_learned(ar, wd, wp, 16, 5)
  entries = []
  i = 0
  while i < 16
    j = 0
    expect(wd[4 * i + 1] >= 0).to eq(true)
    while j < wd[4 * i + 1]
      word = wp[wd[4 * i] + j] ## i64
      entries.push([i, word >> 32, word & 4294967295])
      j += 1
    i += 1
  entries

describe "Wassat reduction storage" ->
  it "remaps each touched list once including watches on newly dead clauses" ->
    entries = reduction_watch_fixture(true)
    expect(entries).to eq(reduction_watch_fixture(false))
    expect(entries).to eq([[2, 2, 5], [2, 7, 9], [2, 16, 9], [5, 2, 2], [9, 7, 2], [9, 16, 2]])

  it "retains ordered clause bodies and remaps root reasons through dead slots" ->
    f = reduction_storage_fixture(true)
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 1)
    cm = f[0]
    ar = f[2]
    expect([cm[0], cm[1], cm[2], cm[3]]).to eq([2, 4, 8, 2])
    expect([ar[0], ar[1], ar[2], ar[3], ar[4], ar[5], ar[6], ar[7], ar[8], ar[9]]).to eq([0, 4, 1, 2, 3, 4, 1, 2, -3, 4])
    expect([f[5][0], f[5][1], f[5][2], f[5][3]]).to eq([-1, 0, -1, 1])
    expect([f[6][1], f[6][2], f[6][3], f[6][4]]).to eq([0, 1, -1, -1])
    expect([f[3][0], f[3][1], f[4][0], f[4][1]]).to eq([4, 8, 41, 43])
    expect([f[4][2], f[4][3]]).to eq([0, 0])
    expect([f[7][64], f[7][65], f[7][66], f[7][67], f[7][68], f[7][69]]).to eq([10, 2, 4, 10, 2, 3])

  it "keeps clause indices and reasons when the map is a one-word sentinel" ->
    f = reduction_storage_fixture(false)
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 0)
    expect([f[0][1], f[0][2], f[0][3], f[0][5], f[0][6], f[0][7]]).to eq([0, 2, 4, 0, 8, 2])
    expect([f[2][0], f[2][1], f[2][6], f[2][7]]).to eq([1, 4, 3, 2])
    expect([f[6][1], f[6][2], f[6][3], f[6][4], f[5][0]]).to eq([1, 3, 2, -1, 77])
    expect([f[7][64], f[7][65], f[7][66], f[7][67], f[7][68], f[7][69]]).to eq([10, 2, 4, 10, 0, 0])

  it "leaves a surviving prefix in place and moves only the following bodies" ->
    f = reduction_storage_fixture(true)
    f[1][0] = 1
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 1)
    expect([f[0][0], f[0][1], f[0][2], f[0][3], f[0][4], f[0][5]]).to eq([2, 1, 5, 4, 11, 2])
    expect([f[2][0], f[2][1], f[2][2], f[2][3], f[2][4], f[2][9], f[2][10], f[2][11], f[2][12]]).to eq([0, 1, -1, 1, 4, 2, 2, -3, 4])
    expect([f[5][0], f[5][1], f[5][2], f[5][3]]).to eq([0, 1, -1, 2])
    expect([f[7][64], f[7][65], f[7][66], f[7][67]]).to eq([13, 3, 4, 4])

  it "can compact the already renumbered database again" ->
    f = reduction_storage_fixture(true)
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 1)
    f[1][0] = 0
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 2, 4, 1)
    expect([f[0][0], f[0][1], f[2][0], f[2][1], f[2][2], f[2][3]]).to eq([2, 2, 0, 2, -3, 4])
    expect([f[3][0], f[4][0], f[6][1], f[6][2], f[6][3], f[6][4]]).to eq([8, 43, -1, 0, -1, -1])
    expect([f[7][64], f[7][65], f[7][66], f[7][67], f[7][68], f[7][69]]).to eq([4, 1, 6, 14, 3, 5])

  it "preserves all live data when every index maps to itself" ->
    f = reduction_storage_fixture(true)
    f[1][0] = 1
    f[1][2] = 1
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 1)
    expect([f[0][0], f[0][2], f[0][4], f[0][6]]).to eq([2, 5, 11, 14])
    expect([f[2][0], f[2][1], f[2][3], f[2][4], f[2][9], f[2][10], f[2][12], f[2][13]]).to eq([0, 1, 1, 4, 2, 1, 3, 2])
    expect([f[5][0], f[5][1], f[5][2], f[5][3]]).to eq([0, 1, 2, 3])
    expect([f[6][1], f[6][2], f[6][3], f[6][4]]).to eq([1, 3, 2, -1])
    expect([f[7][64], f[7][65], f[7][66], f[7][67]]).to eq([16, 4, 4, 0])

  it "turns reasons into root facts when every clause is removed" ->
    f = reduction_storage_fixture(true)
    f[1][1] = 0
    f[1][3] = 0
    wassat_reduce_compact(f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], 4, 4, 1)
    expect([f[0][1], f[0][3], f[0][5], f[0][7]]).to eq([0, 0, 0, 0])
    expect([f[6][1], f[6][2], f[6][3], f[6][4]]).to eq([-1, -1, -1, -1])
    expect([f[7][64], f[7][65], f[7][66], f[7][67], f[7][68], f[7][69]]).to eq([0, 0, 4, 0, 0, 3])

  it "protects originals, binary clauses, low glue and recently used tier two" ->
    cm = i32[16]
    alive = i8[8]
    lbd = i32[8]
    used = i32[8]
    hist = i64[70]
    glues = [0, 2, 4, 6, 6, 8, 70, 100]
    i = 0
    while i < 8
      cm[2 * i + 1] = 3
      alive[i] = 1
      lbd[i] = glues[i]
      i += 1
    cm[11] = 2
    alive[7] = 0
    used[3] = 9
    used[4] = 10
    hist[66] = 100
    hist[69] = 7
    wassat_reduce_select(cm, alive, lbd, used, hist, 8, 10)
    expect([alive[0], alive[1], alive[2], alive[3], alive[4], alive[5], alive[6], alive[7]]).to eq([1, 1, 1, 0, 1, 1, 0, 0])
    expect([hist[2], hist[4], hist[6], hist[8], hist[63]]).to eq([1, 1, 2, 1, 1])
    expect([hist[66], hist[69]]).to eq([116, 7])

  it "handles an empty database without consuming sentinel entries" ->
    cm = i32[1]
    alive = i8[1]
    ar = i32[1]
    lbd = i32[1]
    used = i32[1]
    gid = i64[1]
    rsn = i32[1]
    state = i64[70]
    gid[0] = 77
    wassat_reduce_select(cm, alive, lbd, used, state, 0, 0)
    wassat_reduce_compact(cm, alive, ar, lbd, used, gid, rsn, state, 0, 0, 1)
    expect([state[64], state[65], state[66], state[67], state[68], state[69], gid[0]]).to eq([0, 0, 0, 0, 0, 0, 77])

spec_summary

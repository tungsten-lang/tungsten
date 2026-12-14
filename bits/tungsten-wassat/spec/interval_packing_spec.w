use spec
use ../lib/wassat

# Every triple must contain an overlapping pair on each axis. This
# permits four unit squares in two rows, but five need too much area.
-> pack_unit_squares(n)
  pairs = n * (n - 1) / 2
  base = pairs * 2 + 1
  lines = []
  edge = i64[n * n]
  u = 0
  e = 0
  while u < n
    v = u + 1
    while v < n
      e += 1
      edge[u * n + v] = e
      lines.push("1 -1 0")
      lines.push("1 -1 0")
      v += 1
    u += 1
  r = 0
  while r < 2 * n
    row = []
    i = 0
    while i < n
      row.push(base + n * r + i)
      i += 1
    lines.push(row.join(" ") + " 0")
    r += 1
  r = 0
  while r < 2 * n
    i = 0
    while i < n
      j = i + 2
      while j < n
        x = base + n * r + i
        lines.push("-[x] -[base + n * r + j] [x + 1] 0")
        j += 1
      i += 1
    r += 1
  i = 1
  while i <= pairs
    lines.push("-[i] -[pairs + i] 0")
    i += 1
  aux = base + 2 * n * n
  links = []
  witnesses = []
  axis = 0
  while axis < 2
    i = 0
    while i < n
      j = i + 1
      while j < n
        e = axis * pairs + edge[i * n + j]
        k = j + 1
        while k < n
          a = axis * pairs + edge[i * n + k]
          b = axis * pairs + edge[j * n + k]
          lines.push("[a] [e] [b] 0")
          k += 1
        row = []
        t = 0
        while t < n
          a = base + (axis * n + i) * n + t
          b = base + (axis * n + j) * n + t
          witnesses.push("-[aux] [a] 0")
          witnesses.push("-[aux] [b] 0")
          witnesses.push("-[a] -[b] [aux] 0")
          links.push("-[aux] [e] 0")
          row.push(aux)
          aux += 1
          t += 1
        links.push(row.join(" ") + " -[e] 0")
        j += 1
      i += 1
    axis += 1
  nc = lines.size + witnesses.size + links.size
  text = "p cnf [aux - 1] [nc]\n" + lines.join("\n") + "\n"
  text += witnesses.join("\n") + "\n" + links.join("\n") + "\n"
  wassat_parse_cnf_native(text)

describe "Interval packing" ->
  it "checks the edge definitions and infers a bound on disjoint intervals" ->
    f = pack_unit_squares(5)
    work = i64[10]
    expect(wassat_interval_pack_refute(f, work, clock_ms() + 10000)).to eq(-1)
    expect(work[1]).to eq(5)
    expect(work[2]).to eq(2)
    expect(work[3]).to eq(2)
    expect(work[9]).to eq(5)

  it "allows a perfect tiling by unit squares" ->
    f = pack_unit_squares(4)
    work = i64[10]
    expect(wassat_interval_pack_refute(f, work, clock_ms() + 10000)).to eq(0)
    expect(work[6] > 0).to eq(true)

  it "requires the interval rows, pair clauses, cliques and both directions of each gate" ->
    f = pack_unit_squares(5)
    [20, 30, 90, 100, 120, 121, 122, 420, 425, 539].each -> (ci)
      p = f["flat_offs"][ci]
      old = f["flat_lits"][p]
      f["flat_lits"][p] = 0 - old
      expect(wassat_interval_pack_refute(f, i64[10], clock_ms() + 10000)).to eq(0)
      f["flat_lits"][p] = old

  it "counts repeated cliques once when checking all subsets of a size" ->
    masks = i64[6]
    # A cycle on four vertices leaves each diagonal free. Duplicating
    # two edges must not establish a bound of one.
    [3, 6, 12, 9, 3, 6].each_with_index -> (v, i)
      masks[i] = v
    work = i64[10]
    work[0] = clock_ms() + 10000
    got = wassat_pack_scale(masks, 0, 6, 4, i64[4], work)
    expect(got == 1).to eq(false)

  it "exhausts fixed orientations and admits equivalent placements" ->
    w = i64[3]
    h = i64[3]
    work = i64[10]
    work[0] = clock_ms() + 10000
    work[1] = 3
    work[2] = 3
    work[3] = 3
    w[0] = 2
    w[1] = 2
    w[2] = 1
    h[0] = 2
    h[1] = 2
    h[2] = 1
    expect(wassat_rectangle_tiling(w, h, work)).to eq(-1)
    expect(work[5] > 0).to eq(true)
    h[0] = 3
    h[1] = 1
    w[1] = 1
    h[2] = 2
    expect(wassat_rectangle_tiling(w, h, work)).to eq(0)

  it "declines expired, truncated or unsupported input" ->
    f = pack_unit_squares(5)
    expect(wassat_interval_pack_refute(f, i64[10], clock_ms() - 1)).to eq(0)
    f["flat_ncl"] -= 1
    expect(wassat_interval_pack_refute(f, i64[10], clock_ms() + 10000)).to eq(0)
    f["flat_ncl"] += 1
    f["flat_lits_bits"] = 32
    expect(wassat_interval_pack_refute(f, i64[10], clock_ms() + 10000)).to eq(0)

spec_summary

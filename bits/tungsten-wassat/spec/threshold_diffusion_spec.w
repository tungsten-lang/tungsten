use spec
use ../lib/wassat

# Three sites on a triangle. Each needs both neighbors. Encode the
# first site by a unary counter, the others by direct conjunctions.
-> diffusion_fixture
  rows = [[-4, 1], [4, -1], [-5, 2], [5, -2], [-6, 3], [6, -3],
    [-6, 10], [-5, 10], [-5, -6, 11], [5, 6, -10], [5, -11], [6, -11],
    [-7, 11, 1], [7, -11], [7, -1],
    [-12, 4], [-12, 6], [-4, -6, 12], [-8, 12, 2], [8, -12], [8, -2],
    [-13, 4], [-13, 5], [-4, -5, 13], [-9, 13, 3], [9, -13], [9, -3]]
  # Unary sum of the three seed bits and of the three final sites.
  [0, 1].each -> (layer)
    v = 1 + 6 * layer
    t = 14 + 5 * layer
    rows.push([0 - v - 1, t])
    rows.push([0 - v, t])
    rows.push([0 - v, 0 - v - 1, t + 1])
    rows.push([v, v + 1, 0 - t])
    rows.push([v, 0 - t - 1])
    rows.push([v + 1, 0 - t - 1])
    rows.push([0 - t, t + 2])
    rows.push([0 - t - 1, t + 3])
    rows.push([0 - v - 2, t + 2])
    rows.push([0 - v - 2, 0 - t, t + 3])
    rows.push([0 - v - 2, 0 - t - 1, t + 4])
    rows.push([v + 2, t, 0 - t - 2])
    rows.push([v + 2, t + 1, 0 - t - 3])
    rows.push([v + 2, 0 - t - 4])
    rows.push([t, 0 - t - 3])
    rows.push([t + 1, 0 - t - 4])
    rows.push([layer == 0 ? -17 : 23])
  lines = []
  rows.each -> (row)
    lines.push(row.join(" ") + " 0")
  wassat_parse_cnf_native("p cnf 23 [lines.size]\n" + lines.join("\n") + "\n")

describe "Seeded threshold diffusion" ->
  it "refutes a target above every one-seed closure" ->
    f = diffusion_fixture
    cur = i64[16]
    expect(wassat_diff_solve(f, clock_ms() + 10000, cur)["status"]).to eq(-1)
    expect(cur[0]).to eq(61)
    expect(cur[3]).to eq(1)
    expect(cur[4]).to eq(3)
    expect(cur[5]).to eq(1)
    expect(cur[11]).to eq(3)

  it "replays the model when an extra seed makes activation possible" ->
    f = diffusion_fixture
    f["flat_lits"][f["flat_offs"][43]] = -18
    cur = i64[16]
    answer = wassat_diff_solve(f, clock_ms() + 10000, cur)
    expect(answer["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, answer["model"])).to eq(true)
    expect(cur[3]).to eq(2)
    expect(popcount(cur[12])+popcount(cur[13])).to eq(2)

  it "counts only completed rounds, including across a mask boundary" ->
    adj = i64[130]
    threshold = i64[65]
    cur = i64[16]
    cur[11] = 65
    cur[4] = 3
    i = 0
    while i < 65
      threshold[i] = 1
      i += 1
    adj[126] = 1 << 62
    adj[129] = 1
    cur[5] = 1
    expect(wassat_diff_reach(adj, threshold, cur, 1 << 62, 0)).to eq(2)
    cur[5] = 2
    expect(wassat_diff_reach(adj, threshold, cur, 1 << 62, 0)).to eq(3)

  it "rejects broken gates and bounds before search" ->
    [0, 8, 14, 16, 17, 24, 28, 38, 43, 51, 55, 60].each -> (ci)
      f = diffusion_fixture
      p = f["flat_offs"][ci]
      f["flat_lits"][p] = 0 - f["flat_lits"][p]
      cur = i64[16]
      expect(wassat_diff_solve(f, clock_ms() + 10000, cur)).to eq(nil)
      expect(cur[8]).to eq(0)

  it "retains a representative of a cycle of interchangeable seeds" ->
    # A single seed can propagate around the entire directed ring.
    adj = i64[6]
    adj[0] = 4
    adj[2] = 1
    adj[4] = 2
    threshold = i64[3]
    threshold[0] = 1
    threshold[1] = 1
    threshold[2] = 1
    cur = i64[16]
    cur[4] = 3
    cur[6] = clock_ms() + 10000
    cur[14] = 7
    expect(wassat_diff_search(adj, threshold, cur, 0, 0, 7, 0, 1)).to eq(0)
    expect(cur[9] > 0).to eq(true)

  it "declines truncated, unsupported and interrupted inputs" ->
    f = diffusion_fixture
    expect(wassat_diff_solve(f, clock_ms() - 1, i64[16])).to eq(nil)
    expect(wassat_diff_solve(f, clock_ms() + 10000, i64[4])).to eq(nil)
    f["flat_ncl"] -= 1
    expect(wassat_diff_solve(f, clock_ms() + 10000, i64[16])).to eq(nil)
    f = diffusion_fixture
    f["flat_lits_bits"] = 32
    expect(wassat_diff_solve(f, clock_ms() + 10000, i64[16])).to eq(nil)

spec_summary

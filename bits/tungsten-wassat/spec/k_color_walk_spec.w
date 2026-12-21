use spec
use ../lib/k_color_walk

# Build a k-color 3-uniform hypergraph coloring CNF over n_cells cells.
# Includes optional intra-cell AMO binaries, positive/negative units, and
# monochromatic negative 3-clauses over triples.
-> build_kcolor_cnf(n_cells, k, triples, units, with_amo = false)
  nv = n_cells * k
  lines = []
  i = 0
  while i < n_cells
    row = []
    c = 0
    while c < k
      row.push(i * k + c + 1)
      c += 1
    lines.push(row.join(" "))
    if with_amo
      c1 = 0
      while c1 < k
        c2 = c1 + 1
        while c2 < k
          lines.push("-[i * k + c1 + 1] -[i * k + c2 + 1]")
          c2 += 1
        c1 += 1
    i += 1
  ui = 0
  while ui < units.size
    lines.push("[units[ui]]")
    ui += 1
  ti = 0
  while ti < triples.size
    a = triples[ti][0]; b = triples[ti][1]; d = triples[ti][2]
    c = 0
    while c < k
      lines.push("-[a * k + c + 1] -[b * k + c + 1] -[d * k + c + 1]")
      c += 1
    ti += 1
  "p cnf [nv] [lines.size]\n" + lines.join(" 0\n") + " 0\n"

describe "k-color hypergraph PAWS walk" ->
  it "solves 3-color hypergraphs with positive/negative units and intra-cell AMOs" ->
    # 9 cells, dense triples + positive unit (cell 0 = color 0) + negative unit (cell 1 != color 0).
    triples = [
      [0, 1, 2], [0, 2, 3], [1, 2, 4], [2, 3, 5], [3, 4, 6],
      [4, 5, 7], [5, 6, 8], [0, 4, 8], [1, 5, 8], [0, 3, 6],
      [1, 4, 7], [2, 5, 8], [0, 5, 7], [1, 3, 8], [2, 4, 6]
    ]
    cnf = build_kcolor_cnf(9, 3, triples, [1, -4], true)
    f = wassat_parse_cnf_native(cnf)
    work = i64[4]
    model = wassat_kcolor_walk_model(f, clock_ms() + 10000, work)
    expect(model != nil).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)
    expect(model[0]).to eq(1)
    expect(model[3]).to eq(-4)

  it "solves 4-color hypergraphs (k = 4)" ->
    triples = [
      [0, 1, 2], [0, 1, 3], [0, 2, 3], [1, 2, 3],
      [2, 3, 4], [3, 4, 5], [0, 4, 5], [1, 4, 5]
    ]
    cnf = build_kcolor_cnf(6, 4, triples, [1], false)
    f = wassat_parse_cnf_native(cnf)
    model = wassat_kcolor_walk_model(f, clock_ms() + 10000, i64[4])
    expect(model != nil).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)

  it "declines contradictory units and non-monochromatic triples" ->
    triples = [[0, 1, 2], [0, 2, 3], [1, 2, 3]]
    # Contradictory positive units on cell 0 (both color 0 and color 1).
    bad_u = build_kcolor_cnf(4, 3, triples, [1, 2], false)
    expect(wassat_kcolor_walk_model(wassat_parse_cnf_native(bad_u), clock_ms() + 5000, i64[4]) == nil).to eq(true)
    # Cross-color negative 3-clause (-1 -5 -9: colors 0, 1, 2) must be rejected.
    mixed = "p cnf 9 6\n1 2 3 0\n4 5 6 0\n7 8 9 0\n-1 -4 -7 0\n-2 -5 -8 0\n-1 -5 -9 0\n"
    expect(wassat_kcolor_walk_model(wassat_parse_cnf_native(mixed), clock_ms() + 5000, i64[4]) == nil).to eq(true)

spec_summary

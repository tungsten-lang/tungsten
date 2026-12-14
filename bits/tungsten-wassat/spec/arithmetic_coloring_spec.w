use spec
use ../lib/wassat

# Two-color arithmetic hypergraphs rendered directly as monochromatic
# nogoods: an all-positive clause forbids all-false, an all-negative one
# forbids all-true over the scope.

-> arith_render(nv, scopes)
  lines = []
  scopes.each -> (scope)
    lines.push(scope.join(" ") + " 0")
    neg = []
    scope.each -> (v)
      neg.push(0 - v)
    lines.push(neg.join(" ") + " 0")
  "p cnf [nv] [lines.size]\n" + lines.join("\n") + "\n"

-> arith_ap_scopes(n, k)
  scopes = []
  start = 1
  while start <= n
    d = 1
    while start + (k - 1) * d <= n
      scope = []
      i = 0
      while i < k
        scope.push(start + i * d)
        i += 1
      scopes.push(scope)
      d += 1
    start += 1
  scopes

-> arith_schur_scopes(n)
  scopes = []
  x = 1
  while x <= n
    y = x
    while y <= n
      if x + y <= n
        scope = []
        [x, y, x + y].each -> (v)
          scope.push(v) unless scope.include?(v)
        scopes.push(scope)
      y += 1
    x += 1
  scopes

-> arith_ramsey_scopes(nverts)
  edge_id = i64[nverts * nverts]
  idx = 1
  i = 0
  while i < nverts
    j = i + 1
    while j < nverts
      edge_id[i * nverts + j] = idx
      idx += 1
      j += 1
    i += 1
  scopes = []
  i = 0
  while i < nverts
    j = i + 1
    while j < nverts
      k = j + 1
      while k < nverts
        scopes.push([
          edge_id[i * nverts + j],
          edge_id[i * nverts + k],
          edge_id[j * nverts + k]
        ])
        k += 1
      j += 1
    i += 1
  scopes

-> arith_paired_ap_cnf(n, k)
  lines = []
  i = 0
  while i < n
    lo = 2 * i + 1
    lines.push("[lo] [lo + 1] 0")
    lines.push("[0 - lo] [0 - (lo + 1)] 0")
    i += 1
  arith_ap_scopes(n, k).each -> (scope)
    [1, 2].each -> (offset)
      lits = []
      scope.each -> (v)
        lits.push(0 - (2 * (v - 1) + offset))
      lines.push(lits.join(" ") + " 0")
  "p cnf [2 * n] [lines.size]\n" + lines.join("\n") + "\n"

describe "Wassat arithmetic two-coloring" ->
  it "colors [1..8] without a monochromatic 3-AP and refutes [1..9]" ->
    res = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(8, arith_ap_scopes(8, 3)))
    )
    expect(res["family"]).to eq("van-der-waerden")
    expect(res["status"]).to eq(1)
    res9 = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(9, arith_ap_scopes(9, 3)))
    )
    expect(res9["status"]).to eq(-1)

  it "reduces raw contention only for unfinished paired progressions with both preprocessors" ->
    paired = wassat_arith_coloring_solve(wassat_parse_cnf_native(arith_paired_ap_cnf(9, 3)), 1)
    single = wassat_arith_coloring_solve(wassat_parse_cnf_native(arith_render(9, arith_ap_scopes(9, 3))), 1)
    expect(wassat_arith_race_arms(paired, 8, 2)).to eq(2)
    expect(wassat_arith_race_arms(paired, 1, 2)).to eq(1)
    expect(wassat_arith_race_arms(paired, 8, 1)).to eq(8)
    expect(wassat_arith_race_arms(single, 8, 2)).to eq(8)
    expect(wassat_arith_race_arms(nil, 8, 2)).to eq(8)

  it "decides the paired encoding of the same Van der Waerden shape" ->
    res = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_paired_ap_cnf(8, 3))
    )
    expect(res["status"]).to eq(1)
    res9 = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_paired_ap_cnf(9, 3))
    )
    expect(res9["status"]).to eq(-1)

  it "decides Schur at its threshold (4 colorable, 5 not)" ->
    res = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(4, arith_schur_scopes(4)))
    )
    expect(res["family"]).to eq("schur")
    expect(res["status"]).to eq(1)
    res5 = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(5, arith_schur_scopes(5)))
    )
    expect(res5["status"]).to eq(-1)

  it "decides Ramsey R(3,3) (K5 colorable, K6 not)" ->
    res = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(10, arith_ramsey_scopes(5)))
    )
    expect(res["family"]).to eq("ramsey")
    expect(res["status"]).to eq(1)
    res6 = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(15, arith_ramsey_scopes(6)))
    )
    expect(res6["status"]).to eq(-1)

  it "falls through when one scope is not an arithmetic progression" ->
    scopes = arith_ap_scopes(9, 3)
    scopes.push([1, 2, 4])
    res = wassat_arith_coloring_solve(
      wassat_parse_cnf_native(arith_render(9, scopes))
    )
    expect(res["recognized"]).to eq(false)

-> arith_mixed_ap(n, short, long, flip = false)
  lines = []
  [short, long].each -> (k)
    arith_ap_scopes(n, k).each -> (scope)
      row = []
      scope.each -> (v)
        row.push((k == short) == flip ? v : 0 - v)
      lines.push(row.join(" ") + " 0")
  wassat_parse_cnf_native("p cnf [n] [lines.size]\n" + lines.join("\n") + "\n")

describe "Hitting sets with forbidden monochromatic scopes" ->
  it "decides neighboring asymmetric instances in both polarities" ->
    [false, true].each -> (flip)
      f = arith_mixed_ap(17, 3, 4, flip)
      a = wassat_arith_coloring_solve(f)
      expect(a["cover_work"][5]).to eq(3)
      expect(a["status"]).to eq(1)
      expect(wassat_model_satisfies?(f, a["model"])).to eq(true)
      b = wassat_arith_coloring_solve(arith_mixed_ap(18, 3, 4, flip))
      expect(b["status"]).to eq(-1)
      expect(b["cover_work"][3]).to eq(0)

  it "handles four-element prohibitions" ->
    f = arith_mixed_ap(13, 4, 5)
    r = wassat_arith_coloring_solve(f)
    expect(r["cover_work"][5]).to eq(4)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "drops satisfied prohibitions and rejoins independent models" ->
    f = wassat_parse_cnf_native("p cnf 12 5\n1 2 3 4 0\n-1 -2 -3 0\n-3 -6 -9 0\n-10 -11 -12 0\n9 10 11 12 0\n")
    r = wassat_arith_coloring_solve(f)
    expect(r["cover_work"][8]).to eq(2)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "keeps the only disjoint target across a word boundary" ->
    # A forbidden triple joins the two sides into one component. Any
    # hitting set needs a point on both sides, even in a partial word.
    [62, 63, 126].each -> (copies)
      lines = ["-3 -4 -5 0"]
      i = 0
      while i < copies
        lines.push("1 2 3 4 0")
        i += 1
      lines.push("5 6 7 8 0")
      f = wassat_parse_cnf_native("p cnf 8 [lines.size]\n" + lines.join("\n") + "\n")
      r = wassat_arith_coloring_solve(f)
      expect(r["cover_work"][4]).to eq(copies + 1)
      expect(r["status"]).to eq(1)
      expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "rejects the combined problem if a later component is impossible" ->
    lines = ["1 2 3 4 0", "-1 -2 -3 0"]
    [3, 4].each -> (k)
      arith_ap_scopes(18, k).each -> (scope)
        row = []
        scope.each -> (v)
          row.push(k == 3 ? 0 - v - 4 : v + 4)
        lines.push(row.join(" ") + " 0")
    f = wassat_parse_cnf_native("p cnf 22 [lines.size]\n" + lines.join("\n") + "\n")
    r = wassat_arith_coloring_solve(f)
    expect(r["cover_work"][8]).to eq(2)
    expect(r["status"]).to eq(-1)

  it "honors a partial search without calling it a refutation" ->
    r = wassat_arith_coloring_solve(arith_mixed_ap(18, 3, 4), 1)
    expect(r["status"]).to eq(0)
    expect(r["nodes"]).to eq(1)
    expect(r["work"][3]).to eq(1)

  it "checks progressions indexed from the first odd prime" ->
    # 3, 5, 7 and 3, 7, 11 and 5, 11, 17.
    f = wassat_parse_cnf_native("p cnf 6 3\n1 2 3 0\n1 3 4 0\n2 4 6 0\n")
    r = wassat_arith_coloring_solve(f)
    expect(r["family"]).to eq("green-tao")
    expect(r["status"]).to eq(1)

# Four disjoint targets. Forbid every way to choose one red point per
# target. Each point belongs to 125 quadruples, spanning two batches.
-> arith_product_cover(missing)
  offs = i64[630]
  elems = i64[2520]
  forbid = i8[629]
  i = 0
  while i < 20
    offs[i / 5] = i if i % 5 == 0
    elems[i] = i
    i += 1
  count = missing ? 624 : 625
  code = 0
  while code < count
    offs[4 + code] = i
    forbid[4 + code] = 1
    rest = code
    group = 0
    while group < 4
      elems[i] = group * 5 + rest % 5
      rest /= 5
      i += 1
      group += 1
    code += 1
  offs[4 + count] = i
  work = i64[18]
  work[2] = 10000
  work[16] = 1
  model = i8[20]
  status = wassat_mcover_run(model, offs, elems, forbid, 20, 4 + count, work)
  if missing
    i = 0
    while i < 20
      expect(model[i]).to eq(i % 5 == 4 ? 1 : 0)
      i += 1
  status

describe "Batched hitting set propagation" ->
  it "uses the second quadruple batch and restores choices for later siblings" ->
    expect(arith_product_cover(false)).to eq(-1)
    expect(arith_product_cover(true)).to eq(1)

  it "propagates a carry through all five planes only on uncovered targets" ->
    # Two targets of width 16. Choosing vertex zero covers the first.
    # Exclude 15 other vertices shared by both, then the final choice.
    live = i64[12]
    live[0] = 3
    live[5] = 3
    hits = i64[17]
    hits[0] = 1
    trail = i64[34]
    i = 1
    while i < 17
      hits[i] = i == 16 ? 2 : 3
      trail[16 + i] = i
      i += 1
    expect(wassat_mcover_pick(hits, live, trail, 17, 32, 1, 1)).to eq(4)
    expect(wassat_mcover_pick(hits, live, trail, 17, 33, 1, 1)).to eq(-2)
    hits[0] = 3
    expect(wassat_mcover_pick(hits, live, trail, 17, 33, 1, 1)).to eq(-1)

describe "Wassat arithmetic color symmetry" ->
  it "requires matching scopes even when color and width counts match" ->
    scopes = arith_ap_scopes(9, 3)
    lines = []
    i = 0
    scopes.each -> (scope)
      # Replace (1,2,3) with a duplicate of (1,3,5), leaving its negative
      # partner intact. Counts stay balanced, but complementation is no
      # longer a symmetry. The unique model assigns the first branch
      # element, 5, true, so blindly fixing it false would be unsound.
      positive = i == 0 ? [1, 3, 5] : scope
      lines.push(positive.join(" ") + " 0")
      neg = []
      scope.each -> (v)
        neg.push(0 - v)
      lines.push(neg.join(" ") + " 0")
      i += 1
    text = "p cnf 9 [lines.size]\n" + lines.join("\n") + "\n"
    formula = wassat_parse_cnf_native(text)
    result = wassat_arith_coloring_solve(formula)
    expect(result["recognized"]).to eq(true)
    expect(result["status"]).to eq(1)
    expect(result["model"].include?(5)).to eq(true)
    expect(wassat_model_satisfies?(formula, result["model"])).to eq(true)

spec_summary

use spec
use ../lib/solver
use ../lib/preprocess

# Duplicate input units still occupy clause slots. A later unit may be the
# only constraint on another variable, or may contradict an earlier unit.
FLAT_DUPLICATE_SAT = "p cnf 2 9\n-1 0\n-1 0\n-1 0\n-1 0\n-1 0\n-1 0\n-1 0\n-1 0\n2 0\n"
FLAT_DUPLICATE_UNSAT = "p cnf 1 7\n1 0\n1 0\n1 0\n1 0\n1 0\n1 0\n-1 0\n"

-> flat_units_formula(text)
  f = wassat_parse_cnf(text)
  clauses = f["clauses"]
  total = 0
  clauses.each -> (clause)
    total += clause.size
  lits = i64[total]
  offs = i64[clauses.size]
  lens = i64[clauses.size]
  offset = 0
  index = 0
  clauses.each -> (clause)
    offs[index] = offset
    lens[index] = clause.size
    clause.each -> (lit)
      lits[offset] = lit
      offset += 1
    index += 1
  f["flat_lits"] = lits
  f["flat_offs"] = offs
  f["flat_lens"] = lens
  f["flat_ncl"] = clauses.size
  f["flat_nlits"] = total
  f

-> flat_units_artifact(text)
  f = flat_units_formula(text)
  wassat_raw_artifact(f, f["nvars"])

+ TightDratFixture < Wassat
  ro :ccap

  # Leave just the two spare slots at which a fixed worker would retire.
  -> constrain_clause_table
    @ccap = @ncl + 2
    0

describe "Serial DRAT search" ->
  it "grows past the worker limit and keeps the proof across slices" ->
    text = "p cnf 3 8\n1 2 3 0\n1 2 -3 0\n1 -2 3 0\n1 -2 -3 0\n-1 2 3 0\n-1 2 -3 0\n-1 -2 3 0\n-1 -2 -3 0\n"
    [false, true].each -> (heavy)
      s = TightDratFixture.new(3, [], WASSAT_PROOF_DRAT, 0, true)
      s.load_preprocessed_drat(flat_units_artifact(text), heavy)
      s.constrain_clause_table
      cap = s.ccap
      partial = s.solve_budget(1)
      expect(partial["status"]).to eq(0)
      expect(partial["drat"].size).to eq(0)
      r = s.solve
      expect(r["status"]).to eq(-1)
      expect(s.ccap > cap).to eq(true)
      reference = Wassat.new(3, [], WASSAT_PROOF_DRAT, 0, true)
      reference.load_preprocessed_drat(flat_units_artifact(text), heavy)
      expect(wassat_drat_text(r)).to eq(wassat_drat_text(reference.solve))
      expect(wassat_drat_text(r).ends_with?("0\n")).to eq(true)

describe "Gate resolution" ->
  it "skips unrelated binary clauses while scanning an intact gate" ->
    f = flat_units_formula("p cnf 6 6\n-5 6 0\n4 1 -2 0\n-4 2 1 0\n4 -3 -1 0\n-4 -1 3 0\n5 -6 0\n")
    p = WassatPreprocess.new(6,[],WASSAT_PROOF_NONE,f)
    p.init_budget
    p.intake_flat(f)
    expect(p.resolve_gate_rows).to eq(1)

  it "infers both polarities from equal mux arms and rejects duplicate resolvents" ->
    ls = i32[12]
    [4,1,-2,-4,2,1,4,-3,-1,-4,-1,3].each_with_index -> (x,i) ls[i] = x
    off = i32[4]
    4.times -> (i) off[i] = 3*i
    rows = i32[96]
    expect(wassat_resolve_triples(ls,off,0,4,rows)).to eq(6)
    expect([rows[12],rows[13],rows[14]]).to eq([4,-3,-2])
    expect([rows[15],rows[16],rows[17]]).to eq([-4,3,2])

  it "ignores opposite heads and tautological tails" ->
    ls = i32[9]
    [4,1,-2,-4,-1,-3,4,-1,2].each_with_index -> (x,i) ls[i] = x
    off = i32[3]
    3.times -> (i) off[i] = 3*i
    expect(wassat_resolve_triples(ls,off,0,3,i32[96])).to eq(3)

describe "Packed search variables" ->
  it "packs only live clauses and restores original names and polarities" ->
    ls = i32[6]
    [-8,5,2,1,-5,3].each_with_index -> (v,i) ls[i] = v
    off = i32[3]
    off[1] = 2
    off[2] = 4
    sizes = i32[3]
    3.times -> (j) sizes[j] = 2
    alive = i8[3]
    alive[0] = 1
    alive[2] = 1
    gone = i8[9]
    gone[1] = 1
    art = { "fla": ls, "fcs": off, "fcl": sizes, "falive": alive, "fncl": 3, "gone": gone }
    names = i32[9]
    expect(wassat_pack_search(art,8,names)).to eq(3)
    expect(art["gone"].size).to eq(0)
    [-1,2,2,1,-2,3].each_with_index -> (v,i) expect(ls[i]).to eq(v)
    model = wassat_unpack_search(names,[-1,2,3])
    f = flat_units_formula("p cnf 8 2\n-8 5 0\n-5 3 0\n")
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(model[7]).to eq(-8)

  it "retains a live empty clause even with no surviving names" ->
    names = i32[5]
    alive = i8[1]
    alive[0] = 1
    expect(wassat_pack_variables(i32[0],i32[1],i32[1],alive,1,i32[5],names)).to eq(0)
    expect(alive[0]).to eq(1)
    expect(wassat_unpack_search(names,[]).size).to eq(4)

describe "Dense model proposals" ->
  it "keeps duplicate and late units across both polarities" ->
    f = flat_units_formula("p cnf 3 4\n-1 0\n2 -3 0\n-1 0\n3 0\n")
    units = wassat_unit_phases(f, 3)
    model = i64[3]
    wassat_complete_phases(units, model, -1)
    expect(wassat_model_satisfies?(f, model)).to eq(false)
    wassat_complete_phases(units, model, 1)
    expect(wassat_model_satisfies?(f, model)).to eq(true)
    expect(wassat_unit_phases(flat_units_formula(FLAT_DUPLICATE_UNSAT), 7)).to eq(nil)

  it "reads the last unit from compact sentinel offsets" ->
    lits = i32[3]
    lits[0] = 1
    lits[1] = -2
    lits[2] = 2
    offs = i32[3]
    offs[1] = 2
    offs[2] = 3
    f = {"nvars": 2, "flat_lits": lits, "flat_offs": offs, "flat_lens": i32[0],
         "flat_ncl": 2, "flat_lits_bits": 32, "offs_sentinel": true}
    units = wassat_unit_phases(f, 1)
    expect(units[0]).to eq(0)
    expect(units[1]).to eq(2)
    model = i64[2]
    wassat_complete_phases(units, model, 1)
    expect(wassat_model_satisfies?(f, model)).to eq(true)

  it "covers overlapping rows across bitset words and honors later exclusions" ->
    f = flat_units_formula("p cnf 128 6\n1 64 0\n64 65 0\n65 127 128 0\n-65 -64 0\n-128 -128 0\n-1 0\n")
    model = i64[128]
    expect(wassat_dense_cover(f["flat_lits"], f["flat_offs"], f["flat_lens"], 6, 128, model)).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)
    expect(model[63]).to eq(64)
    expect(model[126]).to eq(127)

  it "declines blocked rows and mixed signs without modifying the input" ->
    ["-1 -2 0", "1 -2 0", "-1 2 0", "-1 -2 -3 0"].each -> (extra)
      f = flat_units_formula("p cnf 3 3\n1 0\n2 0\n[extra]\n")
      before = f["flat_lits"].to_s
      expect(wassat_dense_cover(f["flat_lits"], f["flat_offs"], f["flat_lens"], 3, 3, i64[3])).to eq(false)
      expect(f["flat_lits"].to_s).to eq(before)

describe "Periodic extensions of compact dives" ->
  it "discovers a period after a transient and requires the entire continuation to pass" ->
    lits = i32[192]
    offs = i32[193]
    i = 0
    while i < 192
      v = i+1
      lits[i] = v <= 7 || v%5 == 1 ? v : 0-v
      offs[v] = v
      i += 1
    lens = i32[0]
    f = {"nvars": 192, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens,
         "flat_ncl": 192, "flat_lits_bits": 32, "offs_sentinel": true}
    sign = wassat_lucky_periodic_candidate(f, 48)
    expect(wassat_lucky_period(sign, 13, 24)).to eq(5)
    expect(wassat_verify_flat32_lasg(lits, offs, lens, sign, 192)).to eq(1)
    lits[191] = 192
    proposal = wassat_lucky_periodic_candidate(f, 48)
    expect(wassat_verify_flat32_lasg(lits, offs, lens, proposal, 192)).to eq(0)

  it "declines a short coincidence and leaves a boundary clause out of the prefix" ->
    signs = i8[36]
    i = 1
    while i <= 16
      signs[2*i] = i%7 == 0 ? 1 : -1
      i += 1
    expect(wassat_lucky_period(signs, 1, 16)).to eq(0)
    lits = i32[4]
    lits[0] = 1
    lits[1] = 2
    lits[2] = -9
    lits[3] = 3
    offs = i32[4]
    offs[1] = 1
    offs[2] = 3
    offs[3] = 4
    expect(wassat_lucky_prefix(lits, offs, i32[4], 8, 3)).to eq(1)
    expect(wassat_lucky_prefix(lits, offs, i32[2], 9, 3)).to eq(1)

describe "Wassat duplicate input units" ->
  it "keeps a late variable assignment in ordinary flat loading" ->
    s = Wassat.from_flat(2, flat_units_artifact(FLAT_DUPLICATE_SAT), 0)
    expect(s.value(2)).to eq(1)
    r = s.solve_budget(0)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(wassat_parse_cnf(FLAT_DUPLICATE_SAT), r["model"])).to eq(true)

  it "keeps a late variable assignment in lean lucky loading" ->
    s = Wassat.from_flat_lucky(2, flat_units_artifact(FLAT_DUPLICATE_SAT))
    expect(s.lucky_probe).to eq(1)
    expect(s.value(-1)).to eq(1)
    expect(s.value(2)).to eq(1)

  it "detects a contradiction after repeated copies of one unit" ->
    s = Wassat.from_flat(1, flat_units_artifact(FLAT_DUPLICATE_UNSAT), 0)
    r = s.solve_budget(0)
    expect(r["status"]).to eq(-1)
    lucky = Wassat.from_flat_lucky(1, flat_units_artifact(FLAT_DUPLICATE_UNSAT))
    expect(lucky.lucky_probe == 1).to eq(false)

  it "retains every unit index through compact metadata loading" ->
    f = flat_units_formula(FLAT_DUPLICATE_UNSAT)
    ncl = f["flat_ncl"]
    units = i64[ncl]
    meta = i32[2 * (ncl + 2)]
    alive = i8[ncl + 2]
    pm = i64[12]
    pm[0] = ncl
    pm[1] = 64
    pm[2] = ncl + 2
    wassat_load_flat_meta(f["flat_offs"], f["flat_lens"], meta, alive, units, pm)
    expect(pm[5]).to eq(ncl)
    expect(units[ncl - 1]).to eq(ncl - 1)

  it "loads formulas with no unit clauses" ->
    s = Wassat.from_flat(2, flat_units_artifact("p cnf 2 1\n1 2 0\n"), 0)
    r = s.solve_budget(0)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(wassat_parse_cnf("p cnf 2 1\n1 2 0\n"), r["model"])).to eq(true)

  it "rejects an undersized unit buffer in both native loaders" ->
    f = flat_units_formula("p cnf 1 1\n1 0\n")
    units = i64[0]
    meta = i32[6]
    alive = i8[3]
    pm = i64[12]
    pm[0] = 1
    pm[1] = 16
    pm[2] = 3
    pm[9] = 1
    rejected = false
    begin
      wassat_load_flat_meta(f["flat_offs"], f["flat_lens"], meta, alive, units, pm)
    rescue e
      rejected = true
    expect(rejected).to eq(true)
    arena = i32[16]
    lbd = i32[3]
    gids = i64[3]
    unused = i64[1]
    rejected = false
    begin
      wassat_load_flat(f["flat_lits"], f["flat_offs"], f["flat_lens"], unused, unused, unused, arena, meta, alive, lbd, gids, units, pm)
    rescue e
      rejected = true
    expect(rejected).to eq(true)

spec_summary

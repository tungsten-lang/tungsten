# spec: compiled -- exercises multi-arm flat cloning and consumed-arena reuse
use spec
use ../lib/wassat

+ ConsumingFastRaceFixture < Wassat
  -> consume_flat_input?(art, lean)
    !lean && art["raw"] == true && art.has_key?("formula_ref")

describe "Portfolio prototype cloning and consumed-arena safety" ->
  it "clones Kissat arms even when the last plain arm precedes them (threads=2)" ->
    # Construct a small SAT formula and build a 2-arm race where arm 0 is plain
    # and arm 1 uses the Kissat schedule (the exact layout that previously
    # nilled proto_plain before cloning arm 1).
    lines = ["p cnf 16 12"]
    i = 1
    while i <= 12
      lines.push("[i] [i + 1] [i + 2] 0")
      i += 1
    f = wassat_parse_cnf_native(lines.join("\n") + "\n")
    art = wassat_raw_artifact(f, f["nvars"])
    race = wassat_race_build(f["nvars"], art, 2, f)
    expect(race["solvers"].size >= 2).to eq(true)
    expect(race["solvers"][0] != nil).to eq(true)
    expect(race["solvers"][1] != nil).to eq(true)
    r = wassat_race_run(race, 0)
    expect(r["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, r["model"])).to eq(true)

  it "clones remaining arms from arm 0 in wassat_fast_race even if art is consumed" ->
    # Verify Wassat.from_flat_clone works cleanly after consuming load so
    # wassat_fast_race never crashes with 'flat artifact was consumed'.
    text = "p cnf 6 5\n1 2 0\n-1 3 0\n-2 4 0\n3 5 6 0\n-4 5 0\n"
    f = wassat_parse_cnf_native(text)
    art = wassat_raw_artifact(f, f["nvars"])
    s0 = ConsumingFastRaceFixture.new(f["nvars"], [], WASSAT_PROOF_NONE, 0, true)
    s0.load_flat(art)
    expect(art["arena_consumed"]).to eq(true)
    s1 = Wassat.from_flat_clone(f["nvars"], art, s0, false)
    r0 = s0.solve
    r1 = s1.solve
    expect(r0["status"]).to eq(1)
    expect(r1["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, r0["model"])).to eq(true)
    expect(wassat_model_satisfies?(f, r1["model"])).to eq(true)

spec_summary

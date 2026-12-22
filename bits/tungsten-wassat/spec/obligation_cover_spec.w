use spec
use ../lib/obligation_cover

-> obligation_example(omit)
  rows = ["-1 -6", "-2 -7", "-3 -8", "-4 -9", "-5 -10",
          "-6 2", "3 -7 4", "-8 1", "-9 1", "-10 2",
          "1", "-1 7", "-3 10", "-1 -4"]
  lines = []
  rows.each -> (row) lines.push(row) unless row == omit
  wassat_parse_cnf_native("p cnf 10 [lines.size]\n"+lines.join(" 0\n")+" 0\n")

describe "Conflict covering with conditional obligations" ->
  it "opens another row when a witness needs a new guard" ->
    work = i64[1]
    expect(wassat_obligation_refute(obligation_example(""),clock_ms()+10000,work)).to eq(true)
    expect(work[0]).to eq(2)
    expect(wassat_obligation_refute(obligation_example("-3 10"),clock_ms()+10000,i64[1])).to eq(false)
    expect(wassat_obligation_refute(obligation_example("-1 -4"),clock_ms()+10000,i64[1])).to eq(false)

  it "requires every support and every mutex used for exclusion" ->
    expect(wassat_obligation_refute(obligation_example("-10 2"),clock_ms()+10000,i64[1])).to eq(false)
    expect(wassat_obligation_refute(obligation_example("-2 -7"),clock_ms()+10000,i64[1])).to eq(false)
    expect(wassat_obligation_refute(obligation_example(""),clock_ms()-1,i64[1])).to eq(false)

  it "allows a positive alternative to cover an empty guarded row" ->
    rows = "-3 0\n-4 0\n1 3 0\n-1 -3 0\n-4 -2 0\n"
    sat = wassat_parse_cnf_native("p cnf 4 5\n"+rows)
    unsat = wassat_parse_cnf_native("p cnf 4 6\n"+rows+"4 -1 0\n")
    expect(wassat_obligation_refute(sat,clock_ms()+10000,i64[1])).to eq(false)
    expect(wassat_obligation_refute(unsat,clock_ms()+10000,i64[1])).to eq(true)

  it "moves exclusions and root choices across a word boundary together" ->
    order = i32[66]
    66.times -> (i) order[i] = 65-i
    base = i64[2]
    moved = i64[2]
    base[0] = 2
    wassat_obligation_permute(base,moved,order,2,1)
    expect(moved[0]).to eq(0)
    expect(moved[1]).to eq(1)
    rows = i64[132]
    result = i64[132]
    rows[2] = 1 << 3
    rows[7] = 2
    wassat_obligation_permute(rows,result,order,2,66)
    expect(result[128]).to eq(1 << 62)
    expect(result[124]).to eq(1)

  it "preserves forced choices when every row is required" ->
    rows = "1 4 0\n2 5 0\n3 6 0\n-1 -4 0\n-2 -5 0\n-3 -6 0\n"
    rows += "-4 2 0\n-5 1 0\n-6 1 0\n-1 -2 0\n-1 -3 0\n2 0\n"
    sat = wassat_parse_cnf_native("p cnf 6 12\n"+rows)
    unsat = wassat_parse_cnf_native("p cnf 6 13\n"+rows+"-2 -3 0\n")
    expect(wassat_obligation_refute(sat,clock_ms()+10000,i64[1])).to eq(false)
    expect(wassat_obligation_refute(unsat,clock_ms()+10000,i64[1])).to eq(true)

  it "propagates negative guard units and dead rows backward soundly" ->
    # 5 witnesses (1..5), 5 guards (6..10).
    # Unit -10 kills guard 10 -> any witness requiring 10 (witness 3 via -3 10) is forbidden.
    # Witness 1 is fixed and requires guard 7 (-1 7), whose row (-7 3 4) also has 4.
    # Witness 4 requires guard 9 (-4 9), whose row (-9 2) loses witness 2 because 1 excludes 2 (-1 -2).
    # Thus row 9 dies -> kills 4 -> row 7 has 0 witnesses -> UNSAT.
    base = [
      "-1 -6", "-2 -7", "-3 -8", "-4 -9", "-5 -10",
      "-6 5", "-7 3 4", "-8 5", "-9 2", "-10",
      "1", "-1 7", "-3 10", "-4 9", "-1 -2"
    ]
    unsat = wassat_parse_cnf_native("p cnf 10 [base.size]\n" + base.join(" 0\n") + " 0\n")
    expect(wassat_obligation_refute(unsat, clock_ms() + 10000, i64[1])).to eq(true)
    # SAT control: adding witness 5 to row 9 (-9 2 5) keeps 4 defendable (1, 4, 5 in extension).
    sat_rows = []
    base.each -> (r) sat_rows.push(r == "-9 2" ? "-9 2 5" : r)
    sat = wassat_parse_cnf_native("p cnf 10 [sat_rows.size]\n" + sat_rows.join(" 0\n") + " 0\n")
    expect(wassat_obligation_refute(sat, clock_ms() + 10000, i64[1])).to eq(false)

  it "keeps searching when propagation covers the branching row" ->
    # Both are satisfiable. Excluding one choice for a row forces another
    # that already covers it, which used to look like a row with no choices.
    first = ["-4", "-1 -4", "-5 3", "-2 -5", "-6 1", "-3 -6", "-1 -2", "-1 6", "-2 -3", "2 5", "-3 5", "3 6"]
    second = ["-4 2", "-1 -4", "-5", "-2 -5", "-6 2", "-3 -6", "-1 6", "1 4", "-2 4"]
    [first, second].each -> (rows)
      sat = wassat_parse_cnf_native("p cnf 6 [rows.size]\n" + rows.join(" 0\n") + " 0\n")
      expect(wassat_obligation_refute(sat, clock_ms() + 10000, i64[1])).to eq(false)
    # Witness 3 is the only model of the first formula, so forbidding it refutes.
    rows = first + ["-3"]
    unsat = wassat_parse_cnf_native("p cnf 6 [rows.size]\n" + rows.join(" 0\n") + " 0\n")
    expect(wassat_obligation_refute(unsat, clock_ms() + 10000, i64[1])).to eq(true)

  it "writes the empty clause when unit clauses already conflict" ->
    rows = ["-3", "-4", "-1 -3", "-2 -4", "1", "-1"]
    unsat = wassat_parse_cnf_native("p cnf 4 [rows.size]\n" + rows.join(" 0\n") + " 0\n")
    file = "/tmp/wassat-obligation-[clock_ms()].drat"
    begin
      expect(wassat_obligation_refute(unsat, clock_ms() + 10000, i64[3], 0, file, false)).to eq(true)
      expect(File.read(file)).to eq("0\n")
    ensure
      File.delete(file) if File.exist?(file)

spec_summary

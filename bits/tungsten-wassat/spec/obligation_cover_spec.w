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

spec_summary

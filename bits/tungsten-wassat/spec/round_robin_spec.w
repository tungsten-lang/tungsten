use spec
use ../lib/round_robin

-> robin_example(extra)
  rows = []
  12.times -> (slot)
    dates = []
    6.times -> (r) dates.push(1+6*slot+(slot%2 == 0 ? r : 5-r))
    rows.push(dates.join(" "))
  rows.push(extra)
  wassat_parse_cnf_native("p cnf 73 [rows.size]\n"+rows.join(" 0\n")+" 0\n")

describe "Double round robin scheduling" ->
  it "plays every ordered fixture once and every team once per round" ->
    5.times -> (i)
      n = 4+2*i
      rounds = 2*(n-1)
      values = i8[1+n*(n-1)*rounds]
      wassat_robin_fixtures(n,values)
      played = i32[n*rounds]
      n.times -> (a)
        n.times -> (b)
          if a != b
            count = 0
            rounds.times -> (r)
              if values[wassat_robin_match(a,b,r,n)] == 1
                count += 1
                played[a*rounds+r] += 1
                played[b*rounds+r] += 1
                reverse = wassat_robin_match(b,a,rounds-r-1,n)
                expect(values[reverse]).to eq(1)
            expect(count).to eq(1)
      played.size.times -> (k) expect(played[k]).to eq(1)

  it "extends a schedule and checks additional constraints" ->
    f = robin_example("73")
    model = wassat_robin_model(f,clock_ms()+10000)
    expect(model[72]).to eq(73)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(wassat_robin_model(robin_example("-13"),clock_ms()+10000)).to eq(nil)

  it "requires every date row and respects the deadline" ->
    f = robin_example("73")
    expect(wassat_robin_model(f,clock_ms()-1)).to eq(nil)
    f["flat_lits"][2] = 7
    expect(wassat_robin_model(f,clock_ms()+10000)).to eq(nil)

  it "rejects forbidden fixtures and shared limits on both legs" ->
    x = wassat_robin_match(1,2,0,8)
    y = wassat_robin_match(2,1,13,8)
    z = wassat_robin_match(1,2,1,8)
    f = wassat_parse_cnf_native("p cnf 1110 3\n-[x] 1109 0\n-[y] 1109 0\n-[z] 0\n")
    calendar = WassatCalendar.new(8)
    expect(calendar.read(f["flat_lits"],f["flat_offs"],f["flat_lens"],3,1110)).to eq(true)
    calendar.prepare
    expect(calendar.initialize_games).to eq(false)
    expect(calendar.option(0,1,2,0)).to eq(false)
    expect(calendar.option(1,1,2,1)).to eq(false)
    expect(calendar.option(2,1,2,2)).to eq(true)

  it "checks the residual budget before extending a proposal" ->
    f = wassat_parse_cnf_native("p cnf 3 2\n1 2 0\n-2 3 0\n")
    expect(wassat_residual_model(f,i8[4],clock_ms()+10000,1)).to eq(nil)
    model = wassat_residual_model(f,i8[4],clock_ms()+10000,2)
    expect(wassat_model_satisfies?(f,model)).to eq(true)

spec_summary

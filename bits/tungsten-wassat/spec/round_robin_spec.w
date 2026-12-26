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

  it "discards redundant pairs but enforces a venue restriction" ->
    # Two dates of one fixture, then two teams sharing an opponent.
    x = wassat_robin_match(0,1,0,8)
    y = wassat_robin_match(0,1,1,8)
    z = wassat_robin_match(2,1,0,8)
    rows = "-[x] -[y] 0\n-[x] -[z] 0\n"
    f = wassat_parse_cnf_native("p cnf 1110 2\n"+rows)
    calendar = WassatCalendar.new(8)
    expect(calendar.read(f["flat_lits"],f["flat_offs"],f["flat_lens"],2,1110)).to eq(false)
    # The first home flag starts immediately after all game variables.
    f = wassat_parse_cnf_native("p cnf 1110 3\n"+rows+"785 0\n")
    calendar = WassatCalendar.new(8)
    expect(calendar.read(f["flat_lits"],f["flat_offs"],f["flat_lens"],3,1110)).to eq(true)
    calendar.prepare
    expect(calendar.pattern(clock_ms()+30000)).to eq(true)
    expect(calendar.home(0,0)).to eq(1)
    expect(calendar.initialize_games).to eq(true)
    expect(calendar.move(1)).to eq(true)

  it "chooses dates and orientations for both legs with a break limit" ->
    f = robin_example("73")
    first = i32[14]
    inputs = i32[40]
    kind = i8[13]
    high = i32[13]
    first[13] = 40
    40.times -> (i) inputs[i] = 97+i
    kind[12] = 1
    high[12] = 18
    flex = WassatFlexCalendar.new(4)
    expect(flex.setup(13,first,inputs,kind,i32[13],high)).to eq(true)
    model = flex.search(f,clock_ms()+30000)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    played = i32[24]
    4.times -> (a)
      4.times -> (b)
        if a < b
          halves = i32[2]
          6.times -> (r)
            x = wassat_robin_match(a,b,r,4)
            y = wassat_robin_match(b,a,r,4)
            if model[x-1] > 0 || model[y-1] > 0
              halves[r / 3] += 1
              played[6*a+r] += 1
              played[6*b+r] += 1
          expect(halves[0]).to eq(1)
          expect(halves[1]).to eq(1)
    24.times -> (i) expect(played[i]).to eq(1)

  it "checks the residual budget before extending a proposal" ->
    f = wassat_parse_cnf_native("p cnf 3 2\n1 2 0\n-2 3 0\n")
    expect(wassat_residual_model(f,i8[4],clock_ms()+10000,1)).to eq(nil)
    model = wassat_residual_model(f,i8[4],clock_ms()+10000,2)
    expect(wassat_model_satisfies?(f,model)).to eq(true)

spec_summary

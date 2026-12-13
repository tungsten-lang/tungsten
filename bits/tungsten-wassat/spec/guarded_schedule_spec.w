use spec
use ../lib/wassat

# Two lessons of a single course have nine periods each. They must share
# a room and a selector, but cannot occupy the same period. Every (room,
# selector) pair has one flag, shared by all periods of both lessons.
-> schedule_fixture(mode = "")
  lines = ["1 2 0", "-1 -2 0", "-21 -22 0",
           "3 4 5 6 7 8 9 10 11 0", "12 13 14 15 16 17 18 19 20 0"]
  t = 3
  while t <= 20
    lines.push("-[t] -[t+9] 0") if t < 12
    unless t == 3 && mode == "no rooms"
      lines.push("21 -[t] 22 0")
    [21,22].each -> (r)
      [1,2].each -> (a)
        z = 22 + 2*(r-21) + a
        unless mode == "missing" && r == 22 && a == 1
          lines.push("-[a] [z] -[t] -[r] 0")
        # With swapped selectors, any chosen flag would require both 1
        # and 2. Only the final clause replay sees the damaged converse.
        other = mode == "swapped" ? 3-a : a
        lines.push("-[z] -[r] [other] -[t] 0")
    t += 1
  lines.push("-3 -21 -1 25 0") if mode == "inconsistent"
  lines.push("3 4 5 6 7 8 9 10 11 0") if mode == "overlap"
  lines.push("-1 2 0") if mode == "unsupported"
  lines = lines.reverse if mode == "reverse"
  wassat_parse_cnf_native("p cnf 27 [lines.size]\n" + lines.join("\n") + "\n")

describe "Guarded timetable proposals" ->
  it "reconstructs selectors, rooms and shared flags after reordering clauses" ->
    ["","reverse"].each -> (mode)
      f = schedule_fixture(mode)
      r = wassat_schedule_model(f,clock_ms()+10000)
      expect(r["lane"]).to eq("guarded_schedule")
      expect(r["meta"][0]).to eq(2)
      expect(r["meta"][1]).to eq(72)
      expect(wassat_model_satisfies?(f,r["model"])).to eq(true)
      expect(r["model"][26]).to eq(-27)

  it "declines a zero-conflict proposal that fails the original clauses" ->
    f = schedule_fixture("swapped")
    until_ms = clock_ms()+10000
    index = wassat_schedule_index(f,until_ms)
    opts = wassat_schedule_options(f,index,until_ms)
    m = i64[5]; m[2] = 1
    expect(wassat_schedule_trial(index,opts,27,i32[2],m,until_ms)).to eq(true)
    expect(wassat_schedule_model(f,until_ms)).to eq(nil)

  it "declines missing or inconsistent guards and unsupported rows" ->
    ["no rooms","missing","inconsistent","overlap","unsupported"].each -> (mode)
      expect(wassat_schedule_model(schedule_fixture(mode),clock_ms()+10000)).to eq(nil)

  it "rejects invalid storage and exhausted deadlines before search" ->
    f = schedule_fixture
    expect(wassat_schedule_model(f,clock_ms())).to eq(nil)
    f["flat_offs"][0] = -1
    expect(wassat_schedule_model(f,clock_ms()+10000)).to eq(nil)
    f["flat_offs"][0] = 0; f["flat_lits"][0] = 28
    expect(wassat_schedule_model(f,clock_ms()+10000)).to eq(nil)

  it "removing one use of a resource keeps the other use active" ->
    # Two uses of +2 forbid both -2 and the binary neighbour +3.
    data = i32[2]; data[0] = 2; data[1] = -4
    head = i32[6]; head[3] = 1; head[4] = 1; head[5] = 1
    adj = i32[1]; adj[0] = 3
    penalty = i32[9]
    [1,1,-1,-1].each_with_index -> (delta,j)
      wassat_schedule_adjust(data,0,2,head,adj,penalty,4,delta)
      n = j < 2 ? j+1 : 3-j
      expect(penalty[2]).to eq(n)
      expect(penalty[7]).to eq(n)
      expect(penalty[8]).to eq(n)
      expect(wassat_schedule_cost(data,0,2,penalty,4)).to eq(0)

spec_summary

# spec: compiled -- native DIMACS buffers and model replay
use spec
use ../lib/wassat

# The first five rows require two of 1..5. All pairs except {1,2}
# conflict. The next four rows share variable 6. Choosing two of 7..10
# would also cover them, but 6..10 conflict pairwise.
-> grouped_cover_fixture(extra = "")
  n = extra == "" ? 28 : 29
  text = "p cnf 10 [n]\n"
  text += "2 3 4 5 0\n1 3 4 5 0\n1 2 4 5 0\n1 2 3 5 0\n1 2 3 4 0\n"
  text += "6 8 9 10 0\n7 6 9 10 0\n7 8 6 10 0\n7 8 9 6 0\n"
  text += "-1 -3 0\n-1 -4 0\n-1 -5 0\n-2 -3 0\n-2 -4 0\n-2 -5 0\n"
  text += "-3 -4 0\n-3 -5 0\n-4 -5 0\n-7 -8 0\n-7 -9 0\n-7 -10 0\n"
  text += "-6 -7 0\n-6 -8 0\n-6 -9 0\n-6 -10 0\n"
  text += "-8 -9 0\n-8 -10 0\n-9 -10 0\n"
  wassat_parse_cnf_native(text + extra)

describe "Grouped positive cover" ->
  it "gives distributed restarts exactly the serial shuffle stream" ->
    state = 123
    n = 0
    [0, 1, 2, 3, 64, 511, 8193, 65535].each -> (target)
      while n < target
        state = (state*1664525+1013904223) & 4294967295
        n += 1
      expect(wassat_grouped_skip(target)).to eq(state)

  it "releases triple exclusions when a repair drops a prior choice" ->
    ban = i64[12]
    wassat_grouped_ban(ban, 4, 2)
    live = i64[4]
    live[0] = 7
    path = i64[3]
    wassat_grouped_place(3, 1, ban, live, path, 0, 0)
    wassat_grouped_place(3, 1, ban, live, path, 1, 1)
    expect(live[2]).to eq(0)
    live[0] = 7
    wassat_grouped_place(3, 1, ban, live, path, 0, 1)
    expect(live[1]).to eq(5)

  it "scores moves without consuming any of the parent's choices" ->
    ban = i64[12]
    wassat_grouped_ban(ban,4,2)
    live = i64[4]
    path = i64[3]
    live[0] = 7
    wassat_grouped_place(3,1,ban,live,path,0,0)
    child = wassat_grouped_exclusions(3,1,ban,live,path,1,1)
    expect(live[child]).to eq(4)
    expect(live[1]).to eq(6)
    wassat_grouped_place(3,1,ban,live,path,1,2)
    expect(live[2]).to eq(2)

  it "lets a shared choice finish a two-hit demand on the guided walk" ->
    rows = i64[1]
    rows[0] = 7
    hit = i64[3]
    hit[0] = 1
    hit[1] = 1
    hit[2] = 1
    single = i64[3]
    single[2] = 1
    shortcut = i64[1]
    shortcut[0] = 2
    live = i64[3]
    live[0] = 4
    work = i64[7]
    guide = wassat_grouped_guide
    work[1] = 10
    path = i64[2]
    ok = wassat_grouped_visit(3,1,rows,hit,single,i64[1],shortcut,i64[12],i64[3],
                              live,i64[128],path,work,i64[3],1,1,0,guide)
    expect(ok).to eq(true)
    expect(work[3]).to eq(1)
    expect(path[0]).to eq(2)
    live[0] = 1
    ok = wassat_grouped_visit(3,1,rows,hit,single,i64[1],shortcut,i64[12],i64[3],
                              live,i64[128],path,work,i64[3],1,1,0,guide)
    expect(ok).to eq(false)

  it "publishes only complete exchange covers and observes cancellation" ->
    hit = i64[4]
    single = i64[4]
    order = i64[4]
    i = 0
    while i < 4
      hit[i] = (1 << i) | (1 << ((i+1)%4))
      order[i] = i
      i += 1
    ban = i64[20]
    offsets = i32[21]
    entries = i16[0]
    stop = i64[3]
    answer = i64[12]
    wassat_exchange_search(4,15,4,hit,single,order,ban,offsets,entries,clock_ms()-1,1,stop,answer)
    expect(wassat_stop_status(stop)).to eq(0)
    wassat_exchange_search(4,15,4,hit,single,order,ban,offsets,entries,clock_ms()+1000,1,stop,answer)
    expect(wassat_stop_status(stop)).to eq(1)
    expect(answer[1]).to eq(4)
    expect(answer[2]).to eq(5)
    mask = 0
    i = 0
    while i < 4
      mask |= 1 << answer[3+i]
      i += 1
    expect(mask).to eq(15)
    answer[1] = 0
    wassat_exchange_search(4,15,4,hit,single,order,ban,offsets,entries,clock_ms()+1000,1,stop,answer)
    expect(answer[1]).to eq(0)

  it "recovers both types of demand and verifies the resulting sparse model" ->
    f = grouped_cover_fixture("-6 -4 -1 0\n")
    res = wassat_specialists_solve(f, {"status": 0})
    expect(res["lane"]).to eq("grouped_cover")
    expect(res["samples"]).to eq(2)
    expect(res["bits"]).to eq(3)
    expect(res["model"]).to eq([1, 2, -3, -4, -5, 6, -7, -8, -9, -10])
    expect(wassat_model_satisfies?(f, res["model"])).to eq(true)

  it "handles overlaps, isolated variables, the sign bit and a second word" ->
    text = "p cnf 128 9\n"
    text += "64 65 3 4 0\n64 65 3 5 0\n64 65 4 5 0\n64 3 4 5 0\n65 3 4 5 0\n"
    text += "64 65 127 128 0\n-3 -4 0\n-3 -5 0\n-5 -4 0\n"
    f = wassat_parse_cnf_native(text)
    res = wassat_grouped_cover(f, {"status": 0}, clock_ms()+1000)
    expect(res["status"]).to eq(1)
    expect(wassat_model_satisfies?(f, res["model"])).to eq(true)

  it "makes no refutation when a triple rules out the only cover" ->
    f = grouped_cover_fixture("-2 -6 -1 0\n")
    res = wassat_grouped_cover(f, {"status": 0}, clock_ms()+1000)
    expect(res["status"]).to eq(0)
    expect(res.has_key?("model")).to eq(false)

  it "leaves unsupported clauses and repeated literals to general search" ->
    ["-2 3 0\n", "2 3 4 0\n", "1 2 3 3 0\n", "-1 -2 -2 0\n"].each -> (extra)
      res = wassat_grouped_cover(grouped_cover_fixture(extra), {"status": 0}, clock_ms()+1000)
      expect(res["status"]).to eq(0)

  it "respects a spent deadline and a one-node cap" ->
    f = grouped_cover_fixture
    expect(wassat_grouped_cover(f, {"status": 0}, clock_ms()-1)["status"]).to eq(0)
    expect(wassat_grouped_cover(f, {"status": 0}, clock_ms()+1000, 1)["status"]).to eq(0)

spec_summary

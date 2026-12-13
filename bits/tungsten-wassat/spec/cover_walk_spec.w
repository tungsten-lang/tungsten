# spec: compiled -- native DIMACS and checked model replay
use spec
use ../lib/wassat

-> cover_walk_fixture(extra = "")
  count = extra == "" ? 13 : 14
  text = "p cnf 6 [count]\n"
  text += "1 0\n2 3 4 5 6 0\n3 4 5 6 0\n3 4 5 0\n1 3 5 0\n1 2 3 4 0\n"
  text += "-1 -2 0\n-2 -3 0\n-3 -4 0\n-4 -5 0\n-5 -6 0\n-6 -1 0\n-2 -1 0\n"
  wassat_parse_cnf_native(text+extra)

describe "Weighted conflict cover proposals" ->
  it "identifies a unique center by exclusions even away from the head of a row" ->
    row = i64[4]
    row[1] = 3
    row[2] = 2
    row[3] = 1
    adj = i32[16]
    adj[4*2+1] = 1
    adj[4*1+2] = 1
    expect(wassat_cover_center(row,1,3,adj,4)).to eq(0)
    adj[4*2+3] = 1
    adj[4*3+2] = 1
    expect(wassat_cover_center(row,1,3,adj,4)).to eq(2)
    adj[4*1+3] = 1
    adj[4*3+1] = 1
    expect(wassat_cover_center(row,1,3,adj,4)).to eq(0)

  it "evicts in row order on a relabeled cycle of overlapping stars" ->
    text = "p cnf 4 8\n4 2 1 0\n2 4 3 0\n3 2 1 0\n1 3 4 0\n"
    f = wassat_parse_cnf_native(text+"-4 -2 0\n-2 -3 0\n-3 -1 0\n-1 -4 0\n")
    adj = i32[25]
    centers = i32[5]
    m = i64[5]
    ok = wassat_cover_walk_decode(f["flat_lits"],f["flat_offs"],f["flat_lens"],
      4,8,i32[5],i32[25],adj,5,centers,m)
    expect(ok).to eq(true)
    expect(m[4]).to eq(4)
    expect(centers[2]).to eq(2)
    expect(adj[4*5+1]).to eq(2)
    expect(adj[4*5+2]).to eq(1)
    answer = wassat_cover_walk(f,{"status": 0},clock_ms()+1000)
    expect(answer["status"]).to eq(1)
    expect(wassat_model_satisfies?(f,answer["model"])).to eq(true)

  it "preserves a forced selection and deduplicates reversed edges" ->
    f = cover_walk_fixture()
    answer = wassat_cover_walk(f,{"status": 0},clock_ms()+1000)
    expect(answer["status"]).to eq(1)
    expect(answer["model"][0]).to eq(1)
    expect(answer["model"][1]).to eq(-2)
    expect(wassat_model_satisfies?(f,answer["model"])).to eq(true)

  it "drops a proposal that violates an ignored implication" ->
    f = cover_walk_fixture("-1 2 0\n")
    answer = wassat_cover_walk(f,{"status": 0},clock_ms()+1000)
    expect(answer["status"]).to eq(0)

  it "does not report a refutation for an unsupported row" ->
    f = cover_walk_fixture("3 4 3 0\n")
    answer = wassat_cover_walk(f,{"status": 0},clock_ms()+1000)
    expect(answer["status"]).to eq(0)

  it "honors the deadline" ->
    answer = wassat_cover_walk(cover_walk_fixture(),{"status": 0},clock_ms()-1)
    expect(answer["status"]).to eq(0)

spec_summary

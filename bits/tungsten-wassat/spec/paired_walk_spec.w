# spec: compiled -- native DIMACS and model replay
use spec
use ../lib/wassat

# Forbid every four-bit assignment except the requested one. Pair order,
# signs and variable order within a pair change across clauses.
-> paired_walk_fixture(keep)
  n = keep < 0 ? 16 : 15
  text = "p cnf 4 [n]\n"
  x = 0
  while x < 16
    if x != keep
      a = (x&1) == 0 ? 1 : -1
      b = (x&2) == 0 ? 2 : -2
      c = (x&4) == 0 ? 3 : -3
      d = (x&8) == 0 ? 4 : -4
      text += (x&1) == 0 ? "[a] [c] [d] [b] 0\n" : "[b] [d] [c] [a] 0\n"
    x += 1
  wassat_parse_cnf_native(text)

describe "Walk over paired-bit tuples" ->
  it "keeps the search trajectory when DIMACS numbers change" ->
    a = wassat_parse_cnf_native("p cnf 6 3\n1 2 3 4 0\n5 6 -3 -4 0\n-2 -1 6 5 0\n")
    b = wassat_parse_cnf_native("p cnf 6 3\n6 4 3 1 0\n2 5 -3 -1 0\n-4 -6 5 2 0\n")
    x = wassat_paired_walk(a,{"status": 0},clock_ms()+500)
    y = wassat_paired_walk(b,{"status": 0},clock_ms()+500)
    expect(x["status"]).to eq(1)
    expect(y["status"]).to eq(1)
    expect(x["trials"]).to eq(y["trials"])
    perm = [6,4,3,1,2,5]
    v = 0
    while v < 6
      expect(x["model"][v] > 0).to eq(y["model"][perm[v]-1] > 0)
      v += 1

  it "reconstructs all possible planted assignments" ->
    x = 0
    while x < 16
      f = paired_walk_fixture(x)
      res = wassat_paired_walk(f,{"status": 0},clock_ms()+500)
      expect(res["status"]).to eq(1)
      expect(wassat_model_satisfies?(f,res["model"])).to eq(true)
      x += 1

  it "declines inconsistent pairings and repeated scope variables" ->
    f = wassat_parse_cnf_native("p cnf 4 2\n1 2 3 4 0\n1 3 2 4 0\n")
    expect(wassat_paired_walk(f,{"status": 0},clock_ms()+500)["status"]).to eq(0)
    f = wassat_parse_cnf_native("p cnf 4 1\n1 2 -2 -1 3 4 0\n")
    expect(wassat_paired_walk(f,{"status": 0},clock_ms()+500)["status"]).to eq(0)
    f = wassat_parse_cnf_native("p cnf 6 1\n1 2 3 4 0\n")
    expect(wassat_paired_walk(f,{"status": 0},clock_ms()+500)["status"]).to eq(0)

  it "falls through when no witness is found" ->
    f = paired_walk_fixture(-1)
    expect(wassat_paired_walk(f,{"status": 0},clock_ms()+10)["status"]).to eq(0)

spec_summary

use spec
use ../lib/wassat

-> table_check(text)
  f = wassat_parse_cnf_native(text)
  work = i64[6]
  model = wassat_table_circuit(f,clock_ms()+10000,work)
  { "found": model != nil && wassat_model_satisfies?(f,model), "work": work, "model": model }

-> table_all_high(n)
  # A chain of AND definitions. Only the very last assignment succeeds.
  text = "p cnf [2*n-1] [3*(n-1)+1]\n"
  a = 1; b = 2
  while b <= n
    y = n+b-1
    text += "[-y] [a] 0\n[y] [-b] [-a] 0\n[-y] [b] 0\n"
    a = y; b += 1
  text + "[a] 0\n"

describe "Truth table circuit proposals" ->
  it "schedules disordered output numbers and checks multiple assertions" ->
    text = "p cnf 4 9\n-2 4 0\n-2 1 0\n2 -1 -4 0\n-3 1 4 0\n-3 -1 -4 0\n3 -1 4 0\n3 1 -4 0\n3 0\n-2 0\n"
    r = table_check(text)
    expect(r["found"]).to eq(true)
    expect(r["work"][0]).to eq(2)
    expect(r["work"][1]).to eq(2)
    expect(r["work"][5]).to eq(2)

  it "uses the high bit of the last batch and handles more than one block" ->
    r = table_check(table_all_high(13))
    expect(r["found"]).to eq(true)
    expect(r["work"][3]).to eq(128)
    expect(r["work"][4]).to eq(64)
    expect(r["model"][12]).to eq(13)

  it "folds constants and rejects incompatible assertions" ->
    a = table_check("p cnf 3 6\n1 0\n-2 0\n-3 1 0\n-3 2 0\n3 -1 -2 0\n-3 0\n")
    expect(a["found"]).to eq(true)
    expect(a["work"][2]).to eq(0)
    b = table_check("p cnf 3 6\n1 0\n-2 0\n-3 1 0\n-3 2 0\n3 -1 -2 0\n3 0\n")
    expect(b["found"]).to eq(false)

  it "declines partial, ambiguous and cyclic definitions" ->
    expect(table_check("p cnf 3 2\n-3 1 0\n3 -1 -2 0\n")["found"]).to eq(false)
    expect(table_check("p cnf 2 3\n-2 1 0\n2 1 0\n2 -1 0\n")["found"]).to eq(false)
    expect(table_check("p cnf 2 4\n-1 2 0\n1 -2 0\n2 -1 0\n-2 1 0\n")["found"]).to eq(false)

  it "respects the input and time bounds" ->
    expect(table_check(table_all_high(33))["found"]).to eq(false)
    f = wassat_parse_cnf_native(table_all_high(4))
    expect(wassat_table_circuit(f,clock_ms()-1,i64[6]) == nil).to eq(true)

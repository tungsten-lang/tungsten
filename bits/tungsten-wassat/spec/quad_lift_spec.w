use spec
use ../lib/wassat

# Place two blocks before a regular tail so the production size and shape
# gates apply. In the mixed case the second block forces variable 1 while
# the first requires 3 and 5. All three can coexist in the original CNF.
-> quad_fixture(mixed)
  rows = []; negatives = []
  b = 0
  while b < 100
    x = b*8
    a = [x+1,x+2]; u = [x+3,x+4]; v = [x+5,x+6]; d = [x+7,x+8]
    if mixed && b == 1
      a = [1,2]; u = [7,8]; v = [5,6]; d = [3,4]
    [a+v,a+u,u+d,v+d].each -> (row)
      rows.push(row.join(" ")+" 0")
      unless mixed && b < 2
        j = 0
        while j < 4
          k = j+1
          while k < 4
            # One missing cross pair is fine when each endpoint still
            # excludes the entire other neighbouring quadrant.
            unless row[j] == 1 && row[k] == 3
              negatives.push("-[row[j]] -[row[k]] 0")
            k += 1
          j += 1
    b += 1
  if mixed
    [2,4,6,7,8].each -> (v) rows.push("-[v] 0")
    # Repeated edges cannot stand in for missing exclusions.
    rows.push("-1 -4 0"); rows.push("-4 -1 0")
  all = rows+negatives
  wassat_parse_cnf_native("p cnf 800 [all.size]\n"+all.join("\n")+"\n")

describe "Four-row block selectors" ->
  it "orders by incidence and restores original numbers including unused variables" ->
    offs = i64[5]; offs[1] = 3; offs[2] = 5; offs[3] = 6; offs[4] = 7
    vars = i64[7]; vars[0] = 2; vars[1] = 3; vars[2] = 4
    vars[3] = 3; vars[4] = 5; vars[5] = 4; vars[6] = 2
    q0 = i64[6]; q0[5] = 1
    q1 = i64[6]; q1[2] = 3; q1[3] = 1; q1[4] = 2
    rank = wassat_quad_order(offs,vars,q0,q1,5,4)
    expect([rank[1],rank[2],rank[3],rank[4],rank[5]]).to eq([5,3,1,2,4])
    output = WassatModelOutput.new({"nvars": 5},false)
    output.quad_shift = 1; output.quad_rank = rank
    mapped = output.project([1,2,-3,4,-5,-6])
    expected = [-1,2,3,-4,-5]
    expected.each_with_index -> (lit,i) expect(mapped[i]).to eq(lit)
    expect(output.project(expected)).to eq(expected)

  it "declines a satisfiable formula that needs both selector polarities" ->
    f = quad_fixture(true)
    model = i64[800]
    v = 1
    while v <= 800
      chosen = v <= 16 ? (v == 1 || v == 3 || v == 5) : (v%8 == 1 || v%8 == 7)
      model[v-1] = chosen ? v : 0-v
      v += 1
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(wassat_try_quad_block_lift(f)).to eq(nil)

  it "removes covered rows and cross pairs but keeps within-quadrant exclusions" ->
    f = quad_fixture(false)
    lifted = wassat_try_quad_block_lift(f)
    expect(lifted["quad_shift"]).to eq(100)
    expect(lifted["flat_ncl"] < f["flat_ncl"]).to eq(true)
    model = i64[900]
    i = 1
    while i <= 100
      model[i-1] = 0-i
      i += 1
    v = 1
    while v <= 800
      model[99+v] = v%8 == 1 || v%8 == 7 ? v+100 : 0-v-100
      v += 1
    expect(wassat_model_satisfies?(lifted,model)).to eq(true)
    projected = wassat_project_quad_model(model,100,800,lifted["quad_rank"])
    expect(wassat_model_satisfies?(f,projected)).to eq(true)
    model[101] = 102
    expect(wassat_model_satisfies?(lifted,model)).to eq(false)

spec_summary

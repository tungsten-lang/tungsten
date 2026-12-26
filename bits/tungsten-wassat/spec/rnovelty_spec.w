use spec
use ../lib/wassat

describe "R-Novelty+ model search" ->
  it "reproduces the MT19937 reference sequence across ring boundaries" ->
    rng = wassat_mt19937(5489)
    expect(wassat_mt_draw(rng)).to eq(3499211612)
    expect(wassat_mt_draw(rng)).to eq(581869302)
    expect(wassat_mt_draw(rng)).to eq(3890346734)
    i = 3
    while i < 623
      draw = wassat_mt_draw(rng)
      i += 1
    expect(wassat_mt_draw(rng)).to eq(4020325887)
    expect(wassat_mt_draw(rng)).to eq(4178893912)

  it "breaks score ties by age and order and avoids the youngest at a gap of one" ->
    data = i32[3]
    data[0] = 3; data[1] = 1; data[2] = 2
    score = i32[4]; age = i64[4]
    expect(wassat_rnovelty_pick(data,0,3,score,age)).to eq(3)
    age[3] = 4; age[1] = 3
    expect(wassat_rnovelty_pick(data,0,3,score,age)).to eq(2)
    score[3] = -1
    expect(wassat_rnovelty_pick(data,0,3,score,age)).to eq(2)
    score[3] = -2
    expect(wassat_rnovelty_pick(data,0,3,score,age)).to eq(3)
    expect(wassat_rnovelty_pick(data,1,1,score,age)).to eq(1)

  it "finds a model with both orderings without changing the input" ->
    f = wassat_parse_cnf_native("p cnf 11 6\n3 10 -2 0\n-10 2 0\n-3 11 0\n3 0\n2 0\n-10 0\n")
    ls = f["flat_lits"] ## i64[]
    stop = clock_ms()+10000
    work = i64[4]
    m = wassat_rnovelty(f,stop,work,1,true,2,100)
    expect(m != nil && wassat_model_satisfies?(f,m)).to eq(true)
    expect(work[1]).to eq(0)
    expect(work[2]).to eq(work[0])
    expect(ls[0]).to eq(3)
    expect(ls[1]).to eq(10)
    expect(ls[2]).to eq(-2)
    m = wassat_rnovelty(f,stop,work,1,false,0,100)
    expect(m != nil && wassat_model_satisfies?(f,m)).to eq(true)

  it "skips draws for unused leading variables and counts the initial assignment" ->
    f = wassat_parse_cnf_native("p cnf 1 1\n1 0\n")
    stop = clock_ms()+10000
    work = i64[4]
    expect(wassat_rnovelty(f,stop,work,5489,false,0,1) == nil).to eq(true)
    expect(work[0]).to eq(1)
    expect(work[3]).to eq(1)
    expect(wassat_rnovelty(f,stop,work,5489,false,0,2) != nil).to eq(true)
    expect(work[0]).to eq(2)
    expect(wassat_rnovelty(f,stop,work,5489,false,3,1) != nil).to eq(true)
    expect(work[0]).to eq(1)

  it "stops on a contradiction without making an UNSAT claim" ->
    f = wassat_parse_cnf_native("p cnf 2 4\n1 -2 0\n1 2 0\n-1 2 0\n-1 -2 0\n")
    work = i64[4]
    m = wassat_rnovelty(f,clock_ms()+10000,work,0,true,0,128)
    expect(m == nil).to eq(true)
    expect(work[0]).to eq(128)
    expect(work[1]).to eq(1)
    expect(work[2]).to eq(1)
    expect(work[3]).to eq(1)

  it "declines repeated variables, empty clauses, bad parameters and expired budgets" ->
    stop = clock_ms()+10000
    work = i64[4]
    f = wassat_parse_cnf_native("p cnf 2 1\n1 2 0\n")
    expect(wassat_rnovelty(f,clock_ms()-1,work,1) == nil).to eq(true)
    expect(wassat_rnovelty(f,stop,work,4294967296) == nil).to eq(true)
    expect(wassat_rnovelty(f,stop,work,0,true,65536) == nil).to eq(true)
    expect(wassat_rnovelty(f,stop,work,0,true,0,0) == nil).to eq(true)
    ls = f["flat_lits"] ## i64[]
    ls[1] = 1
    expect(wassat_rnovelty(f,stop,work,1) == nil).to eq(true)
    ls[1] = -1
    expect(wassat_rnovelty(f,stop,work,1) == nil).to eq(true)
    g = wassat_parse_cnf_native("p cnf 2 1\n0\n")
    expect(wassat_rnovelty(g,stop,work,1) == nil).to eq(true)
    expect(work[0]).to eq(0)

spec_summary

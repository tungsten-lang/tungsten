use spec
use ../lib/guarded_demand

# Each guard requires a witness in both sets and removes one from each.
# The last variable is a shared alternative to activating all guards.
-> guarded_fixture(force)
  rows = []
  g = 1
  while g <= 3
    rows.push("[-g] 4 5 6 0")
    rows.push("[-g] 7 8 9 0")
    rows.push("[-g] [-g-3] 0")
    rows.push("[-g] [-g-6] 0")
    rows.push("[g] 10 0")
    g += 1
  rows.push("-10 0") if force
  wassat_parse_cnf_native("p cnf 10 [rows.size]\n"+rows.join("\n")+"\n")

describe "Guarded witness search" ->
  it "checks every clause including constraints outside the projection" ->
    work = i64[4]
    f = guarded_fixture(false)
    model = wassat_guarded_demand_model(f,clock_ms()+10000,work)
    expect(work[0]).to eq(3)
    expect(work[1]).to eq(6)
    expect(model != nil).to eq(true)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    expect(wassat_guarded_demand_model(guarded_fixture(true),clock_ms()+10000,i64[4]) == nil).to eq(true)
    expect(wassat_guarded_demand_model(f,clock_ms()-1,i64[4]) == nil).to eq(true)

  it "counts the effect of each flip once even with shared blockers" ->
    owner = i32[2]
    owner[1] = 1
    start = i32[3]
    start[1] = 2
    start[2] = 4
    options = i64[4]
    options[0] = 3
    options[1] = 6
    options[2] = 5
    options[3] = 4
    delta = i32[3]
    active = 0
    while active < 8
      # Demand zero needs guard zero and either one or two to fail.
      # Demand one fails when both guards one and two are active.
      costs = [0,0,0,1,0,1,1,2]
      bad = wassat_demand_delta(active,2,owner,start,options,delta)
      expect(bad).to eq(costs[active])
      j = 0
      while j < 3
        expect(bad+delta[j]).to eq(costs[active ^ (1 << j)])
        j += 1
      active += 1

spec_summary

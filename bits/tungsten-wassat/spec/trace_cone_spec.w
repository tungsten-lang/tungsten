use spec
use ../lib/trace_cone
use circuit_cone_fixtures

# The first seven gates flag a rising edge among the enable pins.
# The last gate normally requires the first flag and (2 & 3) to be
# false. Requiring a rising edge instead rules out the all-on phase.
-> trace_fixture(edge, compact = false)
  rows = [[1]]
  i = 4
  while i < 11
    v = i+8
    rows.push([-v,-i])
    rows.push([-v,i+1])
    rows.push([v,i,-i-1]) if i == 4
    i += 1
  rows.push([19,-2,-3])
  rows.push([-20,edge])
  rows.push([-20,-19])
  rows.push([20])
  f = cone_fixture_flat(rows,20)
  if compact
    ls = i32[f["flat_nlits"]]
    cs = i32[rows.size+1]
    ls.size.times -> (j) ls[j] = f["flat_lits"][j]
    rows.size.times -> (j) cs[j] = f["flat_offs"][j]
    cs[rows.size] = ls.size
    f["flat_lits"] = ls
    f["flat_offs"] = cs
    f["flat_lens"] = i32[0]
    f["flat_lits_bits"] = 32
    f["offs_sentinel"] = true
  f

describe "Ordered AND traces" ->
  it "leaves the enable pins free and replays each model on the original" ->
    [false,true].each -> (compact)
      [-12,12].each -> (edge)
        f = trace_fixture(edge,compact)
        work = i64[6]
        model = wassat_trace_model(f,clock_ms()+30000,work)
        expect(work[0]).to eq(10)
        expect(work[1]).to eq(19)
        expect(work[3]).to eq(28)
        expect(work[5]).to eq(0)
        expect(model == nil).to eq(false)
        expect(wassat_model_satisfies?(f,model)).to eq(true)

  it "can refute all four input pairs through one-sided gates" ->
    rows = [[1],[4,-2,-3],[5,-2,3],[6,2,-3],[7,2,3],
      [-8,-4],[-8,-5],[-9,-6],[-9,-7],[-10,8],[-10,9],[10]]
    f = cone_fixture_flat(rows,10)
    work = i64[6]
    expect(wassat_trace_model(f,clock_ms()+30000,work)).to eq(nil)
    expect(work[5]).to eq(-1)

    # Removing the reverse implication of gate 4 makes this SAT.
    # Completing that definition anyway would give a false refutation.
    rows[1] = [-4,2]
    rows.insert(2,[-4,3])
    f = cone_fixture_flat(rows,10)
    expect(wassat_trace_model(f,clock_ms()+30000,work)).to eq(nil)
    expect(work[5]).to eq(0)
    witness = i64[10]
    10.times -> (i) witness[i] = i >= 3 && i < 7 ? -i-1 : i+1
    expect(wassat_model_satisfies?(f,witness)).to eq(true)

  it "merges reordered gates and folds constants and opposite pins" ->
    gates = i32[18]
    [2,3,3,2,-4,1,5,6,7,-1].each_with_index -> (x,i) gates[8+i] = x
    names = i32[9]
    expect(wassat_trace_fold(gates,4,names,i32[16],clock_ms()+5000)).to eq(1)
    expect(names[4]).to eq(4)
    expect(names[5]).to eq(4)
    expect(names[6]).to eq(-4)
    expect(names[7]).to eq(-1)
    expect(names[8]).to eq(-1)

  it "rejects forward references, missing pairs and expired queries" ->
    f = trace_fixture(-12)
    expect(wassat_trace_model(f,clock_ms()-1,i64[6])).to eq(nil)
    f["flat_lits"][2] = 12
    expect(wassat_trace_read(f,20,i32[42],i8[21],clock_ms()+5000)).to eq(0)
    f = trace_fixture(-12)
    f["flat_lits"][3] = -13
    expect(wassat_trace_read(f,20,i32[42],i8[21],clock_ms()+5000)).to eq(0)

spec_summary

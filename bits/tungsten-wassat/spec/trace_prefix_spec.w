use spec
use ../lib/trace_prefix
use circuit_cone_fixtures

+ PrefixFixture
  -> new
    @rows = []
    @n = 26

  -> both(a,b)
    @n += 1
    @rows.push([0-@n,a])
    @rows.push([0-@n,b])
    @rows.push([@n,0-a,0-b])
    @n

  # Every check asks for x == (enable & data) and for a set bit
  # of x when enable is clear. Reverse one test for a SAT variant.
  -> formula(escape)
    env = both(1,2)
    root = 0
    8.times -> (j)
      enable = j+11
      word = 0
      8.times -> (k)
        x = k+3
        y = both(enable,k+19)
        eq = both(0-both(x,0-y),0-both(0-x,y))
        word = k == 0 ? eq : both(word,eq)
      one = both(3,escape == j ? enable : 0-enable)
      two = both(4,0-enable)
      check = both(both(env,word),0-both(0-one,0-two))
      root = j == 0 ? 0-check : both(root,0-check)
    @rows.push([0-root])
    cone_fixture_flat(@rows,@n)

describe "Ordered trace checks" ->
  it "refutes every disjunct and stops on any satisfiable check" ->
    expect(wassat_trace_prefix(PrefixFixture.new.formula(-1),clock_ms()+30000)).to eq(true)
    [0,3,7].each -> (escape)
      expect(wassat_trace_prefix(PrefixFixture.new.formula(escape),clock_ms()+30000)).to eq(false)

  it "uses only the environment common to all checks reaching a pin" ->
    g = i32[20]
    [1,2,6,3,6,-3,8,4].each_with_index -> (x,i) g[12+i] = x
    owner = wassat_query_storage()
    pins = wassat_tp_pins(g,6,9,[7,9],i32[20],clock_ms()+30000,owner)
    expect(pins[1]).to eq(1)
    expect(pins[2]).to eq(1)
    expect(pins[3]).to eq(4)
    expect(pins[4]).to eq(1)
    z = wassat_query_destroy(owner)

  it "keeps signed assumptions behind a gap in the checks" ->
    g = i32[16]
    [1,2,1,-2,1,2,1,2].each_with_index -> (x,i) g[8+i] = x
    owner = wassat_query_storage()
    b = wassat_tp_shared(g,4,7,[4,5,6,7],i32[16],clock_ms()+30000,owner)
    expect(b).to eq([[1],[],[2],[]])
    b = wassat_tp_shared(g,4,7,[4,5,-2],i32[16],clock_ms()+30000,owner)
    expect(b).to eq([[],[-2],[]])
    z = wassat_query_destroy(owner)

  it "factors a shared predicate and orients signed mux arms" ->
    g = i32[48]
    table = i32[64]
    st = i64[2]
    st[0] = 4
    a = wassat_tp_and(g,table,st,2,3,false)
    b = wassat_tp_and(g,table,st,2,-4,false)
    l = wassat_tp_and(g,table,st,1,-a,false)
    r = wassat_tp_and(g,table,st,-1,-b,false)
    v = wassat_tp_factor(g,table,st,-r,-l)
    expect(g[2*v]).to eq(2)
    mux = g[2*v+1]
    expect(wassat_tp_mux(g,mux)).to eq([1,3,-4])
    expect(wassat_tp_mux(g,-mux)).to eq([1,-3,4])

  it "requires a complete justification of the negative root" ->
    f = cone_fixture_flat([[3,-1,-2],[-3]],3)
    expect(wassat_trace_read(f,3,i32[8],i8[4],clock_ms()+1000,true)).to eq(3)
    f = cone_fixture_flat([[-3,1],[-3,2],[-3]],3)
    expect(wassat_trace_read(f,3,i32[8],i8[4],clock_ms()+1000,true)).to eq(0)
    expect(wassat_trace_prefix(PrefixFixture.new.formula(-1),clock_ms()-1)).to eq(false)

spec_summary

use spec
use ../lib/float_words
use circuit_cone_fixtures

-> float_fixture_decode(rows,n,order,fixed)
  f = cone_fixture_flat(rows,n)
  wassat_fp_decode(f["flat_lits"],f["flat_offs"],f["flat_lens"],i32[6*(n+1)],order,fixed,rows.size)

# A single magnitude, constrained bit for bit except for an optional
# free low bit. This exercises SAT implication, including a countermodel.
+ FloatInputFixture
  ro :n, :input, :width
  -> new(@value,@free)
    @n = 33
    @input = 2
    @width = 1

  -> local(mask,ids,clauses,owner)
    clauses.push([1])
    k = 0
    while k < 31
      v = k+2
      ids[v] = v
      clauses.push([(@value >> k & 1) == 1 ? v : 0-v]) unless @free && k == 0
      k += 1
    32

# Evaluate the reference gates on constants, before comparing them
# with any circuit ports. Literal 1 means true and -1 means false.
+ FloatConstantWords < WassatFloatWords
  -> check(id,expected)
    expected

  -> number(e,m,sign = -1)
    [self.constant(e,8),self.constant(m,23),sign]

describe "Bounded floating-point inequalities" ->
  it "requires total acyclic gates and derives only forced inputs" ->
    order = i32[4]
    fixed = i32[7]
    # 2 = 3 and 4, 3 = !5.
    rows = [[2],[6],[2,-3,-4],[-2,3],[-2,4],[3,5],[-3,-5]]
    expect(float_fixture_decode(rows,6,order,fixed)).to eq(4)
    expect(order[3]).to eq(2)
    expect(fixed[4]).to eq(1)
    expect(fixed[5]).to eq(-1)
    rows.pop
    expect(float_fixture_decode(rows,6,order,i32[7])).to eq(0)
    rows = [[2],[6],[2,-3,-4],[-2,3],[-2,4],[3,2],[-3,-2]]
    expect(float_fixture_decode(rows,6,order,i32[7])).to eq(0)
    rows = [[2],[5],[-2,3,4],[2,-3],[2,-4]]
    fixed = i32[6]
    expect(float_fixture_decode(rows,5,i32[3],fixed)).to eq(3)
    expect(fixed[3]).to eq(0)
    expect(fixed[4]).to eq(0)

  it "declines a satisfiable circuit even with the expected port layout" ->
    # A two-row, one-column layout has 676 primary bits. A single
    # conjunction forces every bit to zero, including the input word.
    rows = [[2],[1353]]
    v = 2
    while v <= 676
      a = 0-(v+675)
      b = v == 676 ? -1352 : v+1
      rows.push([v,0-a,0-b])
      rows.push([0-v,a])
      rows.push([0-v,b])
      v += 1
    f = cone_fixture_flat(rows,1353)
    graph = WassatFloatCircuit.new(f)
    expect(graph.layout).to eq(true)
    expect(graph.width).to eq(1)
    expect(graph.height).to eq(2)
    expect(wassat_float_refute(f,clock_ms()+30000)).to eq(false)

  it "admits only constants and the hidden bit from the exponent cone" ->
    # Bits 35..42 form the exponent. Gates 2..8 compute its OR.
    g = i32[6*45]
    order = i32[42]
    i = 0
    while i < 32
      order[i] = 12+i
      i += 1
    v = 2
    while v <= 11
      order[v+30] = v
      g[6*v] = v <= 8 ? 14 : (v == 10 ? 0 : 1)
      g[6*v+1] = v <= 8 ? 2 : 1
      g[6*v+2] = v == 2 ? 35 : v-1
      g[6*v+3] = 34+v if v <= 8
      v += 1
    addr = i32[45]
    wassat_fp_exponents(g,order,12,12,i32[45],addr)
    expect(addr[35]).to eq(-1)
    expect(addr[7]).to eq(-1)
    expect(addr[8]).to eq(25)
    expect(addr[9]).to eq(26)
    expect(addr[10]).to eq(0)
    expect(addr[11]).to eq(1)
    expect(addr[43]).to eq(-1)

  it "transposes all 64 lanes including the sign bit" ->
    a = i64[64]
    i = 0
    while i < 64
      a[i] = 1 << ((i*3+5) & 63)
      i += 1
    wassat_fp_transpose(a)
    i = 0
    while i < 64
      expect(a[(i*3+5) & 63]).to eq(i == 63 ? 0-(1 << 63) : 1 << i)
      i += 1

  it "eliminates an initially matching wire on a later product batch" ->
    addr = i32[26]
    wires = i32[25]
    wires[0] = 24
    k = 0
    while k < 24
      addr[k+2] = k+2
      wires[k+1] = k+2
      k += 1
    lanes = i64[64]
    buf = i64[16*27]
    code = i32[1]
    factors = i64[1]
    factors[0] = 8388608
    first = i32[48]
    links = i32[1024]
    lits = i32[1024]
    expected = i64[768]
    wassat_fp_batch(code,27,buf,-1024,lanes)
    expect(wassat_fp_compare(addr,wires,buf,factors,-1024,lanes,links,first,lits,expected)).to eq(true)
    wassat_fp_batch(code,27,buf,0,lanes)
    expect(wassat_fp_compare(addr,wires,buf,factors,0,lanes,links,first,lits,expected)).to eq(true)
    buf[16*25+15] = 1
    expect(wassat_fp_compare(addr,wires,buf,factors,0,lanes,links,first,lits,expected)).to eq(false)

  it "checks the encoded magnitude even one ulp above ten" ->
    deadline = clock_ms()+30000
    ten = FloatInputFixture.new(1092616192,false)
    expect(wassat_fp_verify(ten,-1,nil,deadline)).to eq(true)
    expect(wassat_fp_verify(FloatInputFixture.new(1092616192,true),-1,nil,deadline)).to eq(false)
    expect(wassat_fp_verify(ten,-1,nil,clock_ms()-1)).to eq(false)

  it "rounds halfway cases to even and carries into the exponent" ->
    owner = wassat_query_storage()
    w = FloatConstantWords.new(FloatInputFixture.new(0,false),owner,clock_ms()+30000)
    one = w.number(127,0)
    half_ulp = w.number(103,0)
    expect(w.accumulate(1,one,half_ulp)).to eq(one)
    expect(w.accumulate(1,w.number(127,1),half_ulp)).to eq(w.number(127,2))
    expect(w.accumulate(1,w.number(127,8388607),half_ulp)).to eq(w.number(128,0))
    expect(w.accumulate(1,one,w.number(127,4194304,1))).to eq(w.number(126,0,1))
    expect(w.accumulate(1,one,w.number(0,1))).to eq(one)
    expect(w.accumulate(1,w.number(0,1),w.number(0,1))).to eq(w.number(0,2))
    # Initial -0 matters at the minimum exponent, including exact zero.
    expect(w.accumulate(1,nil,w.number(0,0,1),1)).to eq(w.number(0,0,1))
    expect(w.accumulate(1,nil,w.number(0,0,1))).to eq(w.number(0,0))
    expect(w.accumulate(1,nil,w.number(0,1),1)).to eq(w.number(0,1))
    half = w.normalize(1,w.constant(1 << 46,48),w.constant(0,8),0)
    expect(half).to eq([w.constant(126,8),w.constant(0,23)])
    z = wassat_query_destroy(owner)

  it "pays for residuals, coefficient quantization and rounding before accepting a contradiction" ->
    terms = [[0,8388608,0,0]]
    # 0.5 x <= 0.5 and 0.5 x >= 1.
    upper = [terms,1056964608,true]
    lower = [terms,1065353216,false]
    cert = []
    expect(wassat_fp_support([upper,lower],1,cert).size).to eq(2)
    expect(cert.size).to eq(1)
    expect(cert[0][0]).to eq(cert[0][1])
    expect(wassat_fp_support([lower,lower],1)).to eq(nil)
    expect(wassat_fp_support([upper,[terms,1056964609,false]],1)).to eq(nil)
    expect(wassat_fp_support([upper,[[[0,16777216,0,0]],1065353216,false]],1)).to eq(nil)
    m = i64[4]
    weights = i64[2]
    sub = i32[2]
    sub[1] = 1
    weights[0] = 1
    weights[1] = 1
    m[0] = 100
    m[2] = -99
    m[3] = 2*(1024+16384+11)+10
    expect(wassat_fp_margin(m,weights,sub,1)).to eq(0)
    m[3] += 1
    expect(wassat_fp_margin(m,weights,sub,1)).to eq(1)
    weights[0] = -1
    expect(wassat_fp_margin(m,weights,sub,1)).to eq(0)

  it "requires both polarities of a guarded gate and tracks signed aliases" ->
    # 4 = 1 & !2 & 3, 5 = !4, 6 = 1 XOR 2. The last clause is a guard.
    rows = [[3,-4],[1,-4],[-2,-4],[-3,2,-1,4],[4,5],[-4,-5],
            [1,2,-6],[-1,-2,-6],[1,-2,6],[-1,2,6],[-3,6]]
    f = cone_fixture_flat(rows,6)
    a = i32[256]
    defs = i32[7]
    parent = i32[7]
    rest = i32[16]
    count = wassat_fg_decode(f["flat_lits"],f["flat_offs"],f["flat_lens"],rows.size,a,defs,parent,rest)
    expect(count).to eq(1)
    expect(rest[0]).to eq(10)
    expect(a[defs[4]]).to eq(3)
    expect(a[defs[4]+1]).to eq(65536)
    expect(a[defs[4]+3]).to eq(-2)
    expect(a[defs[6]+1]).to eq(26214)
    expect(wassat_fg_find(parent,5)).to eq(-4)
    expect(wassat_fg_merge(parent,4,5)).to eq(false)
    expect(wassat_float_refute(f,clock_ms()+1000,true)).to eq(false)
    rows[3] = [-3,-2,-1,4]
    f = cone_fixture_flat(rows,6)
    expect(wassat_fg_gate(f["flat_lits"],f["flat_offs"],f["flat_lens"],0,4,4,a,1)).to eq(0)
    expect(wassat_fg_gate(f["flat_lits"],f["flat_offs"],f["flat_lens"],6,9,6,a,1)).to eq(0)

spec_summary

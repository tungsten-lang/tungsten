use spec
use ../lib/defense_walk

# Three pairs of mutual attacks. The first endpoint is required. An
# unselected pair can remain undecided when neither has been defeated.
-> defense_fixture(extra = "", self_loop = false)
  lines = ["1 0"]
  6.times -> (j)
    x = j+1
    y = 6+x
    z = 12+x
    other = (j^1)+1
    other = x if self_loop && j == 3
    lines.push("[x] [y] [z] 0")
    lines.push("-[x] -[y] 0")
    lines.push("-[x] -[z] 0")
    lines.push("-[y] -[z] 0")
    lines.push("-[y] [other] 0")
    lines.push("-[other] [y] 0")
  lines.push(extra) if extra != ""
  wassat_parse_cnf_native("p cnf 18 [lines.size]\n"+lines.join("\n")+"\n")

# All distinct vertices attack each other. Removing the only selected
# vertex is possible, but has just undone a dense-graph repair.
-> defense_dense_fixture
  lines = []
  32.times -> (i)
    x = i+1
    y = x+32
    z = x+64
    lines.push("[x] [y] [z] 0")
    attackers = "-[y]"
    32.times -> (j)
      if j != i
        other = j+1
        attackers += " [other]"
    lines.push(attackers+" 0")
  wassat_parse_cnf_native("p cnf 96 [lines.size]\n"+lines.join("\n")+"\n")

describe "Complete labeling proposals" ->
  it "closes a nonempty defense and preserves fixed labels" ->
    f = defense_fixture
    work = i64[1]
    model = wassat_defense_model(f,clock_ms()+10000,work,50)
    expect(model != nil).to eq(true)
    expect(model[0]).to eq(1)
    expect(model[7]).to eq(8)
    expect(wassat_model_satisfies?(f,model)).to eq(true)

  it "checks clauses outside the graph before accepting a label assignment" ->
    f = defense_fixture("-1 0")
    expect(wassat_defense_model(f,clock_ms()+10000,i64[1],50)).to eq(nil)

  it "temporarily penalizes undoing a dense repair and adjusts insertion cost" ->
    f = defense_dense_fixture
    g = WassatDefenseWalk.new(32)
    expect(g.read(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"])).to eq(true)
    g.neighbors
    g.preferences
    expect(g.score(0,10,~0.25) < g.score(0,10,~0.0)).to eq(true)
    g.toggle_argument(0,10)
    expect(g.score(0,17,~0.0) > g.score(0,18,~0.0)).to eq(true)
    expect(g.score(0,18,~0.25) > g.score(0,18,~0.0)).to eq(true)
    expect(wassat_model_satisfies?(f,g.complete)).to eq(true)

  it "counts contributions on both sides of a word boundary" ->
    outputs = i64[4]
    inputs = i64[4]
    both = i64[4]
    live = i64[2]
    broken = i64[2]
    idle = i64[2]
    outputs[2] = (1 << 63) | 32
    outputs[3] = 3
    inputs[3] = 4
    both[3] = 1
    live[0] = 1 << 63
    broken[1] = 2
    idle[1] = 5
    expect(wassat_defense_gain(1,outputs,inputs,both,live,broken,idle)).to eq(0)
    broken[0] = 32
    live[0] = 0
    expect(wassat_defense_gain(1,outputs,inputs,both,live,broken,idle)).to eq(-2)
    expect(wassat_defense_gain(0,outputs,inputs,both,live,broken,idle)).to eq(0)

  it "declines self attacks, a zero step limit and an expired deadline" ->
    expect(wassat_defense_model(defense_fixture("",true),clock_ms()+10000,i64[1],50)).to eq(nil)
    expect(wassat_defense_model(defense_fixture,clock_ms()+10000,i64[1],0)).to eq(nil)
    expect(wassat_defense_model(defense_fixture,clock_ms()-1,i64[1],50)).to eq(nil)

spec_summary

use spec
use ../lib/triple_walk

-> triple_walk_example(last)
  lines = []
  a = 1
  while a <= 3
    b = a+1
    while b <= 4
      c = b+1
      while c <= 5
        lines.push("[a] [b] [c]")
        lines.push(a == 3 ? last : "-[c] -[a] -[b]")
        c += 1
      b += 1
    a += 1
  wassat_parse_cnf_native("p cnf 5 [lines.size]\n"+lines.join(" 0\n")+" 0\n")

describe "Sparse triple coloring" ->
  it "uses the only legal monochromatic triple and orients the colors" ->
    f = triple_walk_example("-1 -3 -4 -5")
    model = wassat_triple_walk_model(f,clock_ms()+10000,i64[1],1000)
    expect(wassat_model_satisfies?(f,model)).to eq(true)
    5.times -> (i) expect(model[i]).to eq(i < 2 ? -i-1 : i+1)

  it "keeps choosing unsatisfied rows as the conflict list shrinks" ->
    lines = []
    16.times -> (i)
      4.times -> (skip)
        vertices = []
        4.times -> (j) vertices.push(4*i+j+1) unless j == skip
        lines.push(vertices.join(" "))
        lines.push("-"+vertices.join(" -"))
    f = wassat_parse_cnf_native("p cnf 64 [lines.size]\n"+lines.join(" 0\n")+" 0\n")
    model = wassat_triple_walk_model(f,clock_ms()+10000,i64[1],128)
    expect(wassat_model_satisfies?(f,model)).to eq(true)

  it "checks every longer row before returning a model" ->
    f = triple_walk_example("-3 -4 -5 -3")
    expect(wassat_triple_walk_model(f,clock_ms()+10000,i64[1],200)).to eq(nil)
    f = triple_walk_example("-3 -4 -5")
    expect(wassat_triple_walk_model(f,clock_ms()+10000,i64[1],50)).to eq(nil)

  it "declines unsupported signs, repeated vertices and expired searches" ->
    ["-1 3 -4 -5", "-3 -4 -3", "1 2 2"].each -> (last)
      f = triple_walk_example(last)
      expect(wassat_triple_walk_model(f,clock_ms()+10000,i64[1],50)).to eq(nil)
    f = triple_walk_example("-1 -3 -4 -5")
    expect(wassat_triple_walk_model(f,clock_ms()-1,i64[1])).to eq(nil)

spec_summary

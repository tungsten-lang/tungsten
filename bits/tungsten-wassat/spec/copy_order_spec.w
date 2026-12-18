use spec
use ../lib/copy_order

# Three interchangeable frames. The middle copy reverses the sign of
# its first event. Each event column has a complete set of exclusions.
-> copy_example(omit)
  lines = ["1 -5 9 13 14 15", "2 6 10 14 15 16"]
  xs = [1,-5,9]
  3.times -> (i)
    x = xs[i]
    y = 4*i+2
    lines.push("[x] [y] [y+1] [y+2]")
    lines.push("[-y-1]")
    lines.push("[-x] 13")
    lines.push("[-x] 14")
    lines.push("[-y] 15")
    lines.push("[-y] 16")
    3.times -> (j)
      if j < i
        lines.push("[-x] [-xs[j]]") unless omit && i == 2 && j == 1
        lines.push("[-y] [-4*j-2]")
  wassat_parse_cnf_native("p cnf 16 [lines.size]\n"+lines.join(" 0\n")+" 0\n")

describe "First events in interchangeable components" ->
  it "extends the signed copies with prefix variables" ->
    f = copy_example(false)
    work = i64[2]
    lifted = wassat_copy_order(f,6,clock_ms()+10000,work)
    expect(lifted != nil).to eq(true)
    expect(work[0]).to eq(3)
    expect(work[1]).to eq(2)
    expect(lifted["nvars"]).to eq(22)
    expect(lifted["flat_ncl"]).to eq(f["flat_ncl"]+19)

  it "declines an incomplete set of exclusions" ->
    expect(wassat_copy_order(copy_example(true),6,clock_ms()+10000,i64[2])).to eq(nil)

  it "rejects a changed clause even with a proposed matching" ->
    f = copy_example(false)
    engine = WassatCopyOrder.new(16,f["flat_ncl"],6,clock_ms()+10000)
    ls = f["flat_lits"]
    cs = f["flat_offs"]
    cl = f["flat_lens"]
    expect(engine.partition(ls,cs,cl)).to eq(true)
    expect(engine.match(ls,cs,cl)).to eq(true)
    ls[cs[2]+2] = -3
    expect(engine.verify(ls,cs,cl,i64[f["flat_nlits"]])).to eq(false)
    expect(wassat_copy_order(f,6,clock_ms()-1,i64[2])).to eq(nil)

spec_summary

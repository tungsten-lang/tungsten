use spec
use ../lib/domain_twins

# A triangle of two-color vertices with duplicated, signed choices.
-> twins_example(omit)
  lines = []
  3.times -> (r)
    base = 4*r+1
    lines.push("[base] [-base-1] [base+2] [-base-3] 0")
  lines.push("1 5 9 -10 0")
  3.times -> (r)
    4.times -> (i)
      4.times -> (j)
        if i / 2 == j / 2 && !(omit && r == 0 && i == 1 && j == 0)
          a = 4*r+i+1
          b = 4*((r+1)%3)+j+1
          lines.push("[i%2 == 0 ? 0-a : a] [j%2 == 0 ? 0-b : b] 0")
  wassat_parse_cnf_native("p cnf 12 [lines.size]\n"+lines.join("\n")+"\n")

describe "Project disjoint clauses with identical binary neighborhoods" ->
  it "can refute using only a subset of the disjunctions" ->
    work = i64[3]
    expect(wassat_domain_twins_refute(twins_example(false),4,work)).to eq(true)
    expect(work[0]).to eq(3)
    expect(work[1]).to eq(6)

  it "keeps the exception when two columns differ by one edge" ->
    work = i64[3]
    expect(wassat_domain_twins_refute(twins_example(true),4,work)).to eq(false)
    expect(work[1]).to eq(4)

  it "declines a repeated literal and unsupported widths" ->
    f = twins_example(false)
    f["flat_lits"][1] = 1
    expect(wassat_domain_twins_refute(f,4,i64[3])).to eq(false)
    expect(wassat_domain_twins_refute(f,129,i64[3])).to eq(false)

spec_summary

use spec
use ../lib/wassat

# A master key and a private key per lock, two positions per key.
# With master (1,1) four private keys can each move one position by
# one depth. Five private keys cannot be separated by these products.
-> chart_fixture(locks)
  rows = []
  keys = locks+1
  primary = 6*keys
  base = primary+6*locks
  i = 1
  while i <= primary
    rows.push([i,i+1,i+2])
    i += 3
  i = 1
  while i <= primary
    rows.push([-i,-i-1])
    rows.push([-i,-i-2])
    rows.push([-i-1,-i-2])
    i += 3
  implications = []
  choices = []
  nv = base
  l = 0
  while l < locks
    d = 1
    while d <= 6
      v = primary+6*l+d
      member = 6*(l+1)+d
      rows.push([-d,v])
      rows.push([-member,v])
      rows.push([-v,d,member])
      d += 1
    k = 1
    while k < keys
      if k != l+1
        group = []
        d = 1
        while d <= 6
          nv += 1
          group.push(nv)
          implications.push([-nv,k*6+d])
          implications.push([-nv,-primary-6*l-d])
          d += 1
        choices.push(group)
      k += 1
    l += 1
  choices.each -> (c) rows.push(c)
  implications.each -> (c) rows.push(c)
  i = 1
  while i < primary
    rows.push([-i,-i-5])
    rows.push([-i-2,-i-3])
    i += 6
  lines = []
  rows.each -> (c) lines.push(c.join(" ")+" 0")
  wassat_parse_cnf_native("p cnf [nv] [rows.size]\n"+lines.join("\n")+"\n")

describe "Three-depth lock chart refutation" ->
  it "distinguishes four private keys from five" ->
    st = i64[7]
    expect(wassat_chart_refute(chart_fixture(4),clock_ms()+10000,st)).to eq(0)
    expect(st[3]).to eq(7)
    expect(wassat_chart_refute(chart_fixture(5),clock_ms()+10000,i64[7])).to eq(-1)

  it "requires every choice, permission, denial and jump used by the bound" ->
    f = chart_fixture(5)
    # 12 triples, 36 exclusions, 90 definition rows and 20 denial rows.
    [0,12,48,138,158,159,398].each -> (row)
      pos = f["flat_offs"][row]
      f["flat_lits"][pos] = 0-f["flat_lits"][pos]
      expect(wassat_chart_refute(f,clock_ms()+10000,i64[7])).to eq(0)
      f["flat_lits"][pos] = 0-f["flat_lits"][pos]
    expect(wassat_chart_refute(f,clock_ms()-1,i64[7])).to eq(0)
    f["flat_ncl"] -= 1
    expect(wassat_chart_refute(f,clock_ms()+10000,i64[7])).to eq(0)

  it "keeps full words when symmetry only reduces the first choice" ->
    st = i64[7]
    first = wassat_chart_words(12,i64[64],st)
    expect(st[3]).to eq(41)
    expect(popcount(first)).to eq(13)

spec_summary

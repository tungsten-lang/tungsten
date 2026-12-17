use spec
use ../lib/slot_matching

# Four disjunctions choose a column. Each column encodes its chosen row
# with two bits. Removing the last column gives a pigeonhole instance.
-> slot_fixture(full, missing, conditional = false)
  rows = []
  s = 0
  while s < 4
    x = 17+2*s
    y = x+1
    rows.push([-x,-s-1])
    rows.push([-y,-s-1])
    5.times -> (i) rows.push([-x,-y,-s-1])
    rows.push([25])
    s += 1
  r = 0
  while r < 4
    base = 4*r+1
    rows.push([base,base+1,base+2,base+3])
    rows.push([-base-3]) unless full
    if r > 0
      s = 0
      while s < 4
        rows.push([-s-1,-base-(s+1)%4]) if conditional
        x = 17+2*s
        y = x+1
        rows.push([-base-s,(r & 1) > 0 ? x : -x]) unless missing && r == 1 && s == 0
        rows.push([-base-s,(r & 2) > 0 ? y : -y])
        s += 1
    r += 1
  lines = []
  rows.each -> (row) lines.push(row.join(" ")+" 0")
  wassat_parse_cnf_native("p cnf 25 [rows.size]\n"+lines.join("\n")+"\n")

describe "Matching between indicator clauses and exclusive slots" ->
  it "skips fixed indicators and finds either ordering of a gate input" ->
    # The first indicator is a unit. The second tests two inputs.
    text = "p cnf 6 9\n1 0\n5 -3 0\n-4 5 0\n3 4 -5 0\n"
    text += "-2 -6 5 0\n2 -5 -6 0\n6 -5 -2 0\n2 6 5 0\n-6 0\n"
    f = wassat_parse_cnf_native(text)
    first = i32[7]
    count = wassat_slot_pins(f["flat_lits"],f["flat_offs"],f["flat_lens"],9,2,first,i32[121],i32[7])
    expect(count).to eq(2)
    expect(first[3]).to eq(61)
    expect(first[4]).to eq(62)
    expect(first[5]).to eq(0)

  it "requires disjoint choices and an implication for every exclusion" ->
    st = i64[4]
    f = slot_fixture(false,false)
    expect(wassat_slot_refute(f,clock_ms()+10000,st)).to eq(true)
    expect(st[1]).to eq(16)
    expect(st[2]).to eq(1)
    expect(wassat_slot_refute(slot_fixture(true,false),clock_ms()+10000,i64[4])).to eq(false)
    expect(wassat_slot_refute(slot_fixture(false,true),clock_ms()+10000,i64[4])).to eq(false)
    expect(wassat_slot_refute(f,clock_ms()-1,i64[4])).to eq(false)
    f["flat_lits"][f["flat_offs"][32]+1] = 1
    expect(wassat_slot_refute(f,clock_ms()+10000,i64[4])).to eq(false)

  it "rechecks capacity separately for every alternative in the first row" ->
    st = i64[4]
    expect(wassat_slot_refute(slot_fixture(true,false,true),clock_ms()+10000,st)).to eq(true)
    expect(st[2]).to eq(5)

  it "agrees with every permutation on all 3 by 3 incidence graphs" ->
    starts = i32[4]
    4.times -> (i) starts[i] = 3*i+1
    edges = [273,161,266,98,140,84]
    mask = 0
    while mask < 512
      possible = 0
      edges.each -> (p)
        possible |= p if (mask & p) == p
      signs = i8[10]
      9.times -> (i)
        signs[i+1] = -1 if (mask & (1 << i)) == 0
      ok = wassat_slot_filter(3,starts,signs,i32[10],i64[2],i32[3],i32[3],i64[6])
      expect(ok).to eq(possible != 0)
      if ok
        live = 0
        i = 0
        while i < 9
          live |= 1<<i if signs[i+1] == 0
          i += 1
        expect(live).to eq(possible)
      mask += 1

spec_summary

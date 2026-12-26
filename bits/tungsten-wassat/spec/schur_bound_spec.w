use spec
use ../lib/wassat

# Positions 1 and 2 are fixed. The remaining rows offer four, two
# and five colors. Only three sums can use a common color.
-> schur_test_formula(missing)
  rows = [[1,2,3,4],[5,6],[7,8,9,10,11],[-1,-5],[-7,-5],[-2,-8]]
  rows[5] = [-2,-7] if missing
  lits = i64[17]; offs = i64[6]; lens = i64[6]
  at = 0; i = 0
  rows.each -> (row)
    offs[i] = at; lens[i] = row.size
    row.each -> (v)
      lits[at] = v; at += 1
    i += 1
  { "nvars": 11, "flat_ncl": 6, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens }

# Exercise the two 63-bit limbs with three positions restricted to
# the same color. One is already colored, the other two are pending.
-> schur_test_triple(x,y,z)
  stats = i64[5]; stats[1] = 9; stats[0] = clock_ms()+10000
  s = i64[30]; mask = i64[10]
  i = 1
  while i < 5
    s[i] = 0x7fffffffffffffff; s[i+5] = 0x7fffffffffffffff
    i += 1
  wassat_schur_link(s,10,x-9)
  wassat_schur_link(s,20,125-(x-9))
  wassat_schur_link(mask,0,y-9)
  wassat_schur_link(mask,0,z-9)
  wassat_schur_extend(s,i64[1260],stats,mask[0],mask[5])

describe "Schur coloring relaxation" ->
  it "checks every sum in the input before searching" ->
    plan = i64[5]
    expect(wassat_schur_projection(schur_test_formula(false),plan)).to eq(true)
    expect(plan[1]).to eq(5)
    expect(plan[2]).to eq(5)
    expect(wassat_schur_projection(schur_test_formula(true),i64[5])).to eq(false)

  it "leaves a colorable relaxation undecided" ->
    plan = i64[5]; plan[0] = clock_ms()+10000
    expect(wassat_schur_bound(schur_test_formula(false),plan)).to eq(false)
    expect(plan[3]).to eq(1)
    expect(plan[4]).to eq(1)

  it "stops before the suffix when its deadline has passed" ->
    plan = i64[5]; plan[0] = clock_ms()-1
    expect(wassat_schur_bound(schur_test_formula(false),plan)).to eq(false)
    expect(plan[4]).to eq(0)

  it "forbids sums and differences across word boundaries" ->
    expect(schur_test_triple(20,65,85)).to eq(true)
    expect(schur_test_triple(96,20,76)).to eq(true)
    expect(schur_test_triple(20,96,116)).to eq(true)
    expect(schur_test_triple(9,63,72)).to eq(true)
    expect(schur_test_triple(71,63,134)).to eq(true)
    expect(schur_test_triple(20,65,86)).to eq(false)
    expect(schur_test_triple(96,21,76)).to eq(false)
    expect(schur_test_triple(20,96,117)).to eq(false)

spec_summary

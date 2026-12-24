use spec
use ../lib/round_robin_breaks

# Four teams, six dates. A sequential count over twenty flags
# forbids the fourth break. Omissions relax one premise at a time.
-> break_fixture(omit)
  rows = []
  4.times -> (i)
    i.times -> (j)
      2.times -> (h)
        pair = []
        3.times -> (t)
          date = 3*h+t
          x = 1+(3*i+j)*6+date
          y = 1+(3*j+i-1)*6+date
          pair.push(x); pair.push(y)
          a = 73+6*i+date; b = 73+6*j+date
          rows.push([a,0-x]) unless omit == 1 && x == 19
          rows.push([0-b,0-x])
          rows.push([b,0-y])
          rows.push([0-a,0-y])
        rows.push(pair) unless omit == 2 && i == 2 && j == 1 && h == 1
    5.times -> (t)
      v = 73+6*i+t
      flag = 97+5*i+t
      rows.push([flag,v+1,v]) unless omit == 3 && flag == 98
      rows.push([flag,0-v-1,0-v])
  20.times -> (i)
    bit = 97+i
    head = 117+4*i
    rows.push([0-bit,head])
    if i > 0
      4.times -> (j)
        rows.push([4-head-j,head+j])
        if j > 0
          rows.push([0-bit,5-head-j,head+j]) unless omit == 4 && i == 19 && j == 3
  rows.push([-196]) unless omit == 5
  lits = i64[6*rows.size]
  offs = i64[rows.size]
  lens = i64[rows.size]
  p = 0
  rows.size.times -> (i)
    offs[i] = p
    lens[i] = rows[i].size
    rows[i].each -> (x)
      lits[p] = x
      p += 1
  { "flat_lits": lits, "flat_offs": offs, "flat_lens": lens, "flat_ncl": rows.size, "nvars": 196 }

describe "Round-robin break lower bound" ->
  it "uses both halves and verifies the counter" ->
    expect(wassat_round_robin_breaks(break_fixture(0),4)).to eq(true)

  it "needs every side, matching and break implication" ->
    expect(wassat_round_robin_breaks(break_fixture(1),4)).to eq(false)
    expect(wassat_round_robin_breaks(break_fixture(2),4)).to eq(false)
    expect(wassat_round_robin_breaks(break_fixture(3),4)).to eq(false)

  it "declines a missing merge clause or overflow unit" ->
    expect(wassat_round_robin_breaks(break_fixture(4),4)).to eq(false)
    expect(wassat_round_robin_breaks(break_fixture(5),4)).to eq(false)
spec_summary

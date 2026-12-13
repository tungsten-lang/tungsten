use spec
use ../lib/triple_cover

# All three rows offer the same alternatives, one with reversed polarity.
-> triple_fixture
  lits = i64[27]; offs = i64[12]; lens = i64[12]
  i = 0
  while i < 3
    offs[i] = 3*i
    lens[i] = 3
    lits[3*i] = 1; lits[3*i+1] = -2; lits[3*i+2] = 3
    j = 0
    while j < 3
      row = 3+3*i+j
      at = 9+6*i+2*j
      offs[row] = at; lens[row] = 2
      lits[at] = -lits[j]
      lits[at+1] = -lits[(j+1)%3]
      j += 1
    i += 1
  {"flat_lits": lits, "flat_offs": offs, "flat_lens": lens, "flat_ncl": 12, "nvars": 3}

describe "Triple exact cover" ->
  it "respects reversed literals and replays exclusions outside the search" ->
    f = triple_fixture
    answer = wassat_triple_model(f,clock_ms()+1000)
    expect(answer["lane"]).to eq("triple_cover")
    model = answer["model"]
    count = 0
    count += 1 if model[0] == 1
    count += 1 if model[1] == -2
    count += 1 if model[2] == 3
    expect(count).to eq(1)
    # Keep every row and the binary count, but forbid all three choices.
    lits = f["flat_lits"]
    lits[10] = -1; lits[12] = 2; lits[14] = -3
    expect(wassat_triple_model(f,clock_ms()+1000) == nil).to eq(true)

  it "declines repeated row members, mixed phases and expired searches" ->
    f = triple_fixture
    expect(wassat_triple_model(f,clock_ms()-1) == nil).to eq(true)
    lits = f["flat_lits"]
    lits[1] = 1
    expect(wassat_triple_model(f,clock_ms()+1000) == nil).to eq(true)
    lits[1] = 2
    expect(wassat_triple_model(f,clock_ms()+1000) == nil).to eq(true)

spec_summary

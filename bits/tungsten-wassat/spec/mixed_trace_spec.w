use spec
use ../lib/mixed_trace
use circuit_cone_fixtures

# 4 implies (2 XOR 3). 5 is a complete XNOR on the same inputs.
# Positive assertions on both gates cannot be satisfied.
-> mixed_fixture
  cone_fixture_flat([[1],[-4,2,3],[-4,-2,-3],[-5,2,-3],[-5,-2,3],[5,2,3],[5,-2,-3],
    [-6,4],[-6,5],[6]],6)

-> mixed_read_fixture(f)
  wassat_mixed_read(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],6,i32[21],clock_ms()+10000)

describe "Mixed polarity circuit traces" ->
  it "propagates a parity constraint through the asserted conjunction" ->
    expect(mixed_read_fixture(mixed_fixture)).to eq(true)
    expect(wassat_mixed_refute(mixed_fixture,clock_ms()+10000,i64[3])).to eq(true)

  it "rejects a negative use of a positive-only output" ->
    f = mixed_fixture
    f["flat_lits"][f["flat_offs"][7]+1] = -4
    expect(mixed_read_fixture(f)).to eq(false)
    expect(wassat_mixed_refute(f,clock_ms()+10000,i64[3])).to eq(false)

  it "allows one-sided negative uses and validates the converse" ->
    f = mixed_fixture
    ls = f["flat_lits"]
    ls[1] = 4; ls[4] = 4
    ls[f["flat_offs"][7]+1] = -4
    expect(mixed_read_fixture(f)).to eq(true)
    ls[f["flat_offs"][5]+2] = -3
    expect(mixed_read_fixture(f)).to eq(false)

  it "rejects a partial mux or a forward reference" ->
    f = mixed_fixture
    f["flat_lits"][3] = 1
    expect(mixed_read_fixture(f)).to eq(false)
    f["flat_lits"][3] = 5
    expect(mixed_read_fixture(f)).to eq(false)
    expect(wassat_mixed_refute(mixed_fixture,clock_ms()-1,i64[3])).to eq(false)

spec_summary

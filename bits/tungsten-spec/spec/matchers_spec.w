use spec

describe "eq" ->
  it "tells an exact number from a Float" ->
    expect(eq(1).matches?(~1.0)).to be_false
    expect(eq(~1.0).matches?(~1.0)).to be_true

  it "names the types when both sides print alike" ->
    expect(eq(1).failure_message(~1.0)).to eq("expected 1 (Int) but got 1 (Float)")
    expect(eq(1).failure_message(2)).to eq("expected 1 but got 2")

spec_summary

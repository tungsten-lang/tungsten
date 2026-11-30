# FP8 typed arrays: f8_e4m3 (ebits -108) and f8_e5m2 (ebits -109), the OCP
# 8-bit floats. One byte per element; a store rounds the f64 value once to
# nearest, ties to even; a load is exact. The semantics are Apple M6
# hardware's (F1CVTL; FCVTXN + FCVTN with FPMR.OSC = 0), which Cinder emits on
# FEAT_FP8 CPUs, and the runtime's software conversion everywhere else:
#   - overflow does not saturate: E4M3 (no infinity) gives NaN, E5M2 gives inf
#   - E4M3: max 448, smallest subnormal 2^-9; E5M2: max 57344, smallest 2^-16

use spec

-> e4(x)
  a = f8_e4m3[1]
  a[0] = x
  a[0]

-> e5(x)
  a = f8_e5m2[1]
  a[0] = x
  a[0]

describe "f8_e4m3 typed arrays" ->
  it "stores exactly representable values exactly" ->
    expect(e4(~1.0)).to eq(~1.0)
    expect(e4(~-3.25)).to eq(~-3.25)
    expect(e4(~448.0)).to eq(~448.0)
    expect(e4(~0.015625)).to eq(~0.015625)
    expect(e4(~0.001953125)).to eq(~0.001953125)

  it "rounds once to nearest, ties to even" ->
    expect(e4(~0.1)).to eq(~0.1015625)
    expect(e4(~1.0625)).to eq(~1.0)
    expect(e4(~1.1875)).to eq(~1.25)
    expect(e4(~1.0625000001)).to eq(~1.125)
    expect(e4(~-0.003)).to eq(~-0.00390625)

  it "rounds subnormals and underflows to zero with the sign kept" ->
    expect(e4(~0.0009765625)).to eq(~0.0)
    expect(e4(~0.00097656251)).to eq(~0.001953125)
    expect(e4(~1.0e-30)).to eq(~0.0)
    expect((~1.0 / e4(~-1.0e-30)) < ~0.0).to eq(true)

  it "turns overflow and infinity into NaN (E4M3 has no infinity)" ->
    expect(e4(~464.0)).to eq(~448.0)
    expect(e4(~464.5).nan?).to eq(true)
    expect(e4(~1.0e9).nan?).to eq(true)
    expect(e4(~1.0 / ~0.0).nan?).to eq(true)
    expect(e4(~0.0 / ~0.0).nan?).to eq(true)

  it "is one byte per element and zero-initialized" ->
    a = f8_e4m3[16]
    expect(a.size).to eq(16)
    expect(a[15]).to eq(~0.0)

describe "f8_e5m2 typed arrays" ->
  it "rounds once to nearest, ties to even" ->
    expect(e5(~0.1)).to eq(~0.09375)
    expect(e5(~1.0)).to eq(~1.0)
    expect(e5(~1.125)).to eq(~1.0)
    expect(e5(~1.375)).to eq(~1.5)
    expect(e5(~57344.0)).to eq(~57344.0)
    expect(e5(~-1.0e-5)).to eq(~-0.0000152587890625)

  it "overflows to infinity" ->
    expect(e5(~61439.0)).to eq(~57344.0)
    expect(e5(~61440.0)).to eq(~1.0 / ~0.0)
    expect(e5(~-1.0e9)).to eq(~-1.0 / ~0.0)
    expect(e5(~1.0 / ~0.0)).to eq(~1.0 / ~0.0)
    expect(e5(~0.0 / ~0.0).nan?).to eq(true)

describe "FP8 array operations" ->
  it "reduces, sorts, and iterates as floats" ->
    a = f8_e4m3[4]
    a[0] = ~1.5
    a[1] = ~-3.0
    a[2] = ~0.5
    a[3] = ~2.0
    expect(a.sum).to eq(~1.0)
    expect(a.min).to eq(~-3.0)
    expect(a.max).to eq(~2.0)
    s = a.sort
    expect([s[0], s[1], s[2], s[3]]).to eq([~-3.0, ~0.5, ~1.5, ~2.0])
    acc = ~0.0
    a.each -> (v)
      acc = acc + v
    expect(acc).to eq(~1.0)

  it "sums into infinity on E5M2 overflow" ->
    b = f8_e5m2[2]
    b[0] = ~57344.0
    b[1] = ~1.0e9
    expect(b.sum).to eq(~1.0 / ~0.0)

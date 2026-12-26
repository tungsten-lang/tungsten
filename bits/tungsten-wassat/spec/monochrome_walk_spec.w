use spec
use ../lib/wassat

-> mwalk_fixture(lines)
  wassat_parse_cnf_native("p cnf 9 [lines.size]\n" + lines.join("\n") + "\n")

describe "Monochromatic triple walk" ->
  it "removes a pure bridge before solving independent hitting sets" ->
    f = mwalk_fixture(["1 2 3 0", "-1 -2 -3 -8 0", "4 7 1 0", "-4 -5 -6 0", "5 6 4 0"])
    work = i64[4]
    model = wassat_monochrome_walk(f, clock_ms() + 10000, work)
    expect(model != nil).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)
    expect(model[6]).to eq(7)
    expect(model[8]).to eq(9)
    expect(work[1]).to eq(2)
    expect(work[2]).to eq(2)
    expect(work[3]).to eq(2)
    expect(wassat_monochrome_walk(f, clock_ms() + 10000, i64[4], 1)).to eq(nil)

  it "returns no proposal when every coloring contains a monochromatic triple" ->
    rows = []
    a = 1
    while a <= 3
      b = a + 1
      while b <= 4
        c = b + 1
        while c <= 5
          rows.push("[a] [b] [c] 0")
          rows.push("-[c] -[a] -[b] 0")
          c += 1
        b += 1
      a += 1
    f = mwalk_fixture(rows)
    work = i64[4]
    expect(wassat_monochrome_walk(f, clock_ms() + 10000, work, 50)).to eq(nil)
    expect(work[0]).to eq(50)
    expect(wassat_monochrome_walk(f, clock_ms(), i64[4])).to eq(nil)

  it "rejects mixed signs, duplicate vertices and unsupported layouts" ->
    rows = ["1 2 3 0", "-1 -2 -3 0"]
    ["1 -2 3 0", "3 3 2 0", "-3 -2 -3 0", "1 2 3 4 0", "1 2 0"].each -> (line)
      f = mwalk_fixture(rows + [line])
      expect(wassat_monochrome_walk(f, clock_ms() + 10000, i64[4])).to eq(nil)
    f = mwalk_fixture(rows)
    f["flat_lits_bits"] = 32
    expect(wassat_monochrome_walk(f, clock_ms() + 10000, i64[4])).to eq(nil)

spec_summary

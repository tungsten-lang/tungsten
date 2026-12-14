use spec
use ../lib/wassat

# Two goals and a shared prerequisite. Each needs one of two actions.
# Either step has room for at most one action.
-> transition_fixture(with_precondition = true, share = false)
  lines = ["-1 0", "-2 0", "-3 0", "-4 0"]
  [0, 10].each -> (t)
    lines.push("-[t + 11] [t + 5] [t + 6] [t + 1] 0")
    lines.push("-[t + 12] [t + 7] [t + 8] [t + 2] 0")
    a = share ? 7 : 9
    lines.push("-[t + 13] [t + a] [t + 10] [t + 3] 0")
    i = 5
    while i <= 10
      lines.push("-[t + i] [t + 1] 0") if with_precondition && i >= 7
      j = i + 1
      while j <= 10
        lines.push("-[t + i] -[t + j] 0")
        j += 1
      i += 1
  lines.push("22 0")
  lines.push("23 0")
  wassat_parse_cnf_native("p cnf 24 [lines.size]\n" + lines.join("\n") + "\n")

describe "Exclusive transition capacity" ->
  it "counts shared preconditions once and checks action exclusions" ->
    work = i64[10]
    expect(wassat_transition_refute(transition_fixture(), work, clock_ms() + 10000)).to eq(true)
    expect(work[3]).to eq(2)
    expect(work[5]).to eq(3)
    expect(work[6]).to eq(6)
    expect(work[8]).to eq(6)

  it "declines if the goals fit or a single action can achieve both" ->
    f = transition_fixture(false)
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)
    f = transition_fixture(true, true)
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)

  it "requires every translated frame and exclusion" ->
    f = transition_fixture()
    f["flat_lits"][f["flat_offs"][26] + 1] = 19
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)
    # Remove the exclusion between actions 7 and 9 in both steps.
    f = transition_fixture()
    i = 0
    while i < f["flat_ncl"]
      if f["flat_lens"][i] == 2
        p = f["flat_offs"][i]
        a = f["flat_lits"][p]
        if (a == -7 || a == -17) && f["flat_lits"][p + 1] == a - 2
          f["flat_lits"][p + 1] = a - 1
      i += 1
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)

  it "declines on malformed input and expiry" ->
    f = transition_fixture()
    expect(wassat_transition_refute(f, i64[10], clock_ms() - 1)).to eq(false)
    f["flat_offs"][8] = f["flat_nlits"]
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)
    f = transition_fixture()
    f["flat_lits_bits"] = 32
    expect(wassat_transition_refute(f, i64[10], clock_ms() + 10000)).to eq(false)

spec_summary

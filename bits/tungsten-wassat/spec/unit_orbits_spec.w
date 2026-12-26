use spec
use ../lib/wassat

# F2[C5] with row-major ANDs. Each cyclic diagonal is folded through
# four XOR gates. Only the identity diagonal has odd parity.
-> orbit_fixture(conflict = false, broken = false)
  lines = ["1 0", "2 3 4 5 0", "6 0", "7 8 9 10 0"]
  i = 0
  while i < 25
    a = 1 + i / 5
    b = 6 + i % 5
    x = 11 + i
    lines.push("-[x] [a] 0")
    lines.push("-[x] [b] 0")
    lines.push("-[a] -[b] [x] 0")
    i += 1
  lines[4] = "-11 2 0" if broken
  last = 35
  group = 0
  while group < 5
    a = 11 + group
    i = 1
    while i < 5
      b = 11 + 5 * i + (group + 5 - i) % 5
      last += 1
      lines.push("[a] [b] -[last] 0")
      lines.push("[a] -[b] [last] 0")
      lines.push("-[a] [b] [last] 0")
      lines.push("-[a] -[b] -[last] 0")
      a = last
      i += 1
    lines.push(group == 0 ? "[last] 0" : "-[last] 0")
    group += 1
  lines.push("-39 0") if conflict
  wassat_parse_cnf_native("p cnf 55 [lines.size]\n" + lines.join("\n") + "\n")

describe "Group-ring unit orbit search" ->
  it "recovers a cyclic table and completes a nontrivial pair of supports" ->
    f = orbit_fixture()
    work = i64[7]
    model = wassat_unit_orbits(f, clock_ms() + 10000, work)
    expect(model != nil).to eq(true)
    expect(work[3]).to eq(5)
    expect(work[6] > 1).to eq(true)
    expect(wassat_model_satisfies?(f, model)).to eq(true)

  it "propagates a required quadratic and cancels equal linear terms" ->
    work = i64[7]
    work[1] = 10
    work[2] = clock_ms() + 10000
    # x*y = 1 forces both. x*z + y*z = 0 then leaves z free.
    terms = i64[3]
    ends = i64[2]
    terms[0] = 3
    terms[1] = 5
    terms[2] = 6
    ends[0] = 1
    ends[1] = 3
    expect(wassat_unit_dfs(terms, ends, 2, 0, 0, 4, work)).to eq(7)
    expect(wassat_unit_dfs(terms, ends, 1, 0, 1, 2, work)).to eq(0)

  it "drops an inconsistent parity output even when the table is intact" ->
    work = i64[7]
    expect(wassat_unit_orbits(orbit_fixture(true), clock_ms() + 10000, work)).to eq(nil)
    expect(work[4] > 0).to eq(true)

  it "declines malformed products, expired calls and oversized orbit sets" ->
    expect(wassat_unit_orbits(orbit_fixture(false, true), clock_ms() + 10000, i64[7])).to eq(nil)
    expect(wassat_unit_orbits(orbit_fixture(), clock_ms(), i64[7])).to eq(nil)
    twist = i64[64]
    i = 0
    while i < 64
      twist[i] = i
      i += 1
    expect(wassat_unit_cycles(twist, i64[64], 64)).to eq(0)

spec_summary

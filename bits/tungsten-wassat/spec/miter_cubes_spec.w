use spec
use ../lib/wassat

# Check both masks against scalar enumeration of every completion of
# each partial assignment. The base-three digits mean zero, one or free.
-> cube_gate_matches?(arity, table, op, ia = 0, ib = 0, io = 0)
  code = i64[6]
  inputs = i64[4]
  possible = i64[12]
  cases = 1
  i = 0
  while i < arity
    inputs[i] = i + 1
    cases *= 3
    i += 1
  wassat_cube_gate(code, 0, 5, inputs, arity, table, op, ia, ib, io)
  state = 0
  while state < cases
    known = 0
    ones = 0
    digits = state
    i = 0
    while i < arity
      digit = digits % 3
      digits = digits / 3
      known |= 1 << i if digit != 2
      ones |= 1 << i if digit == 1
      possible[2*inputs[i]] = digit == 1 ? 0 : -1
      possible[2*inputs[i]+1] = digit == 0 ? 0 : -1
      i += 1
    expected = 0
    row = 0
    while row < (1 << arity)
      if (row & known) == ones
        expected |= 1 << ((table >> row) & 1)
      row += 1
    high = wassat_cube_possible(code, possible, 5)
    return false unless possible[10] == 0 - (expected & 1)
    return false unless high == 0 - (expected >> 1)
    state += 1
  true

-> cube_fixed_inputs
  fixed = i64[26]
  i = 0
  while i < fixed.size
    fixed[i] = i + 1
    i += 1
  fixed

describe "Partial assignment filtering for circuit refutations" ->
  it "respects inverted inputs, outputs and majority" ->
    expect(cube_gate_matches?(2, 6, 1)).to eq(true)
    expect(cube_gate_matches?(2, 9, 1, 0, 0, -1)).to eq(true)
    i = 0
    while i < 4
      row = 1 << (3 ^ i)
      ia = 0 - (i & 1)
      ib = 0 - (i >> 1)
      expect(cube_gate_matches?(2, row, 2, ia, ib)).to eq(true)
      expect(cube_gate_matches?(2, row ^ 15, 2, ia, ib, -1)).to eq(true)
      i += 1
    expect(cube_gate_matches?(3, 232, 3)).to eq(true)
    expect(cube_gate_matches?(3, 23, 3, 0, 0, -1)).to eq(true)

  it "keeps both possible values for arbitrary truth tables" ->
    [0, 1, 2, 3].each -> (table)
      expect(cube_gate_matches?(1, table, 5)).to eq(true)
    table = 0
    while table < 256
      expect(cube_gate_matches?(2, table, 5)).to eq(true) if table < 16
      expect(cube_gate_matches?(3, table, 5)).to eq(true)
      table += 1
    [0, 1, 32768, 38505, 60096, 65535].each -> (table)
      expect(cube_gate_matches?(4, table, 5)).to eq(true)

  it "retains the full fanout order when parity leaves every cube possible" ->
    pis = i64[32]
    order = i64[32]
    code = i64[6*31]
    inputs = i64[2]
    i = 0
    while i < 32
      pis[i] = i + 1
      order[i] = 31 - i
      if i > 0
        inputs[0] = i == 1 ? 1 : 31 + i
        inputs[1] = i + 1
        wassat_cube_gate(code, i - 1, 32 + i, inputs, 2, 6, 1, 0, 0, 0)
      i += 1
    expect(wassat_cube_plan(63, pis, order, code, 63) == nil).to eq(true)
    i = 0
    while i < 32
      expect(order[i]).to eq(31 - i)
      i += 1

  it "enumerates the last prefix even when every bit survives" ->
    fixed = cube_fixed_inputs()
    prefixes = i64[4096]
    possible = i64[54]
    code = i64[0]
    last = 1 << 17
    expect(wassat_cube_screen(code, possible, fixed, 23, 0, 64, prefixes)).to eq(0)
    expect(wassat_cube_screen(code, possible, fixed, 23, last - 64, last, prefixes)).to eq(4096)
    expect(prefixes[0]).to eq((1 << 23) - 4096)
    expect(prefixes[4095]).to eq((1 << 23) - 1)

  it "excludes padding bytes and preserves the last bit of a full word" ->
    fixed = cube_fixed_inputs()
    possible = i64[54]
    prefixes = i64[9]
    code = i64[0]
    prefixes[1] = 1
    prefixes[8] = 1
    expect(wassat_cube_split(code, possible, fixed, 1, prefixes, 1, 8)).to eq(255)
    expect(wassat_cube_split(code, possible, fixed, 1, prefixes, 1, 9)).to eq(-72057594037927681)

  it "carries live extensions across a full pack without losing the sign bit" ->
    fixed = cube_fixed_inputs()
    values = i64[32*27]
    prefixes = i64[8]
    prefixes[0] = 1
    prefixes[7] = 1 << 22
    rest = wassat_cube_pack(values, fixed, prefixes, 0, -1, 2045)
    expect(rest).to eq(-8)
    expect(values[32 + 31]).to eq(-2305843009213693952)
    expect(wassat_cube_pack(values, fixed, prefixes, 0, rest, 0)).to eq(0)
    expect(values[32]).to eq(31)
    expect((values[32*23] >> 53) & 255).to eq(255)
    expect((values[32*24] >> 60) & 1).to eq(1)
    expect((values[32*25] >> 60) & 1).to eq(1)
    expect((values[32*26] >> 60) & 1).to eq(1)

spec_summary

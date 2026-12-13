use spec
use ../lib/word_columns

# Forward evaluation from the first sixteen words. This uses the
# five running registers directly, independently of the inverse search.
-> column_test_evaluate(state, data, fixed, n)
  words = i64[n]
  a = data[n]
  b = data[n+1]
  c = data[n+2]
  d = data[n+3]
  e = data[n+4]
  t = 0
  while t < n
    if t < 16
      words[t] = wassat_column_word(state,data,n,t)
    else
      x = words[t-3] ^ words[t-8] ^ words[t-14] ^ words[t-16]
      words[t] = ((x<<1) | (x>>31)) & 4294967295
    f = t < 20 ? (b & c) | ((4294967295 ^ b) & d) : b ^ c ^ d
    x = ((a<<5) | (a>>27))+f+e+data[2*n+10+t / 20]+words[t]
    e = d
    d = c
    c = ((b<<30) | (b>>2)) & 4294967295
    b = a
    a = x & 4294967295
    return false if a != state[t+5]
    t += 1
  final = [a,b,c,d,e]
  i = 0
  while i < 5
    j = n+5+i
    return false if ((final[i]+data[n+i]) & fixed[j]) != data[j]
    i += 1
  true

-> column_test_run(n)
  state = i64[n+5]
  data = i64[2*n+14]
  fixed = i64[2*n+14]
  rng = i64[1]
  rng[0] = n
  i = 0
  while i < 5
    data[n+i] = wassat_xorshift32(rng)
    fixed[n+i+5] = i%2 == 0 ? 4294967295 : wassat_xorshift32(rng)
    data[n+i+5] = wassat_xorshift32(rng) & fixed[n+i+5]
    i += 1
  data[2*n+10] = wassat_xorshift32(rng)
  data[2*n+11] = wassat_xorshift32(rng)
  m = i64[4]
  m[0] = clock_ms()+10000
  return false unless wassat_column_solve(state,data,fixed,n,m)
  column_test_evaluate(state,data,fixed,n)

describe "Word column search" ->
  it "recovers a message for different expansion lengths and checks it forward" ->
    expect(column_test_run(17)).to eq(true)
    # Larger searches need native loop speeds to meet the deadline.
    if env("TUNGSTEN_INTERPRETED_SPEC") != "1"
      [18,19,20,21,22,23].each -> (n)
        expect(column_test_run(n)).to eq(true)

  it "stops before proposing any columns at an expired deadline" ->
    m = i64[4]
    m[0] = clock_ms()-1
    expect(wassat_column_solve(i64[28],i64[60],i64[60],23,m)).to eq(false)
    expect(m[1]).to eq(0)

spec_summary

use spec
use ../lib/wassat

describe "Matrix multiplication over F2" ->
  it "starts the walk with one term for each cycle of indices" ->
    terms = i64[81]
    rng = i64[1]
    rng[0] = 1
    expect(wassat_brent_walk(terms, 27, rng, clock_ms() + 10000)).to eq(true)
    valid = true
    seen = 0
    t = 0
    while t < 27
      a = ctz(terms[3 * t])
      b = ctz(terms[3 * t + 1])
      c = ctz(terms[3 * t + 2])
      valid = false if a % 3 != b / 3 || b % 3 != c / 3 || c % 3 != a / 3
      seen |= 1 << (3 * a + b % 3)
      t += 1
    expect(valid).to eq(true)
    expect(popcount(seen)).to eq(27)

  it "merges terms with two equal factors and updates the occurrence sets" ->
    terms = i64[81]
    members = i64[1536]
    repeats = i64[3]
    i = 0
    while i < 2
      wassat_brent_set(terms, members, repeats, i, 0, 1)
      wassat_brent_set(terms, members, repeats, i, 1, 2)
      wassat_brent_set(terms, members, repeats, i, 2, 4 << i)
      i += 1
    expect(repeats[0]).to eq(3)
    expect(wassat_brent_reduce(terms, members, repeats, 2, 0)).to eq(1)
    expect(terms[2]).to eq(12)
    expect(members[1024 + 12]).to eq(1)
    expect(repeats[0] | repeats[1] | repeats[2]).to eq(0)

  it "multiplies binary matrices and transposes products in reverse order" ->
    # E12 E23 = E13, E23 E12 = 0.
    expect(wassat_brent_mul(2, 32)).to eq(4)
    expect(wassat_brent_mul(32, 2)).to eq(0)
    x = wassat_brent_mul(431, 95)
    expect(wassat_brent_transpose(x)).to eq(wassat_brent_mul(wassat_brent_transpose(95), wassat_brent_transpose(431)))

  it "reassigns a term along an augmenting path and rejects repeated claims" ->
    edges = i64[3]
    owner = i64[3]
    edges[0] = 3
    edges[1] = 1
    edges[2] = 2
    owner[0] = 0
    owner[1] = -1
    owner[2] = -1
    expect(wassat_brent_augment(edges, owner, i64[1], 1)).to eq(true)
    expect(owner[0]).to eq(1)
    expect(owner[1]).to eq(0)
    expect(wassat_brent_augment(edges, owner, i64[1], 2)).to eq(false)

spec_summary

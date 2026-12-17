use spec
use keychart_fixture

describe "Four-depth whole-key moves" ->
  it "enumerates the legal paths and keeps shared depths on removal" ->
    words = i64[16]
    expect(wassat_key_words(words,2,0,0,0,0)).to eq(10)
    a = i8[3]
    a[0] = 1
    a[1] = 1
    v = i64[3]
    v[0] = 17
    v[1] = 33
    v[2] = 17
    unions = i64[1]
    without = i64[3]
    bad = i64[3]
    expect(wassat_key_violations(3,1,a,v,unions,without,bad)).to eq(1)
    expect(bad[0]).to eq(2)
    expect(without[0]).to eq(33)
    expect(without[1]).to eq(17)

  it "scores every replacement like rebuilding the lock products" ->
    a = wassat_keychart_plan(keychart_test_formula([]))["allowed"]
    words = i64[16]
    n = wassat_key_words(words,2,0,0,0,0)
    v = i64[4]
    v[0] = 17
    v[1] = 33
    v[2] = 34
    v[3] = 17
    weights = i64[8]
    8.times -> (i) weights[i] = i+1
    unions = i64[2]
    without = i64[8]
    costs = i64[n]
    bad = i64[8]
    4.times -> (k)
      old = v[k]
      wassat_key_violations(4,2,a,v,unions,without,bad)
      wassat_key_costs(4,2,a,v,unions,without,weights,k,words,n,costs,false)
      offset = 0
      n.times -> (i)
        v[k] = words[i]
        violations = wassat_key_violations(4,2,a,v,unions,without,bad)
        score = 0
        violations.times -> (j) score += weights[bad[j]]
        offset = score-costs[i] if i == 0
        expect(score-costs[i]).to eq(offset)
      v[k] = old

  it "fits private keys around a common master" ->
    a = i8[30]
    5.times -> (l)
      a[6*l] = 1
      a[6*l+l+1] = 1
    v = i64[24]
    st = i64[3]
    expect(wassat_key_word_walk(6,5,4,a,v,st,clock_ms()+5000)).to eq(true)
    5.times -> (l)
      6.times -> (k)
        ok = true
        4.times -> (i)
          d = v[4*k+i]
          ok = false if d != v[i] && d != v[4*(l+1)+i]
        expect(ok).to eq(k == 0 || k == l+1)

  it "returns a legal placement and honors a deadline" ->
    p = wassat_keychart_plan(keychart_test_formula([]))
    st = i64[3]
    v = p["value"]
    expect(wassat_key_word_walk(4,2,2,p["allowed"],v,st,clock_ms()-1)).to eq(false)
    expect(wassat_key_word_walk(4,2,2,p["allowed"],v,st,clock_ms()+2000)).to eq(true)
    expect(st[2]).to eq(0)
    4.times -> (k)
      expect((v[2*k]-v[2*k+1]).abs <= 1).to eq(true)
      2.times -> (l)
        accepted = true
        2.times -> (i)
          d = v[2*k+i]
          accepted = false if v[4*l+i] != d && v[4*l+2+i] != d
        expect(accepted).to eq(k / 2 == l)

spec_summary

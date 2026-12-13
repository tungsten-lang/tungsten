use spec
use ../lib/signed_product

describe "Signed multiplication identities" ->
  it "carries and borrows across the full width and a partial limb" ->
    w = i64[9]
    w[3] = 1
    wassat_signed_add(w,3,7,2,1,-1)
    expect([w[6],w[7],w[8]]).to eq([4294967295,4294967295,7])
    wassat_signed_add(w,3,7,2,1,1)
    expect([w[6],w[7],w[8]]).to eq([0,0,0])
    w[3] = 4294967295
    wassat_signed_add(w,3,7,2,1,-2)
    expect([w[6],w[7],w[8]]).to eq([2,4294967294,7])

  it "recognizes a shared factor only if both products contain it" ->
    a = i32[9]; b = i32[9]
    a[5] = 1; b[5] = 2
    a[6] = 1; b[6] = 3
    a[7] = 5; b[7] = 3
    expect(wassat_signed_product_gate(7,5,6,a,b)).to eq(true)
    a[6] = 4
    expect(wassat_signed_product_gate(7,5,6,a,b)).to eq(false)

  it "expands the sign-extension carry only for exclusive terms" ->
    a = i32[12]; b = i32[12]
    a[4] = 1; b[4] = 2
    a[5] = -1; b[5] = -2
    a[6] = -4; b[6] = -5
    a[7] = 6; b[7] = 3
    a[8] = -7; b[8] = -4
    a[9] = 8; b[9] = 5
    a[10] = -9; b[10] = -7
    w = i64[12]; w[10] = 1
    expect(wassat_signed_expand(10,a,b,w,1,255)).to eq(true)
    expect([w[1],w[2],w[4],w[7],w[9]]).to eq([1,1,255,255,0])
    b[6] = -3
    w = i64[12]; w[10] = 1
    # A single disjoint carry is still valid. Its middle wire cannot
    # now be eliminated, so a full reduction would fail.
    expect(wassat_signed_expand(10,a,b,w,1,255)).to eq(true)
    expect(w[9]).to eq(255)
    expect(wassat_signed_expand(9,a,b,w,1,255)).to eq(false)

  it "matches signed range membership at both endpoints and just outside" ->
    n = 4
    while n <= 6
      limit = 1 << (n-1)
      x = -limit
      while x < limit
        y = -limit
        while y < limit
          a = x < 0 ? -1-x : x
          b = y < 0 ? -1-y : y
          leading = true
          i = 1
          while i < n-1
            if (a & (1 << i)) != 0 && (b >> (n-1-i)) != 0
              leading = false
            i += 1
          p = x*y
          equal = ((p >> (n-1)) & 1) == ((p >> n) & 1)
          expect(leading && equal).to eq(p >= -limit && p < limit)
          y += 1
        x += 1
      n += 1

spec_summary

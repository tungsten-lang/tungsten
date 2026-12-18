use spec
use ../lib/tensor_bound

# A 2 by 2 by 4 tensor. The last axis gives a 4 by 4 identity
# matrix, or its first three columns and one zero column.
-> tensor_bound_fixture(full)
  rows = []
  i = 0
  while i < 16
    a = 25+3*i
    j = 0
    while j < 3
      x = 1+3*(i/8)+j
      y = 7+3*((i/4)%2)+j
      z = 13+3*(i%4)+j
      v = a+j
      rows.push([-v,x])
      rows.push([-v,y])
      rows.push([-v,z])
      rows.push([v,-x,-y,-z])
      j += 1
    b = a+1; c = a+2
    a = -a if i%5 == 0 && (full || i != 15)
    rows.push([-a,-b,-c])
    rows.push([-a,b,c])
    rows.push([b,a,-c])
    rows.push([a,c,-b])
    i += 1
  rows

-> tensor_bound_trial(rows,meta)
  lits = i64[4*rows.size]; offs = i64[rows.size]; lens = i64[rows.size]
  i = 0
  rows.each -> (clause)
    offs[i] = 4*i
    lens[i] = clause.size
    j = 0
    clause.each -> (x)
      lits[4*i+j] = x
      j += 1
    i += 1
  wassat_tensor_refute(lits,offs,lens,72,rows.size,meta)

describe "Binary tensor flattening bounds" ->
  it "proves four independent columns cannot use three terms" ->
    meta = i64[6]
    expect(tensor_bound_trial(tensor_bound_fixture(true),meta)).to eq(true)
    expect([meta[0],meta[1],meta[2],meta[3],meta[4],meta[5]]).to eq([2,2,4,3,4,2])

  it "does not rule out a sum of three basis products" ->
    expect(tensor_bound_trial(tensor_bound_fixture(false),i64[6])).to eq(false)

  it "reads compact offsets and checks the last clause length" ->
    rows = tensor_bound_fixture(true)
    lits = i32[4*rows.size]; offs = i32[rows.size+1]
    i = 0; k = 0
    rows.each -> (row)
      row.each -> (x)
        lits[k] = x
        k += 1
      i += 1
      offs[i] = k
    meta = i64[6]
    expect(wassat_tensor_refute(lits,offs,i32[0],72,i,meta)).to eq(true)
    expect(meta[4]).to eq(4)
    offs[i] -= 1
    expect(wassat_tensor_refute(lits,offs,i32[0],72,i,i64[6])).to eq(false)
    expect(wassat_tensor_refute(lits,i32[i],i32[0],72,i,i64[6])).to eq(false)

  it "allows a wide row axis without shifting past the column word" ->
    bits = i8[244]; labels = i32[732]; dims = i64[3]
    factors = i32[2196]
    244.times -> (i)
      bits[i] = 1 if i / 4 == i%4
      3.times -> (k)
        factors[9*i+k] = i / 4+1
        factors[9*i+3+k] = 62
        factors[9*i+6+k] = i%4+63
    expect(wassat_tensor_axes(factors,3,244,labels,dims)).to eq(true)
    expect(dims[0]).to eq(61)
    expect(wassat_tensor_flat_rank(bits,labels,dims,0)).to eq(0)
    expect(wassat_tensor_flat_rank(bits,labels,dims,2)).to eq(4)

  it "requires both product implications and all four XOR rows" ->
    rows = tensor_bound_fixture(true)
    rows[2] = rows[1]
    expect(tensor_bound_trial(rows,i64[6])).to eq(false)
    rows = tensor_bound_fixture(true)
    rows[13] = rows[12]
    expect(tensor_bound_trial(rows,i64[6])).to eq(false)

  it "requires identical factor vectors and a complete rectangle" ->
    rows = tensor_bound_fixture(true)
    rows[0] = [-25,4]
    rows[3] = [25,-4,-7,-13]
    expect(tensor_bound_trial(rows,i64[6])).to eq(false)
    rows = tensor_bound_fixture(true)
    i = 0
    while i < 16
      rows[i] = rows[16+i]
      i += 1
    expect(tensor_bound_trial(rows,i64[6])).to eq(false)

spec_summary

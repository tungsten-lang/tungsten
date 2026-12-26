use spec
use ../lib/wassat

-> product_and(rows, v, args)
  long = "[v]"
  args.each -> (x)
    rows.push("[0-v] [x] 0")
    long += " [0-x]"
  rows.push(long + " 0")

-> product_ge(rows, v, a, b)
  product_and(rows, v, [a, 0-b])
  e = v+1
  rows.push("[a] [b] [e] 0")
  rows.push("[0-a] [0-b] [e] 0")
  rows.push("[a] [0-b] [0-e] 0")
  rows.push("[0-a] [b] [0-e] 0")
  product_and(rows, v+2, [0-v, 0-e])

# Assert P >= Q and k*Q >= k*P for each group. To refute strictness
# Wassat must multiply the first comparison by the shared bit k.
-> product_example(fault = false)
  rows = []
  j = 0
  while j < 3
    i = 1+5*j; v = 16+10*j
    product_and(rows, v, [i, i+1])
    product_and(rows, v+1, [i+2, i+3])
    product_ge(rows, v+2, v, v+1)
    k = i+4
    product_and(rows, v+5, [i+2, i+3, fault && j == 0 ? 0-k : k])
    product_and(rows, v+6, [i, i+1, k])
    product_ge(rows, v+7, v+5, v+6)
    j += 1
  product_and(rows, 46, [24, 34, 44])
  product_and(rows, 47, [-20, -30, -40, -25, -35, -45, -46])
  rows.push("47 0")
  wassat_parse_cnf_native("p cnf 47 [rows.size]\n" + rows.join("\n") + "\n")

describe "Cancellation of Boolean products" ->
  it "covers each strict comparison by a lifted inequality" ->
    w = i64[6]
    expect(wassat_product_circuit(product_example(), clock_ms()+20000, w)).to eq(true)
    expect(w[4]).to eq(6)
    expect(w[5]).to eq(3)

  it "allows a strict comparison with different multipliers" ->
    expect(wassat_product_circuit(product_example(true), clock_ms()+20000, i64[6])).to eq(false)

  it "requires complete parity and AND definitions" ->
    f = product_example()
    f["flat_lits"][f["flat_offs"][9]] = -16
    expect(wassat_product_circuit(f, clock_ms()+20000, i64[6])).to eq(false)
    f = product_example()
    f["flat_lits"][1] = 2
    expect(wassat_product_circuit(f, clock_ms()+20000, i64[6])).to eq(false)

  it "rejects a partial strictness cover and respects the deadline" ->
    f = product_example()
    expect(wassat_product_circuit(f, clock_ms()-1, i64[6])).to eq(false)
    # Replace the first equality in both directions of the AND definition.
    f["flat_lits"][f["flat_offs"][f["flat_ncl"]-13]+1] = 1
    f["flat_lits"][f["flat_offs"][f["flat_ncl"]-10]+1] = -1
    expect(wassat_product_circuit(f, clock_ms()+20000, i64[6])).to eq(false)

spec_summary

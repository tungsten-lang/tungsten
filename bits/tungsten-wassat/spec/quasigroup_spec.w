use spec
use ../lib/quasigroup

describe "Rotational quasigroup search" ->
  it "satisfies the law and the Latin constraints for different orders" ->
    [5,9].each -> (n)
      table = i64[n*n]
      meta = i64[3]
      expect(wassat_quasi_table(n,table,meta,clock_ms()+10000)).to eq(true)
      x = 0
      while x < n
        expect(table[x*n+x]).to eq(x+1)
        row = 0
        col = 0
        y = 0
        while y < n
          z = table[x*n+y]-1
          w = table[y*n+x]-1
          row |= 1<<z
          col |= 1<<w
          expect(table[w*n+z]).to eq(x+1)
          y += 1
        expect(row).to eq((1<<n)-1)
        expect(col).to eq((1<<n)-1)
        x += 1

  it "returns a miss on an unsuitable order or an expired deadline" ->
    expect(wassat_quasi_table(6,i64[36],i64[3],clock_ms()+10000)).to eq(false)
    expect(wassat_quasi_table(9,i64[81],i64[3],clock_ms()-1)).to eq(false)

spec_summary

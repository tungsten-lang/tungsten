use spec
use ../lib/bva

+ BvaProofRows
  ro :rows

  -> new
    @rows = []

  -> clause(pivot,a,b = 0)
    @rows.push(b == 0 ? [pivot,a] : [pivot,a,b])

-> bva_product
  lits = i64[40]
  offs = i64[20]
  lens = i64[20]
  i = 0
  [1,-2,3,4].each -> (m)
    [5,6,-7,8,9].each -> (r)
      lits[2*i] = r
      lits[2*i+1] = m
      offs[i] = 2*i
      lens[i] = 2
      i += 1
  { "nvars": 9, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens, "flat_ncl": i }

describe "Bounded variable addition in DRAT" ->
  it "emits every defining row with the fresh pivot first" ->
    writer = BvaProofRows.new
    factored = wassat_bva_lift(bva_product(),0,2,8,0,writer)
    expect(factored["formula"]["nvars"]).to eq(10)
    expect(writer.rows.size).to eq(9)
    before = true
    writer.rows.each -> (row)
      before = false if row[0] > 0
      expect(row[0]).to eq(before ? -10 : 10)

  it "preserves signed ternaries and intermediate extensions in creation order" ->
    cl = i64[12]
    lens = i64[4]
    # Skip an input clause. Variable 7 is used in another factorization.
    cl[3] = 3; cl[4] = 4; cl[5] = 15; lens[1] = 3
    cl[6] = 9; cl[7] = 14; lens[2] = 2
    cl[9] = 14; cl[10] = 17; lens[3] = 2
    writer = BvaProofRows.new
    wassat_bva_extensions(writer,cl,lens,1,4)
    expect(writer.rows).to eq([[-7,-1,2],[7,-4],[-8,7]])

  it "leaves the proof empty if the reduction is too small" ->
    writer = BvaProofRows.new
    reduced = wassat_bva_lift(bva_product(),0,3,8,0,writer)
    expect(reduced["formula"]).to eq(nil)
    expect(writer.rows.size).to eq(0)

spec_summary

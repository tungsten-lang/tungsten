use spec
use ../lib/wassat

-> sorting_all_words(n)
  words = i8[1<<n]; i = 0
  while i < words.size
    words[i] = 1; i += 1
  words

-> sorting_one_case(words, n, depth, deadline)
  job = wassat_sorting_case(words,n,depth,deadline,1)
  return false if job == nil
  wassat_sorting_batch([job],i64[9])

-> sorting_check_carry(enforce)
  # Input 10 on two wires. The selector orders it, but an idle pair
  # leaves an inversion. Only the two clauses together force selection.
  rows = enforce ? "p cnf 2 2\n1 2 0\n1 -2 0\n" : "p cnf 2 1\n1 2 0\n"
  f = wassat_parse_cnf_native(rows)
  m = i64[32]; m[0] = 2; m[1] = 1; m[2] = 1
  allowed = i32[4]; allowed[1] = 1; allowed[2] = 1
  inputs = i8[4]; inputs[1] = 1
  owners = i32[3]; owners[2] = 1
  proof = WassatSortingProjection.new(f,m,clock_ms()+10000,i64[9])
  proof.check(f,allowed,owners,inputs,0,2)

describe "Sorting network projection" ->
  it "requires evidence even for idle wires" ->
    expect(sorting_check_carry(true)).to eq(true)
    expect(sorting_check_carry(false)).to eq(false)

  it "chooses the densest interval with fixed outer wires" ->
    v = i32[3]; v[0] = 17; v[1] = 2; v[2] = 6
    work = i64[9]
    inputs = wassat_sorting_interval(v,3,5,4,work)
    expect(work[7]).to eq(1)
    expect(inputs[1]).to eq(1)
    expect(inputs[3]).to eq(1)

  it "covers all partial matchings of four wires by a full first layer" ->
    c = WassatSortingCover.new(4,clock_ms()+10000)
    expect(c.build(sorting_all_words(4))).to eq(true)
    expect(c.matchings).to eq(10)
    expect(c.size).to eq(1)
    words = c.ordered(0)
    count = 0; i = 0
    while i < words.size
      count += words[i]; i += 1
    expect(count).to eq(9)
    expect(wassat_sorting_connected(words,4)).to eq(true)

  it "rejects a gap between adjacent ranks" ->
    words = i8[8]; words[0] = 1; words[4] = 1; words[6] = 1; words[7] = 1
    expect(wassat_sorting_connected(words,3)).to eq(true)
    words[1] = 1
    expect(wassat_sorting_connected(words,3)).to eq(false)
    expect(sorting_one_case(words,3,2,clock_ms()+30000)).to eq(false)

  it "distinguishes the two and three layer problems on four wires" ->
    inputs = sorting_all_words(4)
    expect(sorting_one_case(inputs,4,2,clock_ms()+30000)).to eq(true)
    expect(sorting_one_case(inputs,4,3,clock_ms()+30000)).to eq(false)

  it "requires a contradiction from every job in a batch" ->
    d = clock_ms()+30000
    words = sorting_all_words(4)
    a = wassat_sorting_case(words,4,2,d,2)
    b = wassat_sorting_case(words,4,3,d,2)
    work = i64[9]
    expect(wassat_sorting_batch([a,b],work)).to eq(false)
    expect(work[8]).to eq(1)
    c = wassat_sorting_case(words,4,2,d,2)
    e = wassat_sorting_case(sorting_all_words(3),3,2,d,2)
    work = i64[9]
    expect(wassat_sorting_batch([c,e],work)).to eq(true)
    expect(work[8]).to eq(2)

  it "declines an unfinished cover or suffix search" ->
    x = sorting_all_words(4)
    c = WassatSortingCover.new(4,clock_ms()-1)
    expect(c.build(x)).to eq(false)
    expect(sorting_one_case(x,4,2,clock_ms()-1)).to eq(false)

spec_summary

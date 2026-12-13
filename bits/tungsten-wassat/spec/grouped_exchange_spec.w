use spec
use ../lib/grouped_exchange

describe "Grouped packing exchanges" ->
  it "counts a shared choice twice only for a two-hit demand" ->
    hit = i64[4]
    single = i64[4]
    hit[0] = 1
    single[0] = 1
    hit[1] = 3
    hit[2] = 4
    single[2] = 4
    hit[3] = 2
    expect(wassat_exchange_target(3,3,hit,single)).to eq(3)
    path = i64[3]
    path[0] = 0
    path[1] = 2
    path[2] = 3
    expect(wassat_exchange_covers(7,path,hit,single,7,3)).to eq(false)
    expect(wassat_exchange_covers(7,path,hit,single,7,1)).to eq(true)
    path[0] = 1
    expect(wassat_exchange_covers(7,path,hit,single,7,3)).to eq(false)
    hit[3] = 7
    expect(wassat_exchange_target(3,3,hit,single)).to eq(0)

  it "recovers the single removal that frees two exclusions" ->
    shared = 1 << 31
    a = shared | 1
    b = shared | 8
    expect(wassat_exchange_release(1,a,a)).to eq(a)
    expect(wassat_exchange_release(2,a+b,a ^ b)).to eq(shared)
    expect(wassat_exchange_release(2,a+8,a ^ 8)).to eq(0)
    expect(wassat_exchange_release(3,a+b+shared,a ^ b ^ shared)).to eq(0)

  it "restores pair and triple counts when a slot is released" ->
    # Slot 0 blocks choice 3. Slots 0 and 2 together block it again.
    ban = i64[20]
    ban[4] = 8
    ban[1] = 8
    ban[5] = 8
    offsets = i32[21]
    entries = i16[3]
    expect(wassat_exchange_index(1,ban,offsets,entries,clock_ms()+1000)).to eq(true)
    path = i64[3]
    chosen = i64[1]
    count = i64[4]
    total = i64[4]
    parity = i64[4]
    active = wassat_exchange_flip(0,0,0,path,chosen,offsets,entries,count,total,parity)
    active = wassat_exchange_flip(2,1,active,path,chosen,offsets,entries,count,total,parity)
    expect(active).to eq(5)
    expect(chosen[0]).to eq(3)
    expect(count[3]).to eq(2)
    expect(wassat_exchange_release(count[3],total[3],parity[3])).to eq(1)
    active = wassat_exchange_flip(0,0,active,path,chosen,offsets,entries,count,total,parity)
    expect(count[3]).to eq(0)
    expect(total[3]).to eq(0)
    expect(parity[3]).to eq(0)
    expect(chosen[0]).to eq(2)
    expect(active).to eq(4)

  it "checks interactions between two replacements against the retained slots" ->
    chosen = i64[2]
    chosen[0] = 1
    chosen[1] = 2
    ban = i64[66*67*2]
    ban[(67+2)*2+1] = 2
    expect(wassat_exchange_pair(66,ban,chosen,0,1,2)).to eq(false)
    expect(wassat_exchange_pair(66,ban,chosen,65,1,2)).to eq(true)
    ban[(67+66)*2] = 4
    expect(wassat_exchange_pair(66,ban,chosen,65,1,2)).to eq(false)

spec_summary

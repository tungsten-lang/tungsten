use spec
use ../lib/box_net_decode
use ../lib/box_net_regrow
use box_net_support

describe "Wassat common-net scratch reuse" ->
  it "bounds a path between the two anchors using both surfaces" ->
    f = box_net_fixture_flat(box_net_fixture_clauses,true)
    decoded = wassat_box_net_decode(f,i64[2],0,i64[32])
    dist = i32[400]
    expect(wassat_patch_distances(decoded["geometry"],decoded["state"],dist)).to eq(4)
    # Distance one encodes the goal. The wrong mate for an anchor is unreachable.
    expect(dist[44]).to eq(1)
    expect(dist[40]).to eq(0)
    expect(dist[4]).to eq(0)

  it "extends a shortest anchor path without reusing squares" ->
    f = box_net_fixture_flat(box_net_fixture_clauses,true)
    decoded = wassat_box_net_decode(f,i64[2],0,i64[32])
    g = decoded["geometry"]
    m = decoded["state"]
    dist = i32[400]
    length = wassat_patch_distances(g,m,dist)-1
    p = i64[WASSAT_PATCH_WORDS]
    rng = u64[1]
    rng[0] = 23
    expect(wassat_patch_add(g,p,0,4*m[1],0)).to eq(true)
    expect(wassat_patch_path(g,p,m,dist,rng,0,length)).to eq(true)
    expect(popcount(p[384])).to eq(length+1)
    expect(p[65] >> 2).to eq(m[2])
    path = p[384]
    size = wassat_patch_grow(g,p,rng)
    expect(size > length+1).to eq(true)
    expect(p[384] & path).to eq(path)
    expect(popcount(p[385])).to eq(size)

  it "removes both incidences, the planar position and all kept links on backtracking" ->
    f = box_net_fixture_flat(box_net_fixture_clauses,false)
    g = wassat_box_net_decode(f,i64[2],0,i64[32])["geometry"]
    p = i64[WASSAT_PATCH_WORDS]
    expect(wassat_patch_add(g,p,0,0,0)).to eq(true)
    u = wassat_patch_step(g,0,0,0)
    expect(wassat_patch_add(g,p,u,u,0)).to eq(false)
    expect(wassat_patch_add(g,p,u,u,2)).to eq(false)
    expect(wassat_patch_add(g,p,u,u,1)).to eq(true)
    bit = 1 << (u >> 2)
    expect(p[256]).to eq(bit)
    expect(wassat_patch_force(g,p,0,u,1)).to eq(false)
    expect(wassat_patch_at(p,1)).to eq(bit)
    wassat_patch_remove(p,bit)
    expect(p[384]).to eq(1)
    expect(p[385]).to eq(1)
    expect(p[256]).to eq(0)
    expect(wassat_patch_at(p,1)).to eq(0)
    expect(wassat_patch_add(g,p,u,u,1)).to eq(true)

  it "skips a block already at its target without changing the proposal stream" ->
    f = box_net_fixture_flat(box_net_fixture_clauses,false)
    decoded = wassat_box_net_decode(f,i64[2],0,i64[32])
    g = decoded["geometry"]
    m = decoded["state"]
    s = i64[4096]
    rng = u64[3]
    rng[0] = 29
    i = 0
    while i < m[0]
      s[i] = i
      i += 1
    wassat_box_net_inverse(s,m[0])
    expect(wassat_box_net_block(g,s,m,rng,3,3,0,4)).to eq(0)
    expect(rng[0]).to eq(29)
    expect(s[3]).to eq(3)
    expect(s[67]).to eq(0)

  it "keeps the initial best layout and recognizes a complete starting layout" ->
    m = i64[32]
    m[0] = 10
    m[9] = 1000000
    m[18] = 2
    s = i64[4096]
    s[2] = 7
    s[66] = 3
    expect(wassat_box_net_record(s,m,80)).to eq(false)
    expect(m[9]).to eq(80)
    s[2] = 9
    expect(wassat_box_net_record(s,m,100)).to eq(false)
    expect(s[194]).to eq(7)
    expect(s[258]).to eq(3)
    m[18] = 1
    expect(wassat_box_net_record(s,m,11)).to eq(true)
    expect(s[194]).to eq(9)
    expect(m[24]).to eq(1)

  it "preserves the bijection and both anchors while constructing fresh paths" ->
    formula = box_net_fixture_flat(box_net_fixture_clauses,false)
    stop = i64[2]
    decoded = wassat_box_net_decode(formula,stop,0,i64[32])
    state = decoded["state"]
    geometry = decoded["geometry"]
    scratch = i64[4096]
    rng = u64[3]
    rng[0] = 712837
    state[30] = 1
    candidate = wassat_box_net_search(geometry,scratch,state,rng,stop,0,512)
    expect(state[25]).to eq(0)
    expect(state[9] < 1000000).to eq(true)
    expect(state[8] <= 512).to eq(true)
    expect(state[8]).to eq(state[27]+state[28])
    expect(state[26] > 0).to eq(true)
    expect(state[29] >= state[26]).to eq(true)
    seen = i8[10]
    i = 0
    while i < 10
      v = scratch[192+i]
      expect(v >= 0 && v < 10).to eq(true)
      if v >= 0 && v < 10
        expect(seen[v]).to eq(0)
        seen[v] = 1
      expect(scratch[256+i] >= 0 && scratch[256+i] < 4).to eq(true)
      i += 1
    expect(scratch[192]).to eq(0)
    expect(scratch[193]).to eq(1)
    expect(scratch[256]).to eq(0)
    if candidate == 1
      expect(state[18]).to eq(1)
      expect(state[19]+state[20]+state[21]+state[22]).to eq(0)

  it "resolves coordinate collisions and restores the older branch entries" ->
    scratch = i64[4096]
    # These three distinct coordinates all hash to bucket zero.
    scratch[2112] = 0; scratch[2176] = 0
    scratch[2113] = 1; scratch[2177] = 23
    scratch[2114] = -1; scratch[2178] = -23
    scratch[2560] = 3
    scratch[2688] = 0; scratch[2689] = 1; scratch[2690] = 2
    expect(wassat_box_net_path_find(scratch,0,0)).to eq(0)
    expect(wassat_box_net_path_find(scratch,1,23)).to eq(1)
    expect(wassat_box_net_path_find(scratch,-1,-23)).to eq(2)
    expect(wassat_box_net_path_find(scratch,2,46)).to eq(-1)
    # Backtracking removes the deepest entry, not the whole bucket.
    scratch[2560] = scratch[2690]
    expect(wassat_box_net_path_find(scratch,-1,-23)).to eq(-1)
    expect(wassat_box_net_path_find(scratch,1,23)).to eq(1)
    expect(wassat_box_net_path_find(scratch,0,0)).to eq(0)
    scratch[2560] = scratch[2689]
    expect(wassat_box_net_path_find(scratch,1,23)).to eq(-1)
    expect(wassat_box_net_path_find(scratch,0,0)).to eq(0)
    scratch[2560] = scratch[2688]
    expect(wassat_box_net_path_find(scratch,0,0)).to eq(-1)
    expect(scratch[2752]).to eq(10)
    expect(scratch[2753] >= 10).to eq(true)

spec_summary

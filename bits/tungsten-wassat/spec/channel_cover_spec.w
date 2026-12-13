use spec
use ../lib/wassat

-> channel_test_formula(n,clauses)
  count = 0
  clauses.each -> (row) count += row.size
  lits = i64[count]; offs = i64[clauses.size]; lens = i64[clauses.size]
  i = 0; at = 0
  clauses.each -> (row)
    offs[i] = at; lens[i] = row.size; i += 1
    row.each -> (v)
      lits[at] = v; at += 1
  { "nvars": n, "flat_ncl": i, "flat_lits": lits, "flat_offs": offs, "flat_lens": lens }

describe "Projected channel covers" ->
  it "derives exact-one columns only from pairwise incompatible values" ->
    rows = i32[9*WASSAT_CHANNEL_STRIDE]; adj = i8[9]
    i = 0
    while i < 3
      b = i*WASSAT_CHANNEL_STRIDE; rows[b] = 3
      j = 0
      while j < 3
        adj[i*3+j] = 1 if i != j
        rows[b+1+j] = 3*i+j+1; j += 1
      i += 1
    m = i64[32]; stop = i64[4]
    adj[1] = 0; adj[3] = 0
    expect(wassat_channel_columns(3,adj,rows,m,stop,0)).to eq(3)
    adj[1] = 1; adj[3] = 1
    expect(wassat_channel_columns(3,adj,rows,m,stop,0)).to eq(6)
    b = 3*WASSAT_CHANNEL_STRIDE
    expect(rows[b]).to eq(3)
    expect(rows[b+1]+rows[b+2]+rows[b+3]).to eq(18)

  it "merges the two exceptional choices of overlapping exact-one rows" ->
    w = WASSAT_CHANNEL_STRIDE; rows = i32[2*w]; parent = i32[6]
    i = 1
    while i <= 5
      parent[i] = i; i += 1
    rows[0] = 3; rows[1] = 1; rows[2] = 3; rows[3] = 5
    rows[w] = 3; rows[w+1] = 2; rows[w+2] = 3; rows[w+3] = 4
    expect(wassat_channel_match(rows,0,w,parent)).to eq(0)
    rows[w+1] = 1
    expect(wassat_channel_match(rows,0,w,parent)).to eq(1)
    expect(parent[5]).to eq(4)
    expect(wassat_channel_normalize(2,rows,parent)).to eq(1)
    expect(wassat_channel_match(rows,0,w,parent)).to eq(-1)

  it "advances narrow domains in the dense half and rebuilds activation order" ->
    rank = i32[13]
    # The first two domains have widths 4 and 2. The latter is moved
    # ahead of the former. A second width-2 domain is in the sparse half.
    x = 1
    while x <= 12
      rank[x] = x <= 4 ? 0 : (x <= 6 ? 1 : (x <= 8 ? 2 : 3))
      x += 1
    priority = i32[4]; order = i32[4]; alternate = i32[4]; rows = i32[4*WASSAT_CHANNEL_STRIDE]
    i = 0
    while i < 4
      priority[i] = i; order[i] = i
      rows[i*WASSAT_CHANNEL_STRIDE] = 1; rows[i*WASSAT_CHANNEL_STRIDE+1] = i+1
      i += 1
    expect(wassat_channel_narrow(4,rank,12,priority,order,alternate)).to eq(1)
    expect(alternate[0]).to eq(1); expect(alternate[1]).to eq(0)
    expect(alternate[2]).to eq(2); expect(alternate[3]).to eq(3)
    start = i32[6]; occ = i32[4]
    wassat_channel_incidence(4,4,order,rows,start,occ)
    expect(occ[start[1]]).to eq(0)
    wassat_channel_incidence(4,4,alternate,rows,start,occ)
    expect(occ[start[1]]).to eq(1); expect(occ[start[2]]).to eq(0)
    expect(start[5]).to eq(4)

  it "updates every active row covered by a single choice on insertion and eviction" ->
    start = i32[4]; start[2] = 3; start[3] = 3
    occ = i32[3]; occ[1] = 1; occ[2] = 2
    offset = i32[4]; offset[2] = 1; offset[3] = 2
    ban = i32[2]; ban[0] = 2; ban[1] = 1
    on = i8[3]; owner = i32[3]; pos = i32[3]; missing = i32[3]
    weight = i32[3]; cost = i32[3]
    pos[1] = 1; missing[1] = 1; weight[0] = 107; weight[1] = 110; weight[2] = 126
    holes = wassat_channel_toggle(1,true,2,2,start,occ,offset,ban,on,owner,pos,missing,weight,cost)
    expect(holes).to eq(0)
    expect(cost[2]).to eq(217)
    expect(owner[2]).to eq(0)
    wassat_channel_reprice(2,100,weight,owner,cost,offset,ban)
    expect(cost[2]).to eq(208)
    holes = wassat_channel_toggle(1,false,2,holes,start,occ,offset,ban,on,owner,pos,missing,weight,cost)
    expect(holes).to eq(2)
    expect(cost[2]).to eq(0)
    expect(missing[pos[1]]).to eq(1)

  it "reassembles independent components, forced values and peeled domains" ->
    rows = [[2,1],[3,4],[6,5],[7,8],[10,9],[11,12],[13,14],[15,16],
            [-1,-3],[-2,-4],[-1,-5],[-2,-6],[-3,-6],[-4,-5],
            [-7,-9],[-8,-10],[-7,-11],[-8,-12],[-9,-12],[-10,-11],[-1,-13],[-16]]
    f = channel_test_formula(16,rows); m = i64[32]
    result = wassat_channel_cover(f,m,i64[4],0)
    expect(result != nil).to eq(true)
    expect(m[28]).to eq(2)
    expect(m[26]).to eq(2)
    expect(m[27]).to eq(2)
    expect(m[16]).to eq(1)
    expect(m[14]).to eq(rows.size)
    expect(result["model"][14]).to eq(15)
    expect(result["model"][15]).to eq(-16)

  it "declines a contradiction, cancellation or expired deadline" ->
    f = channel_test_formula(4,[[1,2],[3,4],[-1,-3],[-2,-4],[-1,-4],[-2,-3]])
    expect(wassat_channel_cover(f,i64[32],i64[4],0)).to eq(nil)
    stop = i64[4]; z = wassat_stop_cancel(stop)
    expect(wassat_channel_cover(f,i64[32],stop,0)).to eq(nil)
    expect(wassat_channel_cover(f,i64[32],i64[4],1)).to eq(nil)

spec_summary

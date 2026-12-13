# Gradually extend a partial exact cover, keeping all selected choices
# mutually compatible. In a move, evict the selections blocking the new
# choice, then fill every active row containing it.
use channel_reduce
use xorshift

-> wassat_channel_draw(rng,size) (i64[] i64) i64
  (wassat_xorshift32(rng)*size) >> 32

# Store row incidences in activation order. An inactive suffix is ignored.
-> wassat_channel_incidence(n,count,order,rows,start,occ) (i64 i64 i32[] i32[] i32[] i32[]) i64
  x = 0
  while x <= count+1
    start[x] = 0; x += 1
  i = 0
  while i < n
    base = order[i]*WASSAT_CHANNEL_STRIDE; j = 1
    while j <= rows[base]
      start[rows[base+j]] += 1; j += 1
    i += 1
  x = 1
  while x <= count+1
    start[x] += start[x-1]; x += 1
  while i > 0
    i -= 1; base = order[i]*WASSAT_CHANNEL_STRIDE; j = 1
    while j <= rows[base]
      x = rows[base+j]; start[x] -= 1; occ[start[x]] = i; j += 1
  1

# Each row contributes its current weight to the cost of displacing its
# owner. Only uncovered rows gain weight between rescalings.
-> wassat_channel_toggle(v,add,active,holes,start,occ,offset,ban,on,owner,pos,missing,weight,cost) (i64 bool i64 i64 i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i32[] i32[]) i64
  on[v] = add ? 1 : 0
  p = start[v]; delta = 0
  while p < start[v+1] && occ[p] < active
    i = occ[p]; p += 1
    if add
      owner[i] = v; delta += weight[i]
      holes -= 1; last = missing[holes]; missing[pos[i]] = last; pos[last] = pos[i]
    else
      owner[i] = 0; delta -= weight[i]
      pos[i] = holes; missing[holes] = i; holes += 1
  p = offset[v]
  while p < offset[v+1]
    cost[ban[p]] += delta; p += 1
  holes

-> wassat_channel_reprice(active,base,weight,owner,cost,offset,ban) (i64 i64 i32[] i32[] i32[] i32[] i32[]) i64
  i = 0
  while i < active
    old = weight[i]; weight[i] = base+(old-base)/2
    x = owner[i]
    if x != 0
      p = offset[x]
      while p < offset[x+1]
        cost[ban[p]] += weight[i]-old; p += 1
    i += 1
  1

-> wassat_channel_pick(active,holes,step,order,rows,start,occ,offset,tabu,missing,weight,cost,rng) (i64 i64 i64 i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i32[] i64[]) i64
  low = 1 << 55
  ties = 0; pick = 0; at = wassat_channel_draw(rng,holes)
  width = holes
  width = 48 if width > 48
  width = 4 if holes > 100
  h = 0
  while h < width
    row = order[missing[(at+h)%holes]]*WASSAT_CHANNEL_STRIDE; h += 1
    j = 1
    while j <= rows[row]
      v = rows[row+j]; j += 1
      score = cost[v] ## i64
      next if tabu[v] > step && score > 0
      p = start[v]
      while p < start[v+1] && occ[p] < active
        score -= weight[occ[p]]; p += 1
      score = score*100+offset[v+1]-offset[v] if step < active
      next if score > low
      if score < low
        ties = 0; low = score
      ties += 1
      pick = v if wassat_channel_draw(rng,ties) == 0
  return pick if pick != 0
  row = order[missing[at]]*WASSAT_CHANNEL_STRIDE
  rows[row+1+wassat_channel_draw(rng,rows[row])]

-> wassat_channel_attempt(active,attempt,rng,order,rows,start,occ,offset,ban,on,owner,pos,missing,weight,cost,tabu,
                          prior,elite,record,m,stop,deadline) (i64 i64 i64[] i32[] i32[] i32[] i32[] i32[] i32[] i8[] i32[] i32[] i32[] i32[] i32[] i32[] i8[] i8[] i64[] i64[] i64[] i64) i64
  base = (attempt & 1) == 0 ? 200 : 100
  tenure = 5+attempt%12; bump = 1+attempt%7
  fresh = attempt%6 == 0; mutate = fresh ? 0 : attempt%5
  i = 0
  while i < active
    weight[i] = base; owner[i] = 0; pos[i] = i; missing[i] = i; i += 1
  v = 1
  while v < on.size
    on[v] = 0; cost[v] = 0; tabu[v] = 0; v += 1
  holes = active; v = 1
  while v < on.size
    if (fresh ? prior[v] : elite[v]) != 0 && cost[v] == 0
      if mutate == 0 || wassat_channel_draw(rng,100) >= mutate
        holes = wassat_channel_toggle(v,true,active,holes,start,occ,offset,ban,on,owner,pos,missing,weight,cost)
    v += 1
  return 1 if holes == 0
  best = order.size; step = 0
  while step < 18000
    return 0 if (step & 255) == 0 && wassat_sparse_domain_poll(m,stop,deadline) != 0
    step += 1; m[30] += 1
    v = wassat_channel_pick(active,holes,step,order,rows,start,occ,offset,tabu,missing,weight,cost,rng)
    if cost[v] > 0
      p = offset[v]
      while p < offset[v+1]
        x = ban[p]; p += 1
        if on[x] != 0
          holes = wassat_channel_toggle(x,false,active,holes,start,occ,offset,ban,on,owner,pos,missing,weight,cost)
          tabu[x] = step+1+wassat_channel_draw(rng,tenure)+holes/3
    holes = wassat_channel_toggle(v,true,active,holes,start,occ,offset,ban,on,owner,pos,missing,weight,cost)
    return 1 if holes == 0
    if holes < best
      best = holes
      if holes <= record[0]
        record[0] = holes
        x = 1
        while x < on.size
          elite[x] = on[x]; x += 1
    if step%3 == 0
      i = 0
      while i < holes
        weight[missing[i]] += bump; i += 1
    if step%5000 == 0
      wassat_channel_reprice(active,base,weight,owner,cost,offset,ban)
  0

-> wassat_channel_walk(n,count,schedule,alternate,changed,rows,offset,ban,on,m,stop,deadline) (i64 i64 i32[] i32[] i64 i32[] i32[] i32[] i8[] i64[] i64[] i64) i64
  start = i32[count+2]; occ = i32[32*n]
  owner = i32[n]; pos = i32[n]; missing = i32[n]; weight = i32[n]
  cost = i32[count+1]; tabu = i32[count+1]; prior = i8[count+1]; elite = i8[count+1]
  rng = i64[1]; record = i64[1]
  turn = 0
  while turn < 8
    narrow = (turn & 1) != 0
    pass = turn / 2; turn += 1
    next if narrow && changed == 0
    order = narrow ? alternate : schedule
    wassat_channel_incidence(n,count,order,rows,start,occ)
    x = 1
    while x <= count
      prior[x] = 0; x += 1
    part = 0
    while true
      active = 64+part*32
      active = n if active > n
      # Allow more retries as the alternate schedule grows. A late
      # restart can involve several already interlocking cliques.
      rounds = 288
      rounds = 2*active if narrow && active > 144
      rounds = 1024 if rounds > 1024
      m[31] = active; record[0] = active+1
      x = 1
      while x <= count
        elite[x] = prior[x]; x += 1
      attempt = 0; done = 0
      while attempt < rounds
        return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
        rng[0] = 1+pass*2029+part*4096+attempt
        done = wassat_channel_attempt(active,attempt,rng,order,rows,start,occ,offset,ban,on,owner,pos,missing,weight,cost,tabu,
          prior,elite,record,m,stop,deadline)
        break if done != 0
        attempt += 1
      break if done == 0
      return 1 if active == n
      x = 1
      while x <= count
        prior[x] = on[x]; x += 1
      part += 1
  0

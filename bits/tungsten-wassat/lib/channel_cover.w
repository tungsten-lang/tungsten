use channel_walk
use domain_sparse_walk

# Sort each exclusion list by transposing the symmetric graph. This
# makes ejection and tie breaking independent of negative clause order.
-> wassat_channel_transpose(count,offset,ban) (i64 i32[] i32[])
  sorted = i32[offset[count+1]]; cursor = i32[count+1]
  x = 1
  while x <= count
    cursor[x] = offset[x]; x += 1
  x = 1
  while x <= count
    p = offset[x]
    while p < offset[x+1]
      y = ban[p]; p += 1
      sorted[cursor[y]] = x; cursor[y] += 1
    x += 1
  sorted

-> wassat_channel_solve_component(n,queue,index,number,d,sol,m,stop,deadline)
  first = d["first"]; values = d["values"]; owner = d["owner"]; allowed = d["allowed"]
  heads = d["heads"]; edges = d["edges"]; order = i32[n]
  return 0 if wassat_channel_order(n,queue,index,owner,first,values,allowed,d["peeled"],heads,edges,order,m,stop,deadline) == 0
  raw = i32[n*32+1]; rank = i32[n*32+1]
  rows = i32[WASSAT_CHANNEL_MAX_ROWS*WASSAT_CHANNEL_STRIDE]
  count = wassat_channel_number(n,order,first,values,allowed,raw,number,rank,rows)
  adj = i8[n*n]
  return 0 if wassat_channel_graph(n,rows,raw,number,rank,heads,edges,adj,m,stop,deadline) == 0
  length = wassat_channel_columns(n,adj,rows,m,stop,deadline)
  return 0 if wassat_sparse_domain_poll(m,stop,deadline) != 0
  priority = i32[length]; i = 0
  while i < length
    priority[i] = i < n ? i : -1; i += 1
  capacity = 31*count; x = 1
  while x <= count
    v = raw[x]; capacity += heads[v+1]-heads[v]; x += 1
  parent = i32[count+1]; offset = i32[count+2]; ban = i32[capacity]
  reduced = wassat_channel_reduce(length,count,raw,number,rank,parent,heads,edges,offset,ban,rows,priority,m,stop,deadline)
  return 0 if reduced == 0
  schedule = i32[reduced]; alternate = i32[reduced]
  wassat_channel_schedule(reduced,rows,rank,priority,schedule)
  changed = wassat_channel_narrow(n,rank,count,priority,schedule,alternate)
  sorted = wassat_channel_transpose(count,offset,ban)
  on = i8[count+1]
  m[28] += 1; m[29] += reduced
  hit = wassat_channel_walk(reduced,count,schedule,alternate,changed,rows,offset,sorted,on,m,stop,deadline)
  if env("WASSAT_PROFILE") == "1"
    wassat_prof_note("channel_cover domains=[n] columns=[length-n] rows=[reduced] reached=[m[31]] steps=[m[30]] hit=[hit]")
  return 0 unless hit == 1
  x = 1
  while x <= count
    v = raw[x]; number[v] = 0
    sol[owner[v]-1] = v if on[parent[x]] != 0
    x += 1
  1

# Components share only peeled domains. Rebuild their exclusion counts
# before extending in reverse peel order, then replay the full CNF.
-> wassat_channel_cover(f,m,stop,deadline)
  d = wassat_sparse_domain_prepare(f,m,stop,deadline)
  return nil if d == nil
  nb = d["nb"]; nv = d["nv"]; core = nb-m[26]
  return nil if core > WASSAT_CHANNEL_MAX_DOMAINS
  peeled = d["peeled"]; first = d["first"]; values = d["values"]; owner = d["owner"]
  allowed = d["allowed"]; heads = d["heads"]; edges = d["edges"]
  queue = i32[core]; index = i32[nb]; number = i32[nv+1]
  sol = i32[nb]; counts = i32[nv+1]; b = 0
  while b < nb
    if peeled[b] == 0 && index[b] == 0
      n = wassat_channel_component(b,queue,index,owner,first,values,allowed,peeled,heads,edges,m,stop,deadline)
      return nil if n == 0
      return nil if wassat_channel_solve_component(n,queue,index,number,d,sol,m,stop,deadline) != 1
    b += 1
  b = 0
  while b < nb
    if peeled[b] == 0
      v = sol[b]; p = heads[v]
      return nil if v == 0
      while p < heads[v+1]
        counts[edges[p]] += 1; p += 1
    b += 1
  return nil if wassat_sparse_domain_extend(values,first,allowed,heads,edges,d["order"],sol,counts,m,stop,deadline) == 0
  return nil if wassat_sparse_domain_verify(f["flat_lits"],f["flat_offs"],f["flat_lens"],f["flat_ncl"],owner,sol,m,stop,deadline) == 0
  model = []; v = 1
  while v <= nv
    model.push(sol[owner[v]-1] == v ? v : -v); v += 1
  { "lane": "channel_cover", "model": model, "meta": m }

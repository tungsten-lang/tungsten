in Tureal

# Slot numbers are one-based in the directory. Zero is always a miss.
# A miss never evicts an ancestor of the requested cut, including parents
# needed only as fallback until the other child arrives.
-> tu_cluster_victim(occupants,used,status,n) (i32[] i64[] u8[] i64) i64
  i = 0 ## i64
  best = -1 ## i64
  while i < n
    if status[occupants[i]] == 0 && (best < 0 || used[i] < used[best])
      best = i
    i += 1
  best

-> tu_cluster_missing(order,count,slots,missing) (i64[] i64 i32[] i32[]) i64
  i = 0 ## i64
  n = 0 ## i64
  while i < count
    id = order[i]
    if slots[id] == 0
      missing[n] = id
      n += 1
    i += 1
  n

# The stack holds only complete sibling pairs. The first incomplete
# split is drawn at its parent. The same marks drive the pooled VBO
# and the independent-mesh reference path. Clear only the live prefix.
-> tu_cluster_emit(links,info,status,slots,n,root,stack,mask,colors,totals) (i32[] i64[] u8[] i32[] i64 i64 i32[] u8[] i64 i64[]) i64
  i = 0 ## i64
  while i < n
    mask[i] = 0
    i += 1
  stack[0] = root
  top = 1 ## i64
  drawn = 0 ## i64
  triangles = 0 ## i64
  covered = 0 ## i64
  while top > 0
    top -= 1
    id = stack[top]
    left = links[2*id]
    right = links[2*id+1]
    if status[id] == 2 && slots[left] > 0 && slots[right] > 0
      stack[top] = right
      stack[top+1] = left
      top += 2
    else
      idx = slots[id]-1
      return -1 if idx < 0
      mask[idx] = colors == 1 ? 1+(id*47)%101 : 102
      triangles += info[2*id]
      covered += info[2*id+1]
      drawn += 1
  totals[0] = triangles
  totals[1] = covered
  drawn

# Update the LRU exactly once against the full request set. Individual
# placements can use coarser ancestors without displacing their children.
-> tu_cluster_draw(links,info,status,slots,occupants,used,n,tick,root,stack,mask,colors,totals) (i32[] i64[] u8[] i32[] i32[] i64[] i64 i64 i64 i32[] u8[] i64 i64[]) i64
  i = 0 ## i64
  while i < n
    used[i] = tick if status[occupants[i]] > 0
    i += 1
  tu_cluster_emit(links,info,status,slots,n,root,stack,mask,colors,totals)

in Tureal

# Select the largest projected errors first. Keep the scores and IDs in
# parallel arrays so the frontier never allocates a pair per candidate.
# Equal scores preserve the child and heap tie order of PagePriority.
-> tu_cluster_push(ids,scores,n,id,score) (i64[] f64[] i64 i64 f64) i64
  i = n
  while i > 0
    parent = (i-1) / 2
    break if scores[parent] >= score
    ids[i] = ids[parent]
    scores[i] = scores[parent]
    i = parent
  ids[i] = id
  scores[i] = score
  n+1

-> tu_cluster_pop(ids,scores,n) (i64[] f64[] i64) i64
  best = ids[0]
  last = n-1
  i = 0 ## i64
  while 2*i+1 < last
    j = 2*i+1
    j += 1 if j+1 < last && scores[j+1] > scores[j]
    break if scores[last] >= scores[j]
    ids[i] = ids[j]
    scores[i] = scores[j]
    i = j
  ids[i] = ids[last]
  scores[i] = scores[last]
  best

# Largest projected error first. Only the first field determines priority.
# The remaining fields belong to the terrain or mesh traversal.
+ PagePriority
  -> new
    @heap = []

  -> size
    @heap.size

  -> push(item)
    i = @heap.size
    @heap.push(item)
    while i > 0
      parent = (i-1) / 2
      break if @heap[parent][0] >= item[0]
      @heap[i] = @heap[parent]
      i = parent
    @heap[i] = item

  -> pop
    best = @heap[0]
    last = @heap.pop
    i = 0
    while 2*i+1 < @heap.size
      j = 2*i+1
      j += 1 if j+1 < @heap.size && @heap[j+1][0] > @heap[j][0]
      break if last[0] >= @heap[j][0]
      @heap[i] = @heap[j]
      i = j
    @heap[i] = last if @heap.size > 0
    best

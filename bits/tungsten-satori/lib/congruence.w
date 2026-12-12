CONGRUENCE_NODE_LIMIT = 1024

# Ground congruence closure for one fixed set of local equalities. No proof
# crosses a branch. Union-find answers connectivity queries, while a separate
# graph of kernel theorems explains the actual path between two terms.
+ CongruenceClosure
  -> new(@k)
    @heads = {}
    @initialized = false
    @buckets = {}
    @terms = []
    @parent = []
    @sizes = []
    @edges = []
    @children = {}
    @uses = []
    @signatures = {}
    @pending = []

  # Hashes select candidates only. The node id is unique even on collisions.
  -> node(t)
    bucket = @buckets[t.h]
    if bucket != nil
      bucket.each -> (i)
        if tm_eq(@terms[i], t)
          return i
    if @terms.size >= CONGRUENCE_NODE_LIMIT
      return nil
    i = @terms.size
    if bucket == nil
      @buckets[t.h] = [i]
    else
      bucket.push(i)
    @terms.push(t)
    @parent.push(i)
    @sizes.push(1)
    @edges.push([])
    @uses.push([])
    i

  -> root(i)
    while @parent[i] != i
      i = @parent[i]
    i

  # Store edges at their original endpoints, independent of union direction.
  # Only applications using the losing representative need a new signature.
  -> merge(a, b, proof)
    if a == b
      return
    # Keep an explicit shortcut even if the class is already connected.
    # It can avoid importing hypotheses from a longer path.
    @edges[a].push([b, proof, false])
    @edges[b].push([a, proof, true])
    x = root(a)
    y = root(b)
    if x == y
      return
    if @sizes[x] < @sizes[y]
      tmp = x
      x = y
      y = tmp
    @parent[y] = x
    @sizes[x] += @sizes[y]
    @uses[y].each -> (app)
      @uses[x].push(app)
      @pending.push(app)
    @uses[y] = []

  -> add(left, right, th)
    a = node(left)
    b = node(right)
    if a != nil && b != nil
      merge(a, b, th)
      # A prefix may rewrite after its arguments become equal.
      @heads[head_hash(left)] = true
      @heads[head_hash(right)] = true

  -> head_hash(t)
    while t.tag == :app
      t = t.a
    t.h

  -> fixed_head(t)
    h = head_hash(t)
    @heads[h] ? nil : h

  # Never open a binder. Register only applications that actually occur in
  # an equation or a query, including partially applied function terms.
  -> track(i, depth)
    t = @terms[i]
    if depth <= 0 || t.tag != :app || @children[i] != nil
      return
    fn_id = node(t.a)
    arg_id = node(t.b)
    if fn_id == nil || arg_id == nil
      return
    @children[i] = [fn_id, arg_id]
    @uses[root(fn_id)].push(i)
    @uses[root(arg_id)].push(i)
    @pending.push(i)
    track(fn_id, depth - 1)
    track(arg_id, depth - 1)

  -> saturate
    while @pending.size > 0
      i = @pending.pop
      pair = @children[i]
      # Node ids are below the limit. A key containing a retired representative
      # cannot match again because representatives are never recycled.
      key = root(pair[0]) * CONGRUENCE_NODE_LIMIT + root(pair[1])
      j = @signatures[key]
      if j == nil
        @signatures[key] = i
      elsif root(i) != root(j)
        other = @children[j]
        proof = @k.mk_comb(path(pair[0], other[0]), path(pair[1], other[1]))
        merge(i, j, proof)

  # Follow only the proof path, so unrelated hypotheses and oracle tags
  # from other members of the class do not enter the resulting theorem.
  -> path(a, b)
    if a == b
      return @k.refl(@terms[a])
    queue = [a]
    previous = {}
    previous[a] = true
    i = 0
    while i < queue.size && previous[b] == nil
      src = queue[i]
      @edges[src].each -> (edge)
        dst = edge[0]
        if previous[dst] == nil
          previous[dst] = [src, edge]
          queue.push(dst)
      i += 1
    proof = nil
    while b != a
      step = previous[b]
      edge = step[1]
      th = edge[2] ? @k.sym(edge[1]) : edge[1]
      proof = proof == nil ? th : @k.trans(th, proof)
      b = step[0]
    proof

  -> prove(left, right, depth)
    a = node(left)
    b = node(right)
    if a == nil || b == nil
      return nil
    if root(a) != root(b)
      if !@initialized
        @initialized = true
        n = @terms.size
        i = 0
        while i < n
          track(i, depth)
          i += 1
      else
        track(a, depth)
        track(b, depth)
      saturate
    root(a) == root(b) ? path(a, b) : nil

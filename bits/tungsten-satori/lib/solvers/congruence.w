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
    # Node ids and class sizes are bounded by CONGRUENCE_NODE_LIMIT.
    @parent = u16[0]
    @sizes = u16[0]
    @next = u16[0]
    @edges = []
    @functions = u16[0]
    @arguments = u16[0]
    @uses = []
    @signatures = {}
    @pending = u16[0]
    @queue = u16[0]
    @previous = u16[0]
    @via = []

  # Hashes select candidates only. The node id is unique even on collisions.
  -> node(t)
    head = @buckets[t.h]
    if head == nil
      head = CONGRUENCE_NODE_LIMIT
    i = head
    while i != CONGRUENCE_NODE_LIMIT
      if tm_eq(@terms[i], t)
        return i
      i = @next[i]
    if @terms.size >= CONGRUENCE_NODE_LIMIT
      return nil
    i = @terms.size
    @next.push(head)
    @buckets[t.h] = i
    @terms.push(t)
    @parent.push(i)
    @sizes.push(1)
    @edges.push([])
    @uses.push(nil)
    @functions.push(0)
    @arguments.push(0)
    @previous.push(0)
    @via.push(nil)
    i

  -> root(i)
    while @parent[i] != i
      @parent[i] = @parent[@parent[i]]
      i = @parent[i]
    i

  -> add_use(rep, app)
    if @uses[rep] == nil
      @uses[rep] = u16[0]
    @uses[rep].push(app)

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
    losing = @uses[y]
    if losing != nil
      @uses[y] = nil
      winning = @uses[x]
      if winning == nil
        @uses[x] = losing
      losing.each -> (app)
        if winning != nil
          winning.push(app)
        @pending.push(app)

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
    if depth <= 0 || t.tag != :app || @functions[i] != 0
      return
    fn_id = node(t.a)
    arg_id = node(t.b)
    if fn_id == nil || arg_id == nil
      return
    # Store one-based function ids so zero means untracked.
    @functions[i] = fn_id + 1
    @arguments[i] = arg_id
    add_use(root(fn_id), i)
    add_use(root(arg_id), i)
    @pending.push(i)
    track(fn_id, depth - 1)
    track(arg_id, depth - 1)

  -> saturate
    while @pending.size > 0
      i = @pending.pop
      fn_id = @functions[i] - 1
      arg_id = @arguments[i]
      # Node ids are below the limit. A key containing a retired representative
      # cannot match again because representatives are never recycled.
      key = root(fn_id) * CONGRUENCE_NODE_LIMIT + root(arg_id)
      j = @signatures[key]
      if j == nil
        @signatures[key] = i
      elsif root(i) != root(j)
        proof = @k.mk_comb(path(fn_id, @functions[j] - 1), path(arg_id, @arguments[j]))
        merge(i, j, proof)

  # Follow only the proof path, so unrelated hypotheses and oracle tags
  # from other members of the class do not enter the resulting theorem.
  -> path(a, b)
    if a == b
      return @k.refl(@terms[a])
    # The queue doubles as a list of visited nodes to reset. The edge
    # references already belong to this closure and are read only if marked.
    @queue.each -> (v)
      @previous[v] = 0
    @queue.clear
    @queue.push(a)
    @previous[a] = a + 1
    i = 0
    while i < @queue.size && @previous[b] == 0
      src = @queue[i]
      @edges[src].each -> (edge)
        dst = edge[0]
        if @previous[dst] == 0
          @previous[dst] = src + 1
          @via[dst] = edge
          @queue.push(dst)
      i += 1
    proof = nil
    while b != a
      edge = @via[b]
      th = edge[2] ? @k.sym(edge[1]) : edge[1]
      proof = proof == nil ? th : @k.trans(th, proof)
      b = @previous[b] - 1
    proof

  # Finish all pending merges before a caller indexes by class id.
  -> prepare(depth)
    @initialized = true
    n = @terms.size
    i = 0
    while i < n
      track(i, depth)
      i += 1
    saturate

  -> prove(left, right, depth)
    a = node(left)
    b = node(right)
    if a == nil || b == nil
      return nil
    if root(a) != root(b)
      if !@initialized
        prepare(depth)
      else
        track(a, depth)
        track(b, depth)
        saturate
    root(a) == root(b) ? path(a, b) : nil

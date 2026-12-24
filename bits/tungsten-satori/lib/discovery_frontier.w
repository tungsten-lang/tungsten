# Unit-time proof reductions. A goal has alternative routes (OR), but
# every child on the chosen route must be proved (AND). All arrivals
# at one depth are processed before the next. This is a bounded search,
# with tactic probes and recursive cuts charged separately.
+ DiscoveryLabel
  ro :goal, :depth, :unfolds, :waiting, :routes
  rw :proof

  -> new(@goal, @depth, @unfolds)
    @waiting = []
    @routes = []
    @proof = nil

+ DiscoveryRoute
  ro :parent, :step, :children
  rw :active

  -> new(@parent, @step)
    @children = u32[0]
    @active = true

+ DiscoveryFrontier
  ro :reused

  -> new(@search)
    @labels = []
    @index = {}
    @reused = 0

  # Index only within one declaration. A hash hit must agree on the
  # entire context, including binder names needed by replay. Remaining
  # depth and unfolding allowance are part of the state, too.
  -> label(goal, depth, unfolds)
    bucket = @index[goal.concl.h]
    if bucket == nil
      bucket = []
      @index[goal.concl.h] = bucket
    bucket.each -> (id)
      known = @labels[id]
      if known.depth == depth && known.unfolds == unfolds && @search.same_goal?(known.goal, goal)
        @reused += 1
        return id
    id = @labels.size
    bucket.push(id)
    @labels.push(DiscoveryLabel.new(goal, depth, unfolds))
    id

  # Store edges by index to avoid ownership cycles. A repeated child
  # needs one search and one notification, but one proof per occurrence
  # in the ordinary tactic script.
  -> connect(id, branch)
    parent = @labels[id]
    edge = DiscoveryRoute.new(id, branch[0])
    parent.routes.push(edge)
    children = edge.children
    branch[1].each -> (goal)
      sub = label(goal, parent.depth + 1, parent.unfolds + (branch[2] ? 1 : 0))
      if !children.include?(sub)
        @labels[sub].waiting.push(edge)
      children.push(sub)

  # One failed child eliminates this route. Propagate failure upwards
  # only after every alternative fails. Release work below the route
  # only when its last live subscriber disappears.
  -> discard(edge)
    if !edge.active
      return
    edge.active = false
    parent = @labels[edge.parent]
    if parent.proof == nil && !parent.routes.any?(-> (r) r.active)
      parent.waiting.each -> (r) discard(r)
    edge.children.each -> (sub)
      child = @labels[sub]
      if child.proof == nil && !child.waiting.any?(-> (r) r.active)
        child.routes.each -> (r) discard(r)

  -> settle(id, proof)
    node = @labels[id]
    node.proof = proof
    node.routes.each -> (r) discard(r)
    node.waiting.each -> (edge)
      if !edge.active
        next
      size = 1
      ready = true
      edge.children.each -> (sub)
        script = @labels[sub].proof
        if script == nil
          ready = false
          break
        size += script.size
      if size > 512
        discard(edge)
      elsif ready
        joined = [edge.step]
        edge.children.each -> (sub)
          @labels[sub].proof.each -> (step) joined.push(step)
        settle(edge.parent, joined)

  -> solve(goal)
    label(goal, 0, 0)
    i = 0
    while i < @labels.size && @labels[0].proof == nil
      node = @labels[i]
      # By this wave all possible parents have registered their edges.
      if i > 0 && !node.waiting.any?(-> (r) r.active)
        i += 1
        next
      branches = []
      proof = @search.expand(node.goal, node.unfolds, branches)
      if proof != nil
        settle(i, proof)
      elsif branches.empty?() || node.depth >= 11
        node.waiting.each -> (r) discard(r)
      else
        branches.each -> (branch) connect(i, branch)
      i += 1
    @labels[0].proof

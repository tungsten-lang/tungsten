# Weighted DETOUR for an AND/OR proof graph. At a goal, the next
# possible completion is the least of its route costs. Each route pays
# for its tactic and every required child, including repeated uses.
# Costs are lower bounds until the tactic and all children have proofs.
+ DiscoveryLabel
  ro :goal, :depth, :unfolds, :waiting, :routes
  rw :dirty, :opened, :bound, :best, :proof

  -> new(@goal, @depth, @unfolds)
    @waiting = u32[0]
    @routes = []
    @dirty = false
    @opened = false
    @bound = 1
    @best = nil
    @proof = nil

+ DiscoveryRoute
  ro :step, :weight, :children
  rw :script, :failed

  -> new(@step, @weight)
    if @weight < 1
      raise "discovery costs must be positive"
    @children = u32[0]
    @script = nil
    @failed = false

+ DiscoveryFrontier
  ro :reused, :cost, :probes

  -> new(@search)
    @labels = []
    @index = {}
    @reused = 0
    @probes = 0
    @cost = nil

  # Arrival costs belong to routes, not goals. Share the remaining
  # search only with exactly the same context and structural allowances.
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

  # One probe can change several competing arrival times. Invalidate
  # only the ancestors, at most once per label per event.
  -> invalidate(id)
    node = @labels[id]
    if !node.dirty && node.proof == nil
      node.dirty = true
      node.waiting.each -> (parent) invalidate(parent)

  -> advance(id, edge)
    node = @labels[id]
    @probes += 1
    result = @search.try_step(node.goal, edge.step)
    # Opening a binder or splitting a conjunction strictly reduces the
    # formula. A wide certificate still pays for each probe. Keep the
    # depth limit on applications and rewrites which can grow the goal.
    structural = edge.step == "constructor" || edge.step == "intro _"
    if result == nil || (node.depth >= 11 && !structural && !result[1].empty?())
      edge.failed = true
    else
      edge.script = result[0]
      unfolds = node.unfolds + (edge.step.starts_with?("unfold ") ? 1 : 0)
      result[1].each -> (goal)
        sub = label(goal, node.depth+1, unfolds)
        if !@labels[sub].waiting.include?(id)
          @labels[sub].waiting.push(id)
        edge.children.push(sub)
    invalidate(id)

  # Each label owns a small priority queue of tactic offers. Scan the
  # bounded list on a change, keeping insertion order on equal costs.
  # Prefer an already finished proof at a tie. An unprobed offer costs
  # at least its own weight, so all event times are nondecreasing.
  -> refresh(id)
    node = @labels[id]
    if !node.dirty
      return
    node.dirty = false
    node.bound = nil
    node.best = nil
    finished = false
    node.routes.each -> (edge)
      if edge.failed
        next
      total = edge.weight
      ready = edge.script != nil
      size = ready ? edge.script.size : 0
      edge.children.each -> (sub)
        refresh(sub)
        child = @labels[sub]
        if child.bound == nil
          edge.failed = true
          break
        total += child.bound
        if child.proof == nil
          ready = false
        else
          size += child.proof.size
      if edge.failed || size > 512
        next
      if node.bound == nil || total < node.bound || (total == node.bound && ready && !finished)
        node.best = edge
        node.bound = total
        finished = ready
    if finished
      # Shared labels are searched once. The replay file still needs
      # one complete script for each occurrence of the obligation.
      steps = node.best.script.dup
      node.best.children.each -> (sub)
        @labels[sub].proof.each -> (step) steps.push(step)
      node.proof = steps

  # Follow the earliest unfinished route. If a parent fails, work
  # below it becomes unreachable unless another route needs that label.
  -> launch(id)
    node = @labels[id]
    if !node.opened
      node.opened = true
      @search.offers(node.goal, node.unfolds).each -> (offer)
        node.routes.push(DiscoveryRoute.new(offer[0], offer[1]))
      invalidate(id)
      return
    edge = node.best
    if edge.script == nil
      advance(id, edge)
      return
    pending = nil
    edge.children.each -> (sub)
      child = @labels[sub]
      if child.proof == nil && (pending == nil || child.bound < @labels[pending].bound)
        pending = sub
    launch(pending)

  -> solve(goal)
    label(goal, 0, 0)
    root = @labels[0]
    while root.bound != nil && root.proof == nil
      launch(0)
      refresh(0)
    @cost = root.bound
    root.proof

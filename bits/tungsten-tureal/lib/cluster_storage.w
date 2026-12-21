in Tureal

# One aligned root, exact blocks for large pages, and an interchangeable
# pool for the rest. Any legal resident set fits without moving a live
# page. Try every distinct stride. The cost of splitting off a page is
# its exact size. The benefit is the smaller stride in every pool slot.
+ ClusterStorage
  ro :bytes, :capacity, :dedicated, :stride

  -> new(tree,capacity,limit)
    raise "Invalid mesh buffer limit" if type(limit) != "Int" || limit < 0
    @root = tree.count
    @root_size = (tree.bytes(@root)+35) / 36
    @sizes = {}
    (@root-1).times ->(i)
      size = (tree.bytes(i+1)+35) / 36
      @sizes[size] = (@sizes[size] || 0)+1
    @strides = @sizes.keys.sort.reverse
    ceiling = limit == 0 ? 2147483647 : [limit,2147483647].min
    raise "Mesh buffer cannot hold root" if 36*@root_size > ceiling
    lo = 1
    hi = [capacity,@root].min
    while lo < hi
      mid = (lo+hi+1) / 2
      if required(mid) <= ceiling
        lo = mid
      else
        hi = mid-1
    @capacity = lo == 2 ? 1 : lo
    @bytes = required(@capacity)
    @stride = @best*36
    @blocks = i32[@root+1]
    @base = [0]
    @offsets = []
    @free = []
    @dedicated = 0
    at = 36*@root_size
    if @capacity > 1
      (@root-1).times ->(i)
        size = 36*((tree.bytes(i+1)+35) / 36)
        if size > @stride
          @dedicated += 1
          @blocks[i+1] = @dedicated
          @base.push(at)
          at += size
    @pool_start = at
    [@capacity-1,@root-1-@dedicated].min.times ->(i)
      @free.push(at)
      at += @stride
    raise "Invalid mesh buffer layout" if at != @bytes

  -> required(n)
    @best = 0
    return 36*@root_size if n == 1
    exact = @root_size
    left = @root-1
    min = nil
    @strides.each ->(stride)
      cost = exact+stride*[left,n-1].min
      if min == nil || cost < min
        min = cost
        @best = stride
      exact += stride*@sizes[stride]
      left -= @sizes[stride]
    # Give the smallest pages their own blocks too when that requires
    # no extra bytes. Their contents then survive logical eviction.
    if exact <= min
      min = exact
      @best = 0
    36*min

  # Positive numbers are stable for the lifetime of this mesh. The
  # pinned root never needs to be restored.
  -> backing(id)
    @blocks[id]

  # Inspect the destination without consuming it. A cancelled read or a
  # rejected payload leaves both the free list and the live slot intact.
  -> destination(id,idx)
    return 0 if id == @root
    block = @blocks[id]
    return @base[block] if block > 0
    return @offsets[idx] if idx < @offsets.size && @offsets[idx] >= @pool_start
    raise "No free cluster block" if @free.size == 0
    @free.last

  -> commit(id,idx)
    target = destination(id,idx)
    if idx < @offsets.size
      old = @offsets[idx]
      return if old == target
      @free.push(old) if old >= @pool_start
      @offsets[idx] = target
    else
      @offsets.push(target)
    @free.pop if target >= @pool_start

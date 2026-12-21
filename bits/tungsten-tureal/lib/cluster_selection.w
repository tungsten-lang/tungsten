use page_priority
in Tureal

# Append children in sibling pairs. Mark every requested ancestor, even
# outside the camera, to keep a complete cut for shadows and mirrors.
# Status is 0 absent, 1 wanted or 2 wanted with a requested refinement.
-> tu_cluster_select(links,bounds,order,status,ids,scores,previous,root,limit,threshold,model,models,view,splits,minimum,errors) (i32[] f64[] i64[] u8[] i64[] f64[] i64 i64 i64 f64 f64[] i64 f64[] i32[] f64[] f64[]) i64
  ex = view[0]
  ey = view[1]
  ez = view[2]
  fx = view[3]
  fy = view[4]
  fz = view[5]
  rx = view[6]
  rz = view[7]
  h = view[8]
  w = view[9]
  t = view[10]
  wide = view[11]
  tall = view[12]
  pixels = view[13]
  stride = models / 6
  minimum[0] = threshold
  i = 0 ## i64
  while i < previous
    status[order[i]] = 0
    i += 1
  order[0] = root
  count = 1 ## i64
  n = 0 ## i64
  i = 0
  while i < count
    id = order[i]
    status[id] = 1
    if count+2 <= limit && links[2*id] != 0
      k = 5*id
      sample = i*stride
      best_score = threshold
      m = 0 ## i64
      while m < models
        score = ~0.0
        scale = model[m+3]
        cosine = model[m+4]
        sine = model[m+5]
        dx = model[m]+scale*(cosine*bounds[k]+sine*bounds[k+2])-ex
        dy = model[m+1]+scale*bounds[k+1]-ey
        dz = model[m+2]+scale*(cosine*bounds[k+2]-sine*bounds[k])-ez
        r = bounds[k+3]*scale
        depth = dx*fx+dy*fy+dz*fz
        side = dx*rx+dz*rz
        up = dy*h-fy*(dx*rz-dz*rx)
        if depth+r > 0 && side.abs <= depth*w+r*wide && up.abs <= depth*t+r*tall
          near = depth-r*~0.8
          near = ~0.01 if near < ~0.01
          score = bounds[k+4]*scale*pixels / near
          best_score = score if score > best_score
        if stride > 1
          errors[sample] = score
          sample += 1
        m += 6
      n = tu_cluster_push(ids,scores,n,i,best_score) if best_score > threshold
    i += 1
    if i == count && n > 0 && count+2 <= limit
      # Projected errors need not be monotone down a tree. Record the
      # weakest accepted split so every split retains at least one owner.
      minimum[0] = scores[0] if count == 1 || scores[0] < minimum[0]
      best = tu_cluster_pop(ids,scores,n)
      n -= 1
      # Store offsets into the bounded request order. Score storage
      # scales with the working set, independent of the source mesh size.
      splits[count / 2] = best
      best = order[best]
      status[best] = 2
      order[count] = links[2*best]
      order[count+1] = links[2*best+1]
      count += 2
  count

# A local cut may coarsen the shared request tree, never expand it.
# Walk accepted splits backwards to keep the ancestors of every needed
# child, even when a parent's score was lower. Scratch is reused serially.
-> tu_cluster_local(order,count,splits,needs,errors,stride,index,floor) (i64[] i64 i32[] u8[] f64[] i64 i64 f64) i64
  i = 0 ## i64
  while i < count
    needs[order[i]] = 0
    i += 1
  i = count / 2
  while i > 0
    i -= 1
    pos = splits[i]
    id = order[pos]
    left = order[2*i+1]
    right = order[2*i+2]
    if needs[left] == 2 || needs[right] == 2 || errors[pos*stride+index] > 0 && errors[pos*stride+index] >= floor
      needs[id] = 2
  count

+ ClusterSelection
  ro :order, :status, :count, :links, :info, :active

  -> new(tree,capacity)
    @model = f64[6]
    @view = f64[14]
    @capacity = capacity
    @root = tree.count
    @count = 0
    @status = u8[@root+1]
    @links = i32[2*(@root+1)]
    @info = i64[2*(@root+1)]
    @bounds = f64[5*(@root+1)]
    @order = i64[capacity]
    @splits = i32[capacity / 2+1]
    @minimum = f64[1]
    @needs = nil
    @errors = f64[1]
    @active = 1
    @ids = i64[capacity]
    @scores = f64[capacity]
    @root.times ->(i)
      id = i+1
      p = tree.nodes[id]
      @info[2*id] = p[3]
      @info[2*id+1] = p[8]
      if p[0] != 0
        @links[2*id] = p[0]
        @links[2*id+1] = p[1]
        @bounds[5*id] = p[5][0]
        @bounds[5*id+1] = p[5][1]
        @bounds[5*id+2] = p[5][2]
        @bounds[5*id+3] = p[6]
        @bounds[5*id+4] = p[7]

  -> select(eye,width,height,threshold,x,y,z,scale,yaw,limit,copies = nil)
    raise "Invalid selection budget" if limit < 1 || limit > @capacity
    dx = eye.tx-eye.x
    dy = eye.ty-eye.y
    dz = eye.tz-eye.z
    d = Math.hypot(dx,dz)
    len = Math.hypot(d,dy)
    t = Math.tan(eye.fov*~0.00872664626)
    w = t*width / height
    if copies != nil && 6*(copies.size+1) > @model.size
      @model = f64[6*(copies.size+1)]
    @model[0] = x
    @model[1] = y
    @model[2] = z
    @model[3] = scale
    @model[4] = Math.cos(yaw)
    @model[5] = Math.sin(yaw)
    m = 6
    if copies != nil
      copies.each ->(node)
        next if !node.visible
        raise "Invalid mesh placement" if !(node.scale > 0)
        @model[m] = node.x
        @model[m+1] = node.y
        @model[m+2] = node.z
        @model[m+3] = node.scale
        @model[m+4] = Math.cos(node.yaw)
        @model[m+5] = Math.sin(node.yaw)
        m += 6
    @view[0] = eye.x
    @view[1] = eye.y
    @view[2] = eye.z
    @view[3] = dx / len
    @view[4] = dy / len
    @view[5] = dz / len
    @view[6] = -dz / d
    @view[7] = dx / d
    @view[8] = d / len
    @view[9] = w
    @view[10] = t
    @view[11] = Math.hypot(1,w)
    @view[12] = Math.hypot(1,t)
    @view[13] = height / (2*t)
    @threshold = threshold
    @active = m / 6
    if @active > 1 && limit*@active > @errors.size
      @errors = f64[limit*@active]
    @count = tu_cluster_select(@links,@bounds,@order,@status,@ids,@scores,@count,@root,limit,threshold,@model,m,@view,@splits,@minimum,@errors)

  -> local(index,guard = ~1.0)
    raise "Unknown mesh placement" if index < 0 || index >= @active
    return @status if @active == 1
    @needs = u8[@root+1] if @needs == nil
    # A quality margin can keep more already resident detail on a
    # smaller copy. It never expands the request queue.
    cutoff = @minimum[0] / guard
    cutoff = @threshold if cutoff < @threshold
    tu_cluster_local(@order,@count,@splits,@needs,@errors,@active,index,cutoff)
    @needs

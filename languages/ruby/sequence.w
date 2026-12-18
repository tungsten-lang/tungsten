# Numeric#step and Range#step use the same sequence for block iteration,
# enumeration and indexing. Compute each float from the original start so
# rounding errors do not accumulate on long progressions.
-> rb_step_number?(n)
  n.is_a?(Integer) || n.is_a?(Float) || n.is_a?(RbRational)

+ RbProgression
  ro :start, :limit, :stride, :exclude, :description

  -> new(@start, @limit, @stride, @exclude, @description)
    @floats = @start.is_a?(Float) || @limit.is_a?(Float) || @stride.is_a?(Float)

  -> fields
    [@start, @limit, @stride, @exclude]

  -> length
    if @start == nil
      raise RbSignal.new(:raise, nil, 0, RbException.new("TypeError", "can't iterate from NilClass"))
    inf = ~1.0 / ~0.0
    if @limit == nil
      return @stride.is_a?(Float) && @stride.abs == inf ? 1 : inf
    if @floats
      a = rb_to_f(@start)
      b = rb_to_f(@limit)
      delta = rb_to_f(@stride)
      return 0 if delta > ~0.0 ? a > b : a < b
      return 1 if delta.abs == inf
      steps = (b - a) / delta
      return 0 if steps != steps
      return inf if steps == inf
      if @exclude
        # The rounded final value can fall just inside the open endpoint.
        k = steps.floor
        last_value = a + k * delta
        inside = delta > ~0.0 ? last_value < b : last_value > b
        return inside ? k + 1 : k
      err = (a.abs + b.abs + (b - a).abs) / delta.abs * ~2.220446049250313e-16
      return (steps + (err > ~0.5 ? ~0.5 : err)).floor + 1
    distance = rb_num_sub(@limit, @start)
    if distance.is_a?(RbRational) || @stride.is_a?(RbRational)
      ratio = rb_num_div(distance, @stride)
      return 0 if ratio.num < 0
      return @exclude ? (ratio.num + ratio.den - 1) / ratio.den : ratio.num / ratio.den + 1
    return 0 if @stride < 0 ? distance > 0 : distance < 0
    span = distance < 0 ? -distance : distance
    width = @stride < 0 ? -@stride : @stride
    @exclude ? (span + width - 1) / width : span / width + 1

  -> at(i)
    if @floats
      x = rb_to_f(@start)
      return x if i == 0
      delta = rb_to_f(@stride)
      value = x + delta * i
      if @limit != nil && !@exclude
        bound = rb_to_f(@limit)
        return bound if delta > ~0.0 ? value > bound : value < bound
      return value
    rb_num_add(@start, rb_num_mul(i, @stride))

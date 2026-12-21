in Tureal

# A repeatable horizontal scatter pattern for a square cell centered at
# (x,z). Anchors, scale and angle depend only on cell, seed and ordinal.
# Adding density leaves the existing points and their poses unchanged.
+ Scatter
  -> .cell(x,z,count,seed = 0)
    raise "Expected up to 16 placements" if type(count) != "Int" || count < 0 || count > 16
    state = ((x*73856093) ^ (z*19349663) ^ (seed*83492791))%2147483646
    state += 2147483646 if state < 0
    state += 1
    # Partial Fisher-Yates shuffle of a 4x4 grid. Jitter remains inside
    # each slot, leaving at least 0.10 units between adjacent anchors.
    slots = (0..15).to_a
    points = []
    count.times ->(i)
      state = state*48271 % 2147483647
      j = i+state%(16-i)
      slot = slots[j]
      slots[j] = slots[i]
      state = state*48271 % 2147483647
      dx = slot%4*~0.25-~0.45+state%1001*~0.00015
      state = state*48271 % 2147483647
      dz = slot / 4*~0.25-~0.45+state%1001*~0.00015
      state = state*48271 % 2147483647
      scale = ~0.72+state%1001*~0.00054
      state = state*48271 % 2147483647
      angle = state%6283*~0.001
      points.push([x+dx,z+dz,scale,angle])
    points

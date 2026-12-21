in Tureal

# Shared geometric tests for cluster boundaries and imported mesh levels.
+ EdgeReducer
  -> distance(a,b)
    u = @vertices[a]
    v = @vertices[b]
    x = u[0]-v[0]
    y = u[1]-v[1]
    z = u[2]-v[2]
    x*x+y*y+z*z

  # Only collapse interior edges with a disk neighborhood. Opposite
  # vertices must be the only common neighbors. Reject a move that
  # flips or nearly flattens any of the surviving incident triangles.
  -> legal(a,b,rings)
    adjacent = {}
    shared = 0
    remaining = 0
    p = @vertices[a]
    q = @vertices[b]
    rings[a].each ->(f)
      i = f[0] == a ? 0 : (f[1] == a ? 1 : 2)
      j = f[(i+1)%3]
      k = f[(i+2)%3]
      adjacent[j] = true
      adjacent[k] = true
      if j == b || k == b
        shared += 1
      else
        u = @vertices[j]
        v = @vertices[k]
        dx = v[0]-u[0]
        dy = v[1]-u[1]
        dz = v[2]-u[2]
        x = dy*(p[2]-u[2])-dz*(p[1]-u[1])
        y = dz*(p[0]-u[0])-dx*(p[2]-u[2])
        z = dx*(p[1]-u[1])-dy*(p[0]-u[0])
        r = dy*(q[2]-u[2])-dz*(q[1]-u[1])
        s = dz*(q[0]-u[0])-dx*(q[2]-u[2])
        t = dx*(q[1]-u[1])-dy*(q[0]-u[0])
        dot = x*r+y*s+z*t
        area = x*x+y*y+z*z
        return false if dot <= area*~0.08 || dot*dot < ~0.36*area*(r*r+s*s+t*t)
        return false if @protect_uv && !valid_uv(p,q,u,v)
        remaining += 1
    return false if shared != 2 || remaining == 0
    common = 0
    rings[b].each ->(f)
      i = 0
      while i < 3
        id = f[i]
        if id != b && adjacent[id]
          common += 1
          adjacent[id] = false
        i += 1
    common == 2 && (remaining > 1 || rings[b].size > 3)

  # For a textured triangle the contraction must preserve the orientation
  # of its UVs as well as the direction of its geometric normal. A palette
  # swatch or missing UVs may give a whole patch constant coordinates.
  -> valid_uv(p,q,u,v)
    du = v[6]-u[6]
    dv = v[7]-u[7]
    old = du*(p[7]-u[7])-dv*(p[6]-u[6])
    after = du*(q[7]-u[7])-dv*(q[6]-u[6])
    return after == 0 if old == 0
    old*after > 0 && after.abs > old.abs*~0.05

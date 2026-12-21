in Tureal

# Rows of an affine matrix with the last row [0,0,0,1] implicit.
# Use column vectors and glTF's quaternion component order (x,y,z,w).
+ Affine
  -> .identity
    [~1.0,0,0,0, 0,~1.0,0,0, 0,0,~1.0,0]

  -> .point(m,x,y,z)
    [m[0]*x+m[1]*y+m[2]*z+m[3],
      m[4]*x+m[5]*y+m[6]*z+m[7],
      m[8]*x+m[9]*y+m[10]*z+m[11]]

  -> .compose(a,b)
    c = []
    i = 0
    while i < 12
      x = a[i]
      y = a[i+1]
      z = a[i+2]
      c.push(x*b[0]+y*b[4]+z*b[8])
      c.push(x*b[1]+y*b[5]+z*b[9])
      c.push(x*b[2]+y*b[6]+z*b[10])
      c.push(x*b[3]+y*b[7]+z*b[11]+a[i+3])
      i += 4
    c

  -> .inverse(m)
    a = m[0]
    b = m[1]
    c = m[2]
    d = m[4]
    e = m[5]
    f = m[6]
    g = m[8]
    h = m[9]
    i = m[10]
    det = a*(e*i-f*h)-b*(d*i-f*g)+c*(d*h-e*g)
    raise "Singular joint transform" if det.abs < ~0.000000000000001
    r = ~1.0 / det
    out = [(e*i-f*h)*r,(c*h-b*i)*r,(b*f-c*e)*r,0,
      (f*g-d*i)*r,(a*i-c*g)*r,(c*d-a*f)*r,0,
      (d*h-e*g)*r,(b*g-a*h)*r,(a*e-b*d)*r,0]
    pos = Affine.point(out,-m[3],-m[7],-m[11])
    out[3] = pos[0]
    out[7] = pos[1]
    out[11] = pos[2]
    out

  -> .normalize(q)
    n = Math.sqrt(q[0]*q[0]+q[1]*q[1]+q[2]*q[2]+q[3]*q[3])
    raise "Zero rotation" if n < ~0.00000001
    [q[0] / n,q[1] / n,q[2] / n,q[3] / n]

  # Yaw around up, pitch around right, then roll about the local Z axis.
  -> .angles(pitch,yaw,roll)
    a = Math.sin(pitch*~0.5)
    b = Math.sin(yaw*~0.5)
    c = Math.sin(roll*~0.5)
    u = Math.cos(pitch*~0.5)
    v = Math.cos(yaw*~0.5)
    w = Math.cos(roll*~0.5)
    [a*v*w+u*b*c,u*b*w-a*v*c,u*v*c-a*b*w,u*v*w+a*b*c]

  -> .product(a,b)
    x = b[0]
    y = b[1]
    z = b[2]
    w = b[3]
    [a[3]*x+a[0]*w+a[1]*z-a[2]*y,a[3]*y-a[0]*z+a[1]*w+a[2]*x,
      a[3]*z+a[0]*y-a[1]*x+a[2]*w,a[3]*w-a[0]*x-a[1]*y-a[2]*z]

  -> .mix(a,b,t)
    if a.size == 3
      return [a[0]+t*(b[0]-a[0]),a[1]+t*(b[1]-a[1]),a[2]+t*(b[2]-a[2])]
    dot = a[0]*b[0]+a[1]*b[1]+a[2]*b[2]+a[3]*b[3]
    x = ~1.0-t
    y = t
    if dot.abs < ~0.9995
      angle = Math.acos(dot.abs)
      scale = ~1.0 / Math.sin(angle)
      x = Math.sin(x*angle)*scale
      y = Math.sin(y*angle)*scale
    y = -y if dot < 0
    Affine.normalize([a[0]*x+b[0]*y,a[1]*x+b[1]*y,a[2]*x+b[2]*y,a[3]*x+b[3]*y])

  -> .trs(p,q,s)
    x = q[0]
    y = q[1]
    z = q[2]
    w = q[3]
    [(1-2*(y*y+z*z))*s[0],2*(x*y-z*w)*s[1],2*(x*z+y*w)*s[2],p[0],
      2*(x*y+z*w)*s[0],(1-2*(x*x+z*z))*s[1],2*(y*z-x*w)*s[2],p[1],
      2*(x*z-y*w)*s[0],2*(y*z+x*w)*s[1],(1-2*(x*x+y*y))*s[2],p[2]]

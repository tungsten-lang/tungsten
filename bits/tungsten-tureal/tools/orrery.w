use ../lib/cluster_cook
GC.enable

# A closed, fluted orbit winding three times around the meridian and
# five times through the poles. Duplicate the two UV seams for texturing.
+ Armillary
  -> center(t)
    r = ~1.24+~0.39*Math.cos(5*t)
    [r*Math.cos(3*t),r*Math.sin(3*t),~0.61*Math.sin(5*t)]

  -> cross(a,b)
    [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]

  -> unit(a)
    len = Math.sqrt(a[0]*a[0]+a[1]*a[1]+a[2]*a[2])
    a.map ->(x) x / len

  -> point(t,a)
    p = center(t)
    q = center(t+~0.0001)
    w = unit([q[0]-p[0],q[1]-p[1],q[2]-p[2]])
    h = unit(cross(w,[0,0,1]))
    v = cross(w,h)
    r = ~0.118+~0.013*Math.sin(115*t)+~0.008*Math.sin(10*a+75*t)
    3.times ->(i) p[i] += r*(Math.cos(a)*h[i]+Math.sin(a)*v[i])
    p

  -> delta(a,b)
    [a[0]-b[0],a[1]-b[1],a[2]-b[2]]

  -> cook(path,n,m)
    verts = []
    tris = []
    tau = ~6.283185307179586
    (n+1).times ->(i)
      t = tau*(i%n) / n
      (m+1).times ->(j)
        a = tau*(j%m) / m
        p = point(t,a)
        u = delta(point(t+~0.0001,a),p)
        v = delta(point(t,a+~0.0001),p)
        normal = unit(cross(v,u))
        verts.push(p+normal+[i.to_f / n,j.to_f / m,0xf6be6fff])
        if i < n && j < m
          k = i*(m+1)+j
          tris.push([k,k+1,k+m+1])
          tris.push([k+1,k+m+2,k+m+1])
    cook = Tureal:ClusterCook.new(verts,tris,512)
    cook.write(path)
    << "[cook.triangles] triangles in [cook.count] clusters, [cook.root_triangles] at root"

args = argv()
Armillary.new.cook(args[0],args.size > 1 ? args[1].to_i : 1024,args.size > 2 ? args[2].to_i : 96)

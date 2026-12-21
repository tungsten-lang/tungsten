# Generate Tidelight's cutter as a single, palette-textured Wavefront mesh.
# Coordinates are in metres, Y up, bow along +Z. Palette swatches run from
# dark oak to honey, canvas and vermilion in assets/models/cutter.png.
+ Cutter
  -> new(@subdivisions = 0,@flagship = false)
    @vertices = {}
    @normals = {}
    @faces = []

  -> xyz(v)
    words = []
    v.each ->(c)
      n = (c*~100000.0).round
      digits = (n.abs % 100000 + 100000).to_s.slice(1,5)
      words.push((n < 0 ? "-" : "") + (n.abs / 100000).to_s + "." + digits)
    words.join(" ")

  -> index(table,v)
    key = xyz(v)
    table[key] = table.size + 1 if !table.has_key?(key)
    table[key]

  -> diff(a,b)
    [a[0]-b[0],a[1]-b[1],a[2]-b[2]]

  -> cross(a,b)
    [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]

  -> unit(v,length = ~1.0)
    scale = length / Math.sqrt(v[0]*v[0]+v[1]*v[1]+v[2]*v[2])
    [v[0]*scale,v[1]*scale,v[2]*scale]

  -> add(a,b,k = 1)
    [a[0]+k*b[0],a[1]+k*b[1],a[2]+k*b[2]]

  -> face(a,b,c,color)
    n = index(@normals,unit(cross(diff(b,a),diff(c,a))))
    triangle(a,b,c,color,n,@subdivisions)

  # Split the planar faces for the layout benchmark. All four children
  # inherit the parent swatch and normal, preserving the authored shape.
  -> triangle(a,b,c,color,n,depth)
    if depth > 0
      ab = add(a,diff(b,a),~0.5)
      bc = add(b,diff(c,b),~0.5)
      ca = add(c,diff(a,c),~0.5)
      triangle(a,ab,ca,color,n,depth-1)
      triangle(ab,b,bc,color,n,depth-1)
      triangle(ca,bc,c,color,n,depth-1)
      triangle(ab,bc,ca,color,n,depth-1)
      return
    fields = ["f"]
    [a,b,c].each ->(p)
      fields.push("[index(@vertices,p)]/[color]/[n]")
    @faces.push(fields.join(" "))

  -> panel(a,b,c,d,color)
    face(a,b,c,color)
    face(c,d,a,color)

  -> spar(a,b,r,color)
    axis = diff(b,a)
    ref = axis[1].abs > axis[0].abs ? [1,0,0] : [0,1,0]
    x = unit(cross(ref,axis),r)
    z = unit(cross(axis,x),r)
    corners = [x,z,unit(x,-r),unit(z,-r)]
    4.times ->(j)
      u = corners[j]
      v = corners[(j+1)%4]
      panel(add(a,u),add(a,v),add(b,v),add(b,u),color)

  -> hull
    plan = [[-~0.24,-~0.88],[-~0.35,-~0.54],[-~0.37,~0.10],[-~0.27,~0.58],[-~0.12,~0.91],[0,~1.07],[~0.12,~0.91],[~0.27,~0.58],[~0.37,~0.10],[~0.35,-~0.54],[~0.24,-~0.88]]
    prev = []
    # Waterline paint, oak freeboard, ivory boot stripe and raised rail.
    [[~0.52,-~0.28,1],[~0.86,-~0.14,4],[~0.98,-~0.046,1],[~1.0,-~0.014,3],[~1.01,~0.045,1],[~0.93,~0.045,2],[~0.93,~0.01,1]].each ->(band)
      ring = []
      plan.each ->(p)
        sheer = p[1]*p[1]*~0.086
        ring.push([p[0]*band[0],band[1]+sheer,p[1]*(~0.71+~0.29*band[0])])
      ring.size.times ->(j)
        k = (j+1)%ring.size
        if prev.size == 0
          face([0,-~0.28,0],ring[k],ring[j],1)
        else
          panel(prev[j],prev[k],ring[k],ring[j],band[2])
      prev = ring
    prev.size.times ->(j) face([0,0,0],prev[j],prev[(j+1)%prev.size],2)
    # Cabin, hatch and bench seats.
    [-~0.24,-~0.36,-~0.48].each ->(z)
      spar([-~0.17,~0.07,z],[~0.17,~0.07,z],~0.092,1)
      spar([-~0.18,~0.154,z],[~0.18,~0.154,z],~0.075,3)
    [-~0.67,~0.32,~0.57].each ->(z)
      spar([-~0.24,~0.089,z],[~0.24,~0.089,z],~0.052,2)

  -> cloth(foot,head,tack,stripe)
    lower = []
    steps = @flagship ? 6 : 1
    width = 4*steps
    (8*steps).times ->(j)
      t = j / (8*steps).to_f
      row = []
      (width+1).times ->(i)
        u = i / width.to_f
        p = add(foot,diff(tack,foot),u)
        p = add(p,diff(head,p),t)
        # Belly between the luff and leech, fading toward the head.
        p[0] += ~0.175 * Math.sin(u*~3.14159265) * (1 - t)
        if @flagship
          p[0] += ~0.009*Math.sin(u*~25.13274)*Math.sin(t*~3.14159265)
        row.push(p)
      if j > 0
        color = (j-1) / steps == stripe-1 ? 4 : 3
        width.times ->(i)
          panel(lower[i],lower[i+1],row[i+1],row[i],color)
          panel(row[i],row[i+1],lower[i+1],lower[i],color)
      lower = row
    width.times ->(i)
      face(lower[i],lower[i+1],head,3)
      face(head,lower[i+1],lower[i],3)

  # Stanchions, deck rails, port lights, rope ladders and a life ring.
  # Keep the same waterline, centre, mast and bow as the distant cutter.
  -> fittings
    [-1,1].each ->(side)
      last = nil
      [[~0.24,-~0.88],[~0.35,-~0.54],[~0.37,~0.1],[~0.27,~0.58],[~0.12,~0.91],[0,~1.07]].each ->(point)
        x = side*point[0]*~0.96
        z = point[1]
        y = ~0.04+z*z*~0.086
        cap = [x,y+~0.095,z]
        spar([x,y,z],cap,~0.011,1)
        spar(last,cap,~0.012,2) if last != nil
        last = cap
      [-~0.24,-~0.36,-~0.48].each ->(z)
        spar([side*~0.177,~0.15,z],[side*~0.185,~0.15,z],~0.044,1)
      top = [0,~1.47,0]
      foot = [side*~0.31,~0.06,-~0.30]
      spar(foot,top,~0.006,1)
      12.times ->(j)
        f = (j+1) / ~16.0
        p = add(foot,diff(top,foot),f)
        spar(p,add(p,[0,0,~0.22],1-f),~0.005,2)
    last = [~0.12,~0.24,-~0.87]
    32.times ->(j)
      a = (j+1)*~0.19634954085
      point = [~0.12*Math.cos(a),~0.24+~0.12*Math.sin(a),-~0.87]
      spar(last,point,~0.023,j%8 < 2 ? 3 : 4)
      last = point

  -> rig
    spar([0,0,0],[0,~1.93,0],~0.032,1)
    spar([0,~0.292,0],[~0.33,~0.345,-~0.96],~0.024,1)
    spar([0,~0.09,~0.64],[0,~0.226,~1.28],~0.02,2)
    spar([0,~0.226,~1.28],[0,~1.69,0],~0.009,1)
    [-~0.31,~0.31].each ->(x)
      spar([x,~0.042,-~0.08],[0,~1.47,0],~0.009,1)
    cloth([0,~0.322,-~0.035],[0,~1.697,-~0.035],[~0.3,~0.374,-~0.91],2)
    cloth([0,~0.302,~0.047],[0,~1.6,~0.041],[0,~0.25,~1.208],6)
    a = [0,~1.92,0]
    b = [0,~1.735,0]
    c = [~0.13,~1.87,-~0.57]
    face(a,b,c,4)
    face(c,b,a,4)

  -> write(path)
    hull()
    rig()
    fittings() if @flagship
    lines = ["# Tidelight   /   generated by tools/cutter.w","mtllib cutter.mtl","o Cutter"]
    @vertices.keys.each ->(v) lines.push("v " + v)
    [~0.125,~0.375,~0.625,~0.875].each ->(u) lines.push("vt [u] 0.5")
    @normals.keys.each ->(n) lines.push("vn " + n)
    lines.push("usemtl Palette")
    File.write(path,(lines + @faces).join("\n") + "\n")
    << "Wrote [@vertices.size] vertices and [@faces.size] triangles"

args = argv()
if args.size == 0
  Cutter.new.write("build/cutter.obj")
elsif args.size == 2 && args[0] == "--dense"
  Cutter.new(3).write(args[1])
elsif args.size == 2 && args[0] == "--flagship"
  Cutter.new(0,true).write(args[1])
else
  raise "Run cutter with no arguments or with --dense or --flagship and output.obj"

# Build the Crown Inlet observation balloon and its silk and brass atlas.
# Run from the bit directory. +Y is up. The front of the envelope is +Z.
use ../lib/glb_writer
use core/raster
GC.enable

# The upper 7/8 of the atlas unwraps the envelope. The bottom strip
# contains leather, wicker, rope, bronze and enamel for the carriage.
-> weave(rgb,orm,n) (i64[] i64[] i64) i64
  y = 0
  while y < n
    x = 0
    while x < n
      if y < 896
        gore = x / 64
        u = x%64
        v = (y-378) ## i64
        # Vermilion and vanilla silk with a midnight sash. The double
        # gold piping dips into a scallop in the middle of each panel.
        color = gore%2 == 0 ? 0xd24329 : 0xffe9b6
        d = u-32
        border = 102+(1024-d*d) / 32
        if v.abs < border
          color = 0x10596a
          if v.abs > border-20
            color = 0x072a40
          if v.abs > border-5 || (v.abs < border-13 && v.abs > border-18)
            color = 0xffba48
        if y < 86 || y > 772
          color = 0x0e4659
          if y < 39 || y > 855 || (y >= 72 && y < 80) || (y >= 785 && y < 797)
            color = 0xf7b74b
        if u <= 1 || u >= 62
          color = 0x9c5524
          if u == 1 || u == 62
            color = 0xffcd79
        if v.abs < 56 && (u-32).abs*3+v.abs < 40
          color = 0xffdf82
        # Four compass roses, with alternate long and short points.
        dx = (x+128)%256-128
        dy = v
        radius = dx*dx*4+dy*dy
        if radius < 11556
          color = 0xe89233
          if radius < 10201
            color = 0x081f36
          if radius < 8100 && radius > 7700
            color = 0xfed77a
          a = dx.abs*2
          b = dy.abs
          if (a-b).abs*5+a+b < 118
            color = 0xd76126
          if a*4+b < 98 || a+4*b < 98
            color = dx*dy > 0 ? 0xffc14e : 0xfff2c6
          if radius < 180
            color = 0xd43c18
        stitch = ((x / 2+y / 2)%2)*4+(y%4)
        if u == 3 || u == 60
          stitch += y%7 < 4 ? 40 : 0
        if y%96 < 2
          stitch += 13
        sheen = 256-stitch
        rgb[y*n+x] = ((((color >> 16)*sheen) >> 8) << 16) | (((((color >> 8) & 255)*sheen) >> 8) << 8) | (((color & 255)*sheen) >> 8)
        orm[y*n+x] = color == 0xffba48 || color == 0xf7b74b ? 0xff779f : 0xffc204
      else
        index = x / 128
        color = 0x633824
        if index == 1
          color = 0xd59747
        if index == 2
          color = 0xffbf4a
        if index == 3
          color = 0x163a42
        if index == 4
          color = 0xf95612
        if index == 5
          color = 0xffeca6
        if index == 6
          color = 0x382321
        rgb[y*n+x] = color
        orm[y*n+x] = index == 2 ? 0xff65cd : 0xffce00
      x += 1
    y += 1
  n

+ Aerostat
  -> new
    @points = []
    @ids = []
    @tau = ~6.283185307179586
    @low = [~9.0,~9.0,~9.0]
    @high = [-~9.0,-~9.0,-~9.0]
    envelope()
    carriage()

  -> vector(a,b)
    [a[0]-b[0],a[1]-b[1],a[2]-b[2]]

  -> cross(a,b)
    [a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]]

  -> unit(a)
    length = Math.sqrt(a[0]*a[0]+a[1]*a[1]+a[2]*a[2])
    [a[0] / length,a[1] / length,a[2] / length]

  -> vertex(p,n,u,v)
    @points.push([p[0],p[1],p[2],n[0],n[1],n[2],u,v])
    3.times ->(i)
      @low[i] = p[i] if p[i] < @low[i]
      @high[i] = p[i] if p[i] > @high[i]

  -> quad(a,b,c,d)
    [a,b,c,c,d,a].each ->(i) @ids.push(i)

  -> silk(angle,t)
    phi = ~0.016+t*~2.85
    height = Math.cos(phi)
    radius = Math.sin(phi)*(~0.895+~0.158*height)*(~1.0-~0.018*Math.cos(16*angle))
    [Math.sin(angle)*radius,~1.84+~1.056*height,Math.cos(angle)*radius]

  -> envelope
    cuts = 144
    rings = 52
    (rings+1).times ->(j)
      t = j / ~52.0
      (cuts+1).times ->(i)
        u = i / ~144.0
        angle = @tau*u
        side = vector(silk(angle+~0.0001,t),silk(angle-~0.0001,t))
        down = vector(silk(angle,t+~0.0001),silk(angle,t-~0.0001))
        vertex(silk(angle,t),unit(cross(down,side)),u,~0.003+~0.867*t)
        if i < cuts && j < rings
          k = j*(cuts+1)+i
          quad(k,k+cuts+1,k+cuts+2,k+1)

  -> ring(angle,y,r)
    [Math.sin(angle)*r,y,Math.cos(angle)*r]

  # A tapered round rod. Both caps share the palette swatch.
  -> rod(a,b,ra,rb,color,n = 8)
    axis = unit(vector(b,a))
    ref = axis[1].abs > ~0.9 ? [1,0,0] : [0,1,0]
    right = unit(cross(ref,axis))
    up = cross(axis,right)
    u = (color+~0.5) / 8
    start = @points.size
    n.times ->(i)
      angle = @tau*i / n
      dir = []
      3.times ->(k) dir.push(right[k]*Math.cos(angle)+up[k]*Math.sin(angle))
      vertex([a[0]+dir[0]*ra,a[1]+dir[1]*ra,a[2]+dir[2]*ra],dir,u,~0.94)
      vertex([b[0]+dir[0]*rb,b[1]+dir[1]*rb,b[2]+dir[2]*rb],dir,u,~0.94)
      j = start+2*i
      k = start+2*((i+1)%n)
      quad(j,k,k+1,j+1)
    # Duplicate the end vertices so the caps shade flat.
    [0,1].each ->(end_id)
      base = @points.size
      normal = end_id == 0 ? [-axis[0],-axis[1],-axis[2]] : axis
      n.times ->(i) vertex(@points[start+2*i+end_id],normal,u,~0.94)
      (n-2).times ->(i)
        @ids.push(base)
        @ids.push(base+i+2-end_id)
        @ids.push(base+i+1+end_id)

  -> collar(y,h,r0,r1,color)
    rod([0,y,0],[0,y+h,0],r0,r1,color,32)

  -> carriage
    collar(~2.88,~0.025,~0.16,~0.13,2)
    collar(~2.905,~0.046,~0.04,~0.017,6)
    collar(~0.73,~0.124,~0.187,~0.229,3)
    collar(~0.725,~0.023,~0.195,~0.197,2)
    collar(~0.83,~0.024,~0.228,~0.233,2)
    collar(~0.487,~0.069,~0.066,~0.083,6)
    collar(~0.552,~0.118,~0.062,~0.028,4)
    collar(~0.63,~0.093,~0.029,~0.004,5)
    collar(~0.004,~0.23,~0.144,~0.185,1)
    6.times ->(i)
      y = ~0.026+~0.035*i
      r = ~0.155+i*~0.006
      collar(y,~0.01,r,r,0)
    collar(~0.229,~0.037,~0.198,~0.201,6)
    collar(~0.0,~0.024,~0.157,~0.157,6)
    8.times ->(i)
      angle = @tau*i / 8
      rod(ring(angle,~0.025,~0.146),ring(angle,~0.246,~0.191),~0.012,~0.015,0)
      rod(ring(angle,~0.248,~0.191),ring(angle,~0.743,~0.19),~0.008,~0.008,6)
      rod(ring(angle,~0.248,~0.191),ring(angle+~0.39,~0.738,~0.19),~0.005,~0.005,1,5)
      rod(ring(angle,~0.237,~0.195),ring(angle,~0.274,~0.195),~0.021,~0.021,2)
      rod(ring(angle,~0.5,~0.19),ring(angle,~0.512,~0.063),~0.009,~0.009,2)

  -> block(data)
    id = @views.size
    @views.push({"buffer": 0,"byteOffset": @length,"byteLength": data.size})
    @blocks.push(data)
    pad = (4-data.size%4)%4
    @blocks.push(u8[pad]) if pad > 0
    @length += data.size+pad
    id

  -> write(path)
    @length = 0
    @blocks = []
    @views = []
    verts = u8[32*@points.size]
    @points.each_with_index ->(row,i)
      row.each_with_index ->(v,k)
        bits = raw_f32_to_bits(v.to_f ## f32) ## u64
        4.times ->(b) verts[32*i+4*k+b] = (bits >> (8*b)) & 255
    block(verts)
    @views[0]["byteStride"] = 32
    @views[0]["target"] = 34962
    elements = u8[2*@ids.size]
    @ids.each_with_index ->(id,i)
      elements[2*i] = id & 255
      elements[2*i+1] = id >> 8
    block(elements)
    @views[1]["target"] = 34963
    access = []
    [0,12,24].each ->(p)
      access.push({"bufferView": 0,"byteOffset": p,"componentType": 5126,"count": @points.size,"type": p == 24 ? "VEC2" : "VEC3"})
    access[0]["min"] = @low
    access[0]["max"] = @high
    access.push({"bufferView": 1,"componentType": 5123,"count": @ids.size,"type": "SCALAR"})
    rgb = Raster.new(1024,1024)
    orm = Raster.new(1024,1024)
    weave(rgb.pixels,orm.pixels,1024)
    block(rgb.to_png)
    block(orm.to_png)
    attr = {"POSITION": 0,"NORMAL": 1,"TEXCOORD_0": 2}
    prim = {"attributes": attr,"indices": 3,"material": 0}
    pbr = {"baseColorTexture": {"index": 0},"metallicRoughnessTexture": {"index": 1}}
    doc = {"asset": {"version": "2.0","generator": "Tureal / Skylark"},"scene": 0,"scenes": [{"nodes": [0]}],"nodes": [{"mesh": 0,"name": "Observation balloon"}]}
    doc["images"] = [{"bufferView": 2,"mimeType": "image/png"},{"bufferView": 3,"mimeType": "image/png"}]
    doc["textures"] = [{"source": 0},{"source": 1}]
    doc["materials"] = [{"name": "Crown silk","pbrMetallicRoughness": pbr,"occlusionTexture": {"index": 1}}]
    doc["buffers"] = [{"byteLength": @length}]
    doc["bufferViews"] = @views
    doc["accessors"] = access
    doc["meshes"] = [{"primitives": [prim]}]
    Tureal:GlbWriter.new.write(path,doc,@blocks,@length)
    << "[@points.size] vertices, [@ids.size / 3] triangles"

args = argv()
raise "Expected output.glb" if args.size != 1
Aerostat.new.write(args[0])

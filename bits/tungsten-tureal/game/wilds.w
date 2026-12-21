use ../lib/mesh
in Tidelight

# These generators run for every arriving cell. Keep the running edge in
# registers and emit faces without building short-lived point arrays.
-> tide_meadow(handle,x,y,z,seed) (i64 f64 f64 f64 i64) i64
  petals = seed % 5 == 1 ? 0xeb7633ff : 0xfff1cdff
  i = 0
  while i < 5
    angle = seed*~1.42+i*~2.39
    a = x+Math.sin(angle)*(~0.28+~0.146*Math.cos(seed+i*~3.5))
    b = z+Math.cos(angle)*~0.355
    j = 0
    while j < 5
      d = angle+j*~1.257
      u = Math.cos(d)
      v = Math.sin(d)
      h = ~0.063+~0.016*((i+j+seed) % 5)
      px = a-~0.02*v
      pz = b+~0.02*u
      qx = a+~0.02*v
      qz = b-~0.02*u
      tx = a+u*~0.071
      tz = b+v*~0.071
      tu_face(handle,px,y,pz, qx,y,qz, tx,y+h,tz,j%2 == 0 ? 0x426f3ffb : 0x7d9f36fb)
      tu_face(handle,tx,y+h,tz, qx,y,qz, px,y,pz,0x638741fb)
      j += 1
    if (i+seed)%4 == 1
      tu_taper(handle,a,y,b,~0.012,~0.009,~0.148,4,0x577c3fff)
      tu_taper(handle,a,y+~0.127,b,~0.012,~0.046,~0.026,6,petals)
      tu_taper(handle,a,y+~0.153,b,~0.024,~0.015,~0.013,6,0xffad27ff)
    i += 1
  i

# Irregular overlapping skirts form the spruce silhouette. The shared
# vertex shader bends foliage in both the color and sun passes.
-> tide_spruce(handle,x,y,z,h,seed,colors) (i64 f64 f64 f64 f64 i64 i64[]) i64
  tier = 0
  while tier < 4
    peak = y+h*(~0.672+tier*~0.142)
    base = y+h*(~0.208+tier*~0.177)
    radius = h*(~0.314-tier*~0.056)
    count = 14-tier*2
    a = seed+tier*~0.967
    under = base+h*~0.07
    px = ~0.0
    py = ~0.0
    pz = ~0.0
    j = 0
    while j <= count
      angle = a+~6.28318530718*j / count
      r = radius*(j%2 == 0 ? ~1.0 : ~0.71)
      r *= ~1.0+~0.09*Math.sin(3*angle)
      low = base+h*((j%2 == 0 ? ~0.0 : ~0.077)+~0.042*Math.cos(2*angle))
      qx = x+Math.sin(angle)*r
      qz = z+Math.cos(angle)*r
      if j > 0
        tu_face(handle,px,py,pz, qx,low,qz, x,peak,z,colors[tier+j%2])
        tu_face(handle,qx,low,qz, px,py,pz, x,under,z,colors[0])
      px = qx
      py = low
      pz = qz
      j += 1
    tier += 1
  tier

-> tide_bank(handle,x,z,dx,dz,index,known) (i64 f64 f64 i64 i64 i64 bool) i64
  seed = index*47+dx*13+dz*17
  dry = known ? 0xedc784ff : 0x788997ff
  wet = known ? 0xcf9b6eff : 0x506572ff
  foam = known ? 0x8cd8baff : 0x537888ff
  # +t is the edge tangent. Adjacent segments share their four vertices.
  px = ~0.0
  pz = ~0.0
  ph = ~0.0
  pr = ~0.0
  ps = ~0.0
  j = 0
  while j < 6
    t = j*~0.2-~0.5
    a = x+dz*t
    b = z-dx*t
    wave = j == 0 || j == 5 ? ~0.0 : Math.sin(seed+j*~1.63)
    r = ~0.59+wave*~0.039
    s = ~0.684+wave*~0.044
    h = ~0.113+wave*~0.023
    if j > 0
      tu_quad(handle,px+dx*~0.499,ph,pz+dz*~0.499, px+dx*pr,~0.074,pz+dz*pr,
        a+dx*r,~0.074,b+dz*r, a+dx*~0.499,h,b+dz*~0.499,dry)
      tu_quad(handle,px+dx*pr,~0.074,pz+dz*pr, px+dx*ps,~0.016,pz+dz*ps,
        a+dx*s,~0.016,b+dz*s, a+dx*r,~0.074,b+dz*r,wet)
      tu_quad(handle,px+dx*ps,~0.016,pz+dz*ps, px+dx*(ps+~0.045),-~0.009,pz+dz*(ps+~0.045),
        a+dx*(s+~0.045),-~0.009,b+dz*(s+~0.045), a+dx*s,~0.016,b+dz*s,foam)
    px = a
    pz = b
    ph = h
    pr = r
    ps = s
    j += 1
  if (index+dx+dz) % 3 == 0
    j = 0
    while j < 3
      t = ~0.16*j-~0.27
      r = ~0.671+~0.089*Math.sin(seed+j*~1.43)
      scale = ~0.135-~0.029*j
      tu_taper(handle,x+dx*r+dz*t,0,z+dz*r-dx*t,scale,scale*~0.58,scale*~1.23,6,known ? 0x856861ff : 0x465870ff)
      j += 1
  j

-> tide_crag(handle,x,y,z,r,h,seed,known,rock) (i64 f64 f64 f64 f64 f64 i64 bool i64[]) i64
  cap = known ? 0xf0f1e1ff : 0x9badbfff
  # Previous row of the base, shoulder and snow line.
  px = ~0.0
  pz = ~0.0
  sx = ~0.0
  sy = ~0.0
  sz = ~0.0
  tx = ~0.0
  ty = ~0.0
  tz = ~0.0
  j = 0
  while j < 11
    i = j % 10
    a = seed+~6.28318530718*i / 10
    u = r*Math.sin(a)
    v = r*Math.cos(a)
    k = i%2 == 1 ? ~0.791 : ~1.0
    shoulder = ~0.39+~0.112*Math.sin(i*17+seed)
    snow = ~0.73+~0.089*Math.sin(i*3+seed*~1.354)
    bx = x+u*k
    bz = z+v*k
    mx = x+u*k*~0.712
    my = y+h*shoulder
    mz = z+v*k*~0.691
    nx = x+u*k*(1-snow)-~0.067*h
    ny = y+h*snow
    nz = z+v*k*(1-snow)
    if j > 0
      tu_quad(handle,px,y,pz, bx,y,bz, mx,my,mz, sx,sy,sz,rock[i%3])
      tu_quad(handle,sx,sy,sz, mx,my,mz, nx,ny,nz, tx,ty,tz,rock[(i+1)%3])
      tu_face(handle,tx,ty,tz, nx,ny,nz, x-h*~0.082,y+h,z+~0.048,cap)
    px = bx
    pz = bz
    sx = mx
    sy = my
    sz = mz
    tx = nx
    ty = ny
    tz = nz
    j += 1
  j

# All detail is a pure function of cell index and local vertex number.
# Revisiting a streamed chunk restores the same rocks, blossoms and boughs.
+ Wilds
  -> new(@m)
    @rock = i64[3]
    @haze = i64[3]
    [0x85868aff,0x706d7dff,0x777886ff].each_with_index ->(c,i) @rock[i] = c
    [0x465c77ff,0x526783ff,0x55617aff].each_with_index ->(c,i) @haze[i] = c
    @spruce = i64[5]
    @mist = i64[5]
    [0x14493ffb,0x1f6752fb,0x298365fb,0x489455fb,0x75ad51fb].each_with_index ->(c,i) @spruce[i] = c
    [0x1c4251fb,0x285462fb,0x326773fb,0x39817bfb,0x558374fb].each_with_index ->(c,i) @mist[i] = c

  -> bank(x,z,dx,dz,index,known)
    tide_bank(@m.handle,x,z,dx,dz,index,known)

  # Close the fan between the two sloping banks at an exposed corner.
  -> corner(x,z,dx,dz,known)
    prev = nil
    5.times ->(j)
      a = ~0.3926990817*j
      u = dx*Math.cos(a)+dz*Math.sin(a)
      v = dz*Math.cos(a)-dx*Math.sin(a)
      row = [[x+~0.09*u,~0.074,z+~0.09*v],[x+~0.184*u,~0.016,z+~0.184*v],[x+~0.229*u,-~0.009,z+~0.229*v]]
      if prev != nil
        @m.tri([x,~0.113,z],prev[0],row[0],known ? 0xedc784ff : 0x788997ff)
        @m.quad(prev[0],prev[1],row[1],row[0],known ? 0xcf9b6eff : 0x506572ff)
        @m.quad(prev[1],prev[2],row[2],row[1],known ? 0x8cd8baff : 0x537888ff)
      prev = row

  -> meadow(x,y,z,seed)
    tide_meadow(@m.handle,x,y,z,seed)

  -> spruce(x,y,z,h,seed,known)
    tide_spruce(@m.handle,x,y,z,h,seed,known ? @spruce : @mist)

  -> crag(x,y,z,r,h,seed,known)
    tide_crag(@m.handle,x,y,z,r,h,seed,known,known ? @rock : @haze)

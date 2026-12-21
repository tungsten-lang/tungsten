in Meridian

# All distances in metres. In these opaque batches the fourth vertex
# channel selects the surface (stone, brass, two lamps, leaf or sun).
+ Foundry
  -> new(@scene)
    @m = @scene.mesh
    @seed = 35721
    @slot = 0
    @tau = ~6.28318530718
    @stone = 0xb7a483ff
    @ivory = 0xe0c99aff
    @slate = 0x47595aff
    @bronze = 0x855331fe
    @gold = 0xe4a751fe
    @teal = 0x286061fe
    @amber = 0xff973cfd
    @aqua = 0x36dafffc

  -> rand01
    @seed = (@seed*48271) % 2147483647
    @seed / ~2147483647.0

  -> finish(shader = 3,group = true,retain = false)
    @m.upload(@slot,retain)
    node = group ? @scene.batch(@slot) : @scene.add(@slot)
    node.shader = shader
    node.texture = 1 if shader == 3
    node.coverage("opaque")
    @slot += 1
    node

  # Extrude an annular sector along Z. Independent front, back and
  # reveal faces allow both the stone voussoirs and the brass clockwork
  # to be inspected from either side.
  -> wedge(x,y,z,r,s,a,b,depth,color)
    c = Math.cos(a)
    d = Math.sin(a)
    e = Math.cos(b)
    f = Math.sin(b)
    h = z+depth*~0.5
    k = z-depth*~0.5
    p = [x+r*c,y+r*d,h]
    q = [x+s*c,y+s*d,h]
    u = [x+s*e,y+s*f,h]
    v = [x+r*e,y+r*f,h]
    pp = [p[0],p[1],k]
    qq = [q[0],q[1],k]
    uu = [u[0],u[1],k]
    vv = [v[0],v[1],k]
    @m.quad(p,q,u,v,color)
    @m.quad(vv,uu,qq,pp,color)
    @m.quad(q,qq,uu,u,color)
    @m.quad(v,vv,pp,p,color)
    @m.quad(p,pp,qq,q,color)
    @m.quad(u,uu,vv,v,color)

  -> band(r,s,z,depth,color,count = 144)
    step = @tau / count
    count.times ->(i) wedge(0,0,z,r,s,step*i,step*(i+1),depth,color)

  -> sphere(x,y,z,r,color,n)
    n.times ->(j)
      a = @tau*(j.to_f / n - ~0.5)*~0.5
      b = a+@tau / (2*n)
      lo = r*Math.cos(a)
      hi = r*Math.cos(b)
      ly = y+r*Math.sin(a)
      hy = y+r*Math.sin(b)
      (n*2).times ->(i)
        c = Math.cos(@tau*i / (2*n))
        d = Math.sin(@tau*i / (2*n))
        e = Math.cos(@tau*(i+1) / (2*n))
        f = Math.sin(@tau*(i+1) / (2*n))
        @m.quad([x+lo*c,ly,z+lo*d],[x+hi*c,hy,z+hi*d],[x+hi*e,hy,z+hi*f],[x+lo*e,ly,z+lo*f],color)

  -> column
    @m.block(0,-1,0,~2.1,~2.18,~2.1,@slate)
    @m.block(0,~1.18,0,~2.27,~0.23,~2.27,@stone)
    @m.block(0,~1.41,0,~1.93,~0.22,~1.93,@ivory)
    @m.taper(0,~1.63,0,~1.12,~0.86,~0.36,32,@stone)
    6.times ->(j)
      y = ~1.99+j*~1.07
      r = ~0.83-j*~0.022
      @m.taper(0,y,0,r,r-~0.022,~1.056,48,j%2 == 1 ? @stone : 0xc3b695ff)
      @m.taper(0,y+~1.05,0,r-~0.035,r-~0.035,~0.02,32,@slate)
      16.times ->(i)
        a = @tau*i / 16
        @m.taper((r-~0.029)*Math.cos(a),y,(r-~0.029)*Math.sin(a),~0.086,~0.067,~1.05,8,@ivory)
    [~1.99,~7.93].each ->(y)
      @m.taper(0,y,0,~0.94,~0.94,~0.45,48,@teal)
      3.times ->(i) @m.taper(0,y+i*~0.19,0,~0.985,~0.985,~0.06,48,@gold)
      32.times ->(i)
        a = @tau*i / 32
        @m.taper(~0.938*Math.cos(a),y+~0.03,~0.938*Math.sin(a),~0.036,~0.036,~0.37,5,@bronze)
    @m.taper(0,~8.38,0,~0.87,~1.24,~0.62,32,@stone)
    @m.block(0,~9.0,0,~2.3,~0.21,~2.3,@ivory)
    @m.block(0,~9.21,0,~2.12,~0.35,~2.12,@slate)
    @m.block(0,~9.56,0,~2.46,~0.19,~2.46,@stone)
    finish()

  -> arch
    step = @tau / 54
    27.times ->(i)
      a = i*step
      b = (i+1)*step
      wedge(0,~9.75,0,~3.22,~4.0,a,b,~1.53,i%2 == 0 ? @stone : @ivory)
      wedge(0,~9.75,0,~3.15,~3.33,a,b,~1.78,@ivory)
      wedge(0,~9.75,0,~3.96,~4.08,a,b,~1.75,@slate)
      wedge(0,~9.75,0,~3.38,~3.45,a,b,~1.63,@gold)
      wedge(0,~9.75,0,~3.82,~3.86,a,b,~1.63,@bronze)
    @m.block(0,~13.74,0,8,~0.38,~1.93,@slate)
    @m.block(0,~14.12,0,8,~0.12,~2.26,@ivory)
    24.times ->(i) @m.block((i-~11.5) / 3,~14.24,0,~0.22,~0.2,~2.15,@stone)
    @m.block(0,~14.44,0,8,~0.34,~2.38,@stone)
    finish()

  -> arcade
    pier = column()
    arc = arch()
    [-1,1].each ->(side)
      6.times ->(j)
        z = (j-2)*8
        pier.instance(8*side,0,z)
        arc.instance(8*side,0,z+4,~1.0,@tau*~0.25) if j < 5
        pier.instance(16*side,0,z)
        arc.instance(16*side,0,z+4,~1.0,@tau*~0.25) if j < 5
        arc.instance(12*side,0,z)
      4.times ->(j)
        pier.instance((j+1)*8*side,0,-32,~1.65)
        arc.instance((j+~1.5)*8*side,0,-32) if j < 3
    arc.instance(0,-~9.75,-16,2)
    arc.instance(0,-~3.0,-32,2)

  -> paving
    # The raised banks sit in the water beside the reflecting pool.
    @m.block(0,-1,0,~1.98,~1.4,~1.98,@slate)
    @m.block(0,~0.4,0,~1.97,~0.22,~1.97,@stone)
    @m.block(0,~0.62,0,~1.91,~0.035,~1.91,@ivory)
    tile = finish()
    [-1,1].each ->(side)
      19.times ->(j)
        z = j*2-15
        6.times ->(i) tile.instance((i*2+7)*side,rand01()*~0.045,z,1,(i+j)*@tau*~0.25)
        tile.instance(~5.1*side,-~0.37,z) if j%4 != 0
    @m.block(0,-~0.4,0,~1.51,~0.64,~1.53,@slate)
    @m.block(0,~0.24,0,~1.46,~0.19,~1.47,@stone)
    @m.block(0,~0.43,0,~1.4,~0.112,~1.412,@ivory)
    @m.block(0,~0.54,0,~0.046,~0.008,~1.41,@gold)
    path = finish()
    [-1,1].each ->(s)
      9.times ->(i)
        path.instance(0,-~0.3+rand01()*~0.05,s*(~4.7+i*~1.56),1,rand01()*~0.05)
    5.times ->(i)
      r = ~4.39-~0.31*i
      y = -~0.28+~0.26*i
      @m.taper(0,y,0,r,r-~0.04,~0.24,96,@stone)
      @m.taper(0,y+~0.24,0,r-~0.06,r-~0.06,~0.025,96,@bronze)
    @m.taper(0,~1.02,0,~2.37,~2.21,~0.36,96,@slate)
    @m.taper(0,~1.38,0,~2.23,~2.27,~0.06,96,@gold)
    @m.taper(0,~1.44,0,~1.88,~1.98,~0.06,96,@amber)
    @m.taper(0,~1.50,0,~1.87,~1.68,~0.16,96,@bronze)
    48.times ->(i)
      a = i*@tau / 48
      @m.taper(~2.32*Math.cos(a),~1.02,~2.32*Math.sin(a),~0.072,~0.052,~0.41,8,@gold)
    finish(3,false)
    @m.block(0,-~0.5,0,~1.44,~1.23,~1.44,@slate)
    @m.taper(0,~0.73,0,~0.9,~0.56,~0.37,12,@stone)
    @m.taper(0,~1.1,0,~0.6,~0.72,~0.13,16,@gold)
    @m.taper(0,~1.23,0,~0.69,~0.35,~0.17,16,@aqua)
    @m.taper(0,~1.4,0,~0.33,~0.25,~1.02,8,@teal)
    8.times ->(i)
      a = @tau*i / 8
      @m.taper(~0.305*Math.cos(a),~1.4,~0.305*Math.sin(a),~0.035,~0.024,~0.94,8,@gold)
    @m.taper(0,~2.34,0,~0.33,~0.39,~0.07,16,@gold)
    @m.taper(0,~2.41,0,~0.37,~0.37,~0.08,16,@aqua)
    @m.taper(0,~2.49,0,~0.4,~0.14,~0.26,16,@bronze)
    @m.taper(0,~2.75,0,~0.14,0,~0.53,12,@gold)
    lamp = finish()
    lights = [Tureal:Light.new(36,[79,~30.81,~6.24]).place(0,~5.65,0)]
    [-1,1].each ->(s)
      5.times ->(j)
        x = s*~5.7
        z = j*8-16
        lamp.instance(x,0,z)
        lights.push(Tureal:Light.new(8,[~0.04,~0.66,1]).emitter(~1.12).place(x,~1.32,z))
    @scene.stationary(lights)

  -> sky_water
    @m.block(0,-220,0,440,440,440,0xffffffff)
    sky = finish(4,false)
    sky.casts = false
    sky.coverage("opaque",~0.5,true)
    @m.quad([-75,0,-75],[-75,0,75],[75,0,75],[75,0,-75],0x1e666fff)
    basin = finish(5,false)
    basin.casts = false
    basin.reflects = false
    basin.probe_visible = false

  -> orrery
    @rings = []
    4.times ->(k)
      r = ~3.71-~0.73*k
      band(r-~0.19,r,0,~0.255,@teal)
      band(r-~0.025,r+~0.042,0,~0.319,@gold)
      band(r-~0.23,r-~0.17,0,~0.319,@gold)
      band(r-~0.126,r-~0.091,0,~0.26,k%2 == 0 ? @amber : @aqua)
      band(r-~0.36,r-~0.333,0,~0.048,@bronze)
      step = @tau / 144
      144.times ->(i)
        a = step*i
        ra = r-~0.04
        high = i%6 == 0 ? ~0.186 : ~0.086
        wedge(0,0,0,ra,ra+high,a,a+step*~0.27,~0.285,@gold)
        if i%6 == 0
          wedge(0,0,0,r-~0.38,r+~0.058,a-step*~0.21,a+step*~0.21,~0.34,@bronze)
          [-1,1].each ->(s)
            sphere((r-~0.097)*Math.cos(a),(r-~0.097)*Math.sin(a),~0.17*s,~0.047,@gold,5)
      8.times ->(j)
        a = @tau*j / 8
        x = r*Math.cos(a)
        y = r*Math.sin(a)
        sphere(x,y,0,~0.17,@bronze,9)
        sphere(x,y,~0.11,~0.105,k == 0 ? @aqua : @amber,9)
        if k == 0
          wedge(0,0,0,r,r+~0.39,a-~0.023,a+~0.023,~0.19,@gold)
          wedge(0,0,0,r+~0.39,r+~0.65,a-~0.006,a+~0.006,~0.06,@amber)
      ring = finish()
      ring.moving_caster = true
      ring.probe_visible = false
      ring.instance(0,~5.65,0)
      @rings.push(ring)
    sphere(0,0,0,~0.79,0xff8833fa,40)
    @orb = finish(3,false).place(0,~5.65,0)
    @orb.casts = false
    @orb.probe_visible = false
    band(~1.01,~1.05,0,~0.08,@gold)
    band(~1.13,~1.146,0,~0.018,@amber)
    36.times ->(i)
      a = i*@tau / 36
      wedge(0,0,0,~1.02,i%3 == 0 ? ~1.36 : ~1.21,a-~0.009,a+~0.009,~0.032,@gold)
    @core = finish()
    @core.moving_caster = true
    @core.probe_visible = false
    @core.instance(0,~5.65,0)

  -> animate(t)
    @rings[0].pivot(0,0,0,0,0,1,t*~0.064)
    @rings[1].pivot(0,0,0,~0.9,~0.3,~0.1,~0.8+t*~0.34)
    @rings[2].pivot(0,0,0,-~0.2,1,~0.17,-~0.74-t*~0.49)
    @rings[3].pivot(0,0,0,~0.7,-~0.7,~0.3,t*~0.63)
    @core.pivot(0,0,0,0,0,1,-t*~0.31)
    @orb.yaw = t*~0.14

  -> horizon
    # Granitic ridges. Share summit positions between adjacent facets.
    prev = []
    33.times ->(j)
      row = []
      145.times ->(i)
        a = i*@tau / 144
        f = j / ~32.0
        r = (~1.0-f)*~22.0+~1.8+~2.3*Math.sin(6*a+f)+~0.94*Math.sin(14*a-~1.1*f)+rand01()*~1.6
        r *= ~1.0-~0.29*Math.sin(f*~2.84)
        y = -~4.0+f*~41.0+~2.87*rand01()-~2.7*Math.sin(~5.0*a+f)
        p = [r*Math.cos(a)+~4.0*f,y,r*Math.sin(a)]
        p = row[0] if i == 144
        row.push(p)
        if i > 0 && j > 0
          @m.quad(prev[i-1],row[i-1],row[i],prev[i],i%3 == 2 ? 0x545d5cff : 0x50565aff)
        @m.tri(p,[~4.0,~40.0,0],row[i-1],@slate) if j == 32 && i > 0
      prev = row
    ridge = finish()
    ridge.casts = false
    18.times ->(i)
      a = i*@tau / 18
      size = ~0.53+~1.26*rand01()
      ridge.instance(82*Math.cos(a),-4,83*Math.sin(a),size,~5.0*rand01())
    [[-32,-37,~0.91],[32,-29,~1.17],[-48,2,~1.34],[45,12,~0.91],[-9,-53,~0.54],[19,-49,~0.73]].each ->(p)
      ridge.instance(p[0],-~3.0,p[1],p[2],rand01()*@tau)
    12.times ->(j)
      r = ~2.65-~0.13*j
      @m.taper(0,2*j,0,r,r-~0.14,~1.88,12,@slate)
      @m.taper(0,2*j+~1.88,0,r+~0.14,r+~0.14,~0.12,12,@stone)
    @m.taper(0,24,0,~1.65,~2.16,~1.72,12,@stone)
    @m.taper(0,~25.72,0,~1.95,~1.86,~0.21,12,@amber)
    @m.taper(0,~25.93,0,~1.84,0,~6.9,12,@gold)
    tower = finish()
    tower.casts = false
    [-1,1].each ->(side)
      9.times ->(j)
        tower.instance((j*~4.5+~5.6)*side,0,-43+rand01()*7,~0.4+rand01()*~0.67)

  -> leaf(x,y,z,size,color)
    a = rand01()*@tau
    vx = size*Math.cos(a)
    vz = size*Math.sin(a)
    h = (rand01()-~0.64)*size*~1.78
    @m.quad([x-vx,y-h,z-vz],[x+vz*~0.48,y,z-vx*~0.48],[x+vx,y+h,z+vz],[x-vz*~0.42,y+~0.032,z+vx*~0.42],color)

  -> branch(x,y,z,xx,yy,zz,r,s)
    # Branches rise, so their collars lie in horizontal planes.
    n = 9
    n.times ->(i)
      a = i*@tau / n
      b = (i+1)*@tau / n
      u = Math.cos(a)
      v = Math.sin(a)
      k = Math.cos(b)
      l = Math.sin(b)
      @m.quad([x+r*u,y,z+r*v],[xx+s*u,yy,zz+s*v],[xx+s*k,yy,zz+s*l],[x+r*k,y,z+r*l],0x483229ff)

  -> woodland
    colors = [0x73221afb,0xb04012fb,0xe17118fb,0xb72b10fb,0xe09f2afb,0x792921fb]
    branch(0,0,0,-~0.37,~1.9,~0.21,~0.53,~0.29)
    branch(-~0.37,~1.9,~0.21,~0.58,~3.9,~0.14,~0.32,~0.19)
    13.times ->(i)
      a = i*~2.4
      dx = Math.cos(a)
      dz = Math.sin(a)
      x = dx*(~1.5+rand01())
      z = dz*(~1.5+rand01())
      h = ~3.78+~2.15*rand01()
      if i%2 == 0
        branch(-~0.37,~1.85,~0.21,x,h,z,~0.15,~0.071)
      else
        h += ~0.83
        branch(~0.58,~3.82,~0.14,x,h,z,~0.16,~0.071)
      4.times ->(j)
        b = a+rand01()*~3.75-~1.82
        xx = x+~1.43*Math.cos(b)
        zz = z+~1.43*Math.sin(b)
        y = h+~1.26*rand01()+~0.33
        branch(x,h-~0.05,z,xx,y,zz,~0.083,~0.017)
        182.times ->(k)
          l = rand01()*@tau
          r = Math.sqrt(rand01())*~1.4
          leaf(xx+r*Math.cos(l),y+rand01()*~0.74-~0.26*r,zz+r*Math.sin(l),~0.066+rand01()*~0.105,colors[(k+j)%6])
    maple = finish()
    maple.coverage("opaque",~0.5,true)
    [[-~9.8,~6.0,~1.28],[~10.1,~12.0,~1.46],[~9.1,-~5.8,~1.22],[-~9.4,-~9.8,~1.6],[~13.4,-~16.5,~1.75],[-~17.2,~10.0,~1.69],[~14.3,~1.7,~1.31]].each ->(p)
      maple.instance(p[0],~0.64,p[1],p[2],rand01()*@tau)
    greens = [0x344b23fb,0x203630fb,0x526426fb,0x637635fb]
    11.times ->(i)
      x = ~1.85*rand01()-~0.93
      z = ~0.52*rand01()
      h = 9+(rand01()*29).floor
      h.times ->(j)
        leaf(x+Math.sin(j*~0.47)*~0.12,-~0.112*j,z,~0.19-j*~0.002,greens[(i+j)%4])
    ivy = finish()
    ivy.coverage("opaque",~0.5,true)
    [-1,1].each ->(s)
      5.times ->(j)
        z = j*8-16
        ivy.instance(s*~7.09,~9.74,z,~0.77+rand01()*~0.6,-s*@tau*~0.25)
        4.times ->(k)
          ivy.instance(s*~6.94,~14.68,z+rand01()*~7.9,~0.83+rand01(),-s*@tau*~0.25)
      6.times ->(j) ivy.instance(s*(~1.2+j*~1.19),~19.78,-~14.0,~0.69+rand01()*~1.08)
    147.times ->(i)
      x = ~1.2*rand01()-~0.6
      z = ~1.2*rand01()-~0.6
      h = ~0.12+rand01()*~0.57
      @m.tri([x-~0.028,0,z],[x+~0.02,0,z+~0.025],[x*~1.64,h,z*~1.65],greens[i%4])
      leaf(x*~1.5,h*~0.71,z*~1.5,~0.082,greens[i%4])
    grass = finish()
    grass.coverage("opaque",~0.5,true)
    [-1,1].each ->(s)
      87.times ->(i)
        grass.instance(s*(~6.23+~3.1*rand01()),~0.61,rand01()*36-15,~0.57+rand01(),rand01()*@tau)
      35.times ->(i)
        grass.instance(s*(~4.38+~0.95*rand01()),-~0.02,rand01()*34-15,~0.5+rand01()*~0.65,rand01()*@tau)

  -> pollen
    2150.times ->(i)
      p = [(rand01()-~0.5)*~22.0,rand01()*13,rand01()*30-10]
      # The vertex shader expands each group of six vertices in clip space.
      @m.quad(p,p,p,p,((i % 251) << 8)+255)
    dust = finish(6,false)
    dust.coverage("add",~0.5,true)
    dust.casts = false
    dust.reflects = false
    dust.probe_visible = false

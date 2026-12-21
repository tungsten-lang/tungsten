use foundry
in Meridian

# The two spots face away from the porcelain. Their entire cones end
# on colored panels. Only the neutral overhead source lights it directly.
+ Gallery
  ro :scene, :film, :lens, :mobile
  rw :roughness

  -> new(assets,shaders,@lens,@vault = false)
    @scene = Tureal:Scene.new(ccall("w_tu_width"),ccall("w_tu_height"),assets+"/shaders")
    @scene.shadow_quality(4096)
    @scene.local_shadows.resolution(256)
    @scene.local_shadows.cached = true
    @scene.irradiance.region(0,~1.6,0,~0.22)
    @scene.irradiance.cached = true
    @scene.irradiance.gain(~1.0)
    @scene.fragment(3,shaders+(@vault ? "/silver.fs" : "/porcelain.fs"))
    @scene.material(1,assets+"/materials/rocky_terrain_02")
    @film = @scene.film(assets+"/shaders")
    @film.shafts = false
    @film.exposure = ~1.15
    @builder = Foundry.new(@scene)
    @m = @scene.mesh
    @tau = ~6.283185307179586
    @brass = 0xe7b867fe
    @marble = 0xeadfd2ff
    @slate = 0x3a3632ff
    @roughness = ~0.082
    if @vault
      @scene.sea_level = ~0.0
      @scene.fragment(4,shaders+"/onyx.fs")
      @film.reflections = true
      @marble = 0x635348ff
      @slate = 0x152134ff
      @scene.reflection.room([0,~1.86,0],[-~3.2,0,-~4.1,~3.2,~5.2,~8.0],512)
      vault()
    else
      architecture()
    plinth()
    knot()
    @scene.sun = [-~0.33,~1.0,~0.31]
    @scene.irradiance.sunlight = [~0.42,~0.40,~0.37]
    if !@vault
      [-1,1].each ->(side)
        lamp = Tureal:Light.new(~3.0,[~9.5,~9.5,~9.5],41,60)
        lamp.place(side*~1.28,~1.77,0)
        lamp.aim(side,0,0)
        @scene.lights.push(lamp)

  -> circle(z,r,width,color)
    144.times ->(i)
      @builder.wedge(0,~1.86,z,r,r+width,i*@tau / 144,(i+1)*@tau / 144,~0.038,color)

  # Closed chamber. The bright ribs behind the lens are actual
  # geometry, so a free camera can turn around and inspect the source.
  -> vault
    ivory = 0xffdfa5fc
    blue = 0x50dbfffc
    @m.block(0,-~0.14,0,7,~0.135,17,@slate)
    base = @builder.finish(3,false)
    base.reflects = false
    @m.quad([-~3.4,0,-~4.2],[-~3.4,0,~8.1],[~3.4,0,~8.1],[~3.4,0,-~4.2],@slate)
    floor = @builder.finish(4,false)
    floor.reflects = false
    floor.probe_visible = false
    floor.casts = false
    floor.texture = 1
    @m.block(0,~5.2,0,7,~0.16,17,@slate)
    @m.block(0,0,-~4.21,7,~5.2,~0.13,@slate)
    @m.block(0,0,~8.0,7,~5.2,~0.13,@slate)
    83.times ->(i)
      x = (i-41)*~0.08
      @m.taper(x,0,-~4.13,~0.034,~0.034,~5.2,10,i%8 == 0 ? @brass : 0x284152ff)
    4.times ->(i)
      arch(-~1.62-i*~0.72,~2.45-i*~0.32,@slate)
    circle(-~3.63,~1.27,~0.022,ivory)
    circle(-~3.64,~1.19,~0.043,@brass)
    circle(-~3.64,~1.12,~0.009,@brass)
    120.times ->(i)
      a = @tau*i / 120
      @builder.wedge(0,~1.86,-~3.60,~1.33,i%5 == 0 ? ~1.44 : ~1.38,a,a+~0.009,~0.035,@brass)
    [-1,1].each ->(s)
      light = s < 0 ? ivory : blue
      @m.block(s*~3.28,0,2,~0.16,~5.2,13,@slate)
      18.times ->(i)
        z = ~0.66*i-~3.66
        @m.block(s*~3.15,~0.34,z,~0.04,~4.4,~0.36,light)
        @m.block(s*~3.05,0,z-~0.32,~0.26,~5.2,~0.22,@marble)
        @m.block(s*~3.04,~0.33,z,~0.07,~4.44,~0.039,@brass)
      6.times ->(i)
        z = ~1.68-i*~0.9
        @m.taper(s*~2.63,0,z,~0.132,~0.113,~5.2,32,@slate)
        [~0.17,~0.25,~3.26,~3.35].each ->(y)
          @m.taper(s*~2.63,y,z,~0.162,~0.16,~0.048,32,@brass)
        @m.taper(s*~2.63,~0.39,z+~0.14,~0.017,~0.017,~2.71,12,light)
      4.times ->(j)
        @m.block(s*(~0.3+j*~0.71),~5.10,1,~0.49,~0.06,8,ivory)
      3.times ->(i)
        @m.block(s*(~2.24+i*~0.33),~0.18,~7.84,~0.126,~4.73,~0.06,light)
    @builder.finish(3,false)
    # An oscillating neon frame behind the camera.
    3.times ->(j)
      circle(~5.48,~0.48+j*~0.57,~0.34,j == 1 ? ivory : 0xff4910fc)
    @m.block(0,~3.95,~5.44,~2.4,~0.58,~0.04,0xff4910fc)
    @mobile = @builder.finish(3,false)
    @mobile.casts = false

  -> arch(z,r,color)
    44.times ->(i)
      a = @tau*i / 88
      @builder.wedge(0,~1.86,z,r,r+~0.16,a,a+@tau / 88-~0.001,~0.24,color)
      @builder.wedge(0,~1.86,z+~0.115,r+~0.03,r+~0.046,a,a+@tau / 88,~0.026,@brass)
    [-1,1].each ->(side)
      x = side*(r+~0.08)
      @m.block(x,0,z,~0.16,~1.86,~0.24,color)
      @m.block(side*(r+~0.038),0,z+~0.115,~0.016,~1.86,~0.026,@brass)
      @m.block(x,~1.82,z,~0.21,~0.054,~0.31,@brass)
      @m.block(x,0,z,~0.23,~0.32,~0.31,@slate)
      @m.block(x,~0.31,z,~0.22,~0.03,~0.30,@brass)

  -> architecture
    @m.block(0,-~0.21,0,11,~0.20,16,0x262723ff)
    13.times ->(i)
      10.times ->(j)
        @m.block((j-~4.5)*~0.68,-~0.05,(i-5)*~0.68,~0.677,~0.05,~0.677,0xc6bcafff)
    @m.block(0,0,-~3.85,11,7,~0.25,0x77716cff)
    3.times ->(i)
      arch(-~1.6-i*~0.82,~1.92-i*~0.34,@marble)
    60.times ->(i)
      @m.taper((i-~29.5)*~0.082,0,-~3.73,~0.04,~0.04,~4.45,8,0x665d54ff)
    120.times ->(i)
      @builder.wedge(0,~1.87,-~3.52,~1.003,~1.031,i*@tau / 120,(i+1)*@tau / 120,~0.035,@brass)
    [-1,1].each ->(side)
      x = side*~2.35
      @m.block(x,0,0,~0.16,~4.87,~7.6,side < 0 ? 0xff4b21ff : 0x22afffff)
      2.times ->(k)
        z = ~1.68-k*~3.1
        @m.taper(x*~0.93,0,z,~0.13,~0.13,~4.6,24,@marble)
        [~0.22,~0.27,~3.28,~3.33].each ->(y)
          @m.taper(x*~0.93,y,z,~0.15,~0.15,~0.033,32,@brass)
    @builder.finish(3,false)

  -> plinth
    @m.taper(0,0,0,~1.46,~1.45,~0.025,144,@brass)
    @m.taper(0,~0.025,0,~1.43,~1.425,~0.012,144,@slate)
    @m.taper(0,~0.037,0,~1.37,~1.367,~0.006,144,@brass)
    @m.taper(0,~0.043,0,~1.36,~1.36,~0.001,144,@slate)
    @m.taper(0,~0.044,0,~1.11,~1.02,~0.10,144,@marble)
    @m.taper(0,~0.144,0,~0.97,~0.97,~0.029,144,@brass)
    @m.taper(0,~0.173,0,~0.88,~0.88,~0.34,144,@slate)
    100.times ->(i)
      a = i*@tau / 100
      @m.taper(~0.878*Math.cos(a),~0.173,~0.878*Math.sin(a),~0.022,~0.022,~0.34,8,@marble)
    @m.taper(0,~0.51,0,~0.94,~0.94,~0.028,144,@brass)
    @m.taper(0,~0.538,0,~0.96,~1.0,~0.085,144,@marble)
    @m.taper(0,~0.623,0,~0.54,~0.4,~0.064,112,@brass)
    @builder.finish(3,false)

  # Sweep an elliptical tube along a trefoil. The tangent and a horizontal
  # perpendicular give an analytic frame which closes at the seam.
  -> section(t)
    x = ~0.37*(Math.sin(t)+2*Math.sin(2*t))
    y = ~1.954+~0.37*(Math.cos(t)-2*Math.cos(2*t))
    z = -~0.43*Math.sin(3*t)
    tx = ~0.37*(Math.cos(t)+4*Math.cos(2*t))
    ty = ~0.37*(-Math.sin(t)+4*Math.sin(2*t))
    tz = -~1.29*Math.cos(3*t)
    h = Math.hypot(tx,ty)
    d = Math.hypot(h,tz)
    ring = []
    56.times ->(j)
      a = @tau*j / 56
      u = ~0.164*Math.cos(a)
      v = ~0.223*Math.sin(a)
      ring.push([x-u*ty / h-v*tx*tz / (h*d),y+u*tx / h-v*ty*tz / (h*d),z+v*h / d])
    ring

  # Parametric normals. Use both adjacent sections even at the seam.
  -> normals(before,ring,after)
    result = []
    56.times ->(j)
      a = ring[(j+55)%56]
      b = ring[(j+1)%56]
      x = b[0]-a[0]
      y = b[1]-a[1]
      z = b[2]-a[2]
      u = after[j][0]-before[j][0]
      v = after[j][1]-before[j][1]
      w = after[j][2]-before[j][2]
      result.push([y*w-z*v,z*u-x*w,x*v-y*u])
    result

  -> knot
    last = section(~0.0)
    ring = section(@tau / 560)
    ns = normals(section(-@tau / 560),last,ring) if @vault
    560.times ->(i)
      ahead = section((i+2)*@tau / 560)
      next_ns = normals(last,ring,ahead) if @vault
      56.times ->(j)
        k = (j+1)%56
        color = j == 11 || j == 16 ? @brass : 0xfaf7f2fd
        if @vault
          @m.smooth_tri(last[j],last[k],ring[k],color,ns[j],ns[k],next_ns[k])
          @m.smooth_tri(ring[k],ring[j],last[j],color,next_ns[k],next_ns[j],ns[j])
        else
          @m.quad(last[j],last[k],ring[k],ring[j],color)
      last = ring
      ring = ahead
      ns = next_ns if @vault
    piece = @builder.finish(3,false)
    piece.probe_visible = false

  -> draw(t,dark)
    if @vault
      @mobile.x = ~1.32*Math.sin(t*~1.256637)
      @scene.uniform(3,"polish",[@roughness])
      @scene.uniform(4,"resolution",@film.viewport)
      @scene.uniform(4,"mirrored",[@film.reflections ? 1 : 0],true)
    @scene.night = dark
    @scene.irradiance.sunlight = [~0.42*(1-dark),~0.4*(1-dark),~0.37*(1-dark)]
    @film.render(t,@lens,0,0,~9.0)

  -> close
    @scene.close

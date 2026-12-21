in Meridian

# A miniature planetarium suspended in front of the enamel plate.
# The windows stand behind the viewer, outside the room probe.
+ Mercury
  -> new(@scene,builder,dir)
    @scene.fragment(12,dir+"/mercury.fs")
    @objects = []
    @surfaces = []
    @active = false
    builder.sphere(0,0,0,~1.26,0xb5dfffff,16)
    @globe = builder.finish(12,false,true)
    @globe.place(-19,~15.65,-~13.15)
    surface(@globe,[~0.7,~0.88,1],~0.94,0)
    @globe.ray_material(~0.84,~0.17,[~0.85,~1.45,~1.95],1,1,~1.0)
    builder.sphere(0,0,0,1,0xffb968ff,9)
    @moons = builder.finish(12,true,true)
    5.times ->(i) @moons.instance(0,0,0)
    surface(@moons,[1,~0.58,~0.21],~0.79,~0.18)
    @moons.ray_material(~0.53,~0.27,[~3.4,~1.85,~0.82],1,1,~1.0)
    # The outer bezel and its triangular hour marks participate in the
    # same shadow and reflection queries as the moving satellites.
    gold = 0xffac49fe
    builder.band(~1.52,~1.555,0,~0.085,gold,72)
    builder.band(~1.64,~1.653,0,~0.05,gold,72)
    48.times ->(i)
      a = i*~0.1308996939
      builder.wedge(0,0,0,~1.57,i%4 == 0 ? ~1.73 : ~1.61,a-~0.007,a+~0.007,~0.1,gold)
    @rim = builder.finish(3,true,true)
    @rim.instance(0,0,0)
    @rim.place(-19,~15.65,-~13.15)
    surface(@rim,[1,~0.58,~0.15],~0.22,~0.65)
    [-1,1].each ->(side)
      # Tall arched window strips and upper fanlights.
      mesh = @scene.mesh
      7.times ->(j)
        x = -19+side*(~2.0+j*~1.1)
        top = ~20.0+Math.sqrt(9-(j-3)**2)*~0.78
        3.times ->(k)
          y = ~12.0+k*~2.66
          z = ~1.2-j*~0.64
          h = k == 2 ? top : y+~2.48
          mesh.quad([x,y,z],[x+~0.72,y,z],[x+~0.72,h,z],[x,h,z],0xffebc0fd)
      window = builder.finish(3,false,true)
      window.primary_visible = false
      surface(window,side == 1 ? [1,~0.54,~0.2] : [~0.27,~0.82,1],0,~4.0)

  -> surface(node,color,mirror,power)
    node.casts = false
    node.local_caster = false
    node.reflects = false
    node.probe_visible = false
    node.visible = false
    node.trace_casts = true if node.primary_visible
    node.ray_material(mirror,power,color,0,-1)
    @objects.push(node)
    @surfaces.push([color,mirror,power])

  -> select(active,traced)
    @scene.uniform(12,"traceEnabled",[traced ? 1 : 0],true)
    return if @active == active
    @active = active
    @objects.each_with_index ->(node,i)
      node.visible = active
      if active
        mat = @surfaces[i]
        @scene.rays.add(node,mat[0],mat[1],mat[2])
      else
        @scene.rays.remove(node)

  -> turn(t)
    return if t == @previous
    @previous = t
    @rim.pivot(0,0,0,0,0,1,-t*~0.20943951)
    5.times ->(i)
      a = t*~0.41887902+i*~1.2566370614
      scale = [~0.53,~0.26,~0.43,~0.31,~0.22][i]
      x = ~2.39*Math.cos(a)
      y = ~1.67*Math.sin(a)+x*~0.34
      z = ~1.15*Math.sin(a)-x*~0.23
      @moons.replace_instance(i,-19+x,~15.65+y,-~13.15+z,scale)

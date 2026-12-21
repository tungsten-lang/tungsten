in Meridian

# Both drops of silk share a 7 by 9 control lattice. The rest UVs are
# in metres. Each unindexed triangle binds its corners independently.
+ Veil
  ro :cloth

  -> new(scene,builder,dir)
    scene.fragment(8,dir+"/veil.fs")
    @lace = scene.pattern(dir+"/lace.glsl",1024,9,8)
    @damask = scene.pattern(dir+"/damask.glsl",1024,10,10)
    rig = Tureal:Rig.new
    63.times -> rig.joint(-1,0,0,0)
    @pose = Tureal:Pose.new(rig.bind)
    @mesh = scene.mesh
    @mesh.weights(0)
    16.times ->(j)
      12.times ->(i)
        a = corner(i,j)
        b = corner(i,j+1)
        c = corner(i+1,j+1)
        d = corner(i+1,j)
        triangle(a,b,c)
        triangle(c,d,a)
    @cloth = builder.finish(8,true,true)
    @cloth.texture = @lace.slot
    @cloth.tiling = ~0.125
    @cloth.coverage("opaque",~0.5,true)
    @cloth.instance(-~22.35,~19.76,-~17.42)
    @cloth.instance(-~15.65,~19.76,-~17.42)
    @cloth.skin(@pose.update)
    @cloth.visible = false

  -> cutout(enabled)
    @cloth.texture = @lace.slot
    @cloth.transmission = false
    @cloth.opacity = ~1.0
    @cloth.coverage(enabled ? "mask" : "opaque",~0.5,true)

  -> sheer(opacity)
    @cloth.texture = @damask.slot
    @cloth.transmission = true
    @cloth.opacity = opacity
    @cloth.coverage("blend",~0.5,true)

  -> corner(i,j)
    col = [i / 2,5].min
    row = [j / 2,7].min
    u = i*~0.5-col
    v = j*~0.5-row
    x = (i-6)*~0.26
    height = ~7.84-x.abs*~0.64
    [[x,-j*height / 16,0],row*7+col,(1-u)*(1-v),u*(1-v),(1-u)*v,u*v]

  -> triangle(a,b,c)
    @mesh.tri(a[0],b[0],c[0],0xffffffff)
    [a,b,c].each_with_index ->(p,k)
      n = p[1]
      @mesh.corner_weights(k,n,p[2],n+1,p[3],n+7,p[4],n+8,p[5])

  # Pin the rail. Shorten the vertical projection by the amount of
  # cloth carried out by wind, preserving each longitudinal segment.
  -> wave(t)
    @cloth.visible = t != nil
    return if t == nil
    7.times ->(i)
      x = (i-3)*~0.52
      length = (~7.84-x.abs*~0.64) / 8
      y = ~0.0
      last_x = ~0.0
      last_z = ~0.0
      9.times ->(j)
        v = j / ~8.0
        phase = ~3.3*t-~6.6*v+x*~0.57
        dx = v*v*(~0.65*Math.sin(phase*~0.7)-~0.12*x)
        dz = v*(~1.28+~0.63*Math.sin(phase)+~0.17*Math.cos(~4.5*x-~2.2*t+v))
        if j > 0
          a = dx-last_x
          b = dz-last_z
          y += length-Math.sqrt([~0.0,length*length-a*a-b*b].max)
        @pose.local[j*7+i][0] = [dx,y,dz]
        last_x = dx
        last_z = dz
    @pose.update

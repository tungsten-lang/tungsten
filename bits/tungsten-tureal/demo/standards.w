in Meridian

# One shared cloth pattern, hung from opposite ends of the same span.
# Planar UVs store the rest position in metres, even at the split hem.
+ Standards
  -> new(scene,builder,dir)
    scene.deform(7,dir+"/silk.glsl",dir+"/silk.fs",~1.65)
    m = scene.mesh
    gold = 0xf8bd5afe
    blue = 0x305265fe
    z = -~17.78
    [-1,1].each ->(s)
      x = -14+7*s
      post = x+s*~2.52
      m.taper(post,~19.89,z,~0.17,~0.075,~9.6,16,blue)
      m.taper(post,~19.89,z,~0.33,~0.21,~1.45,12,gold)
      [~21.35,~27.95,~28.58,~29.26].each ->(y)
        m.taper(post,y,z,~0.16,~0.17,~0.115,16,gold)
      builder.sphere(post,~29.58,z,~0.21,gold,10)
      m.taper(post,~29.68,z,~0.16,0,~0.72,12,gold)
      m.block(x+s*~0.19,~28.51,z,~4.98,~0.105,~0.105,gold)
      builder.sphere(x-s*~2.29,~28.56,z,~0.15,gold,8)
      9.times ->(k)
        px = x+(k-4)*~0.418
        m.block(px,~28.29,z,~0.134,~0.37,~0.096,blue)
        builder.sphere(px,~28.41,z+~0.049,~0.055,gold,6)
    @frame = builder.finish(3,false)
    96.times ->(i)
      x = (i-48)*~0.03625
      u = x+~0.03625
      h = ~6.38+x.abs*~0.69
      k = ~6.38+u.abs*~0.69
      136.times ->(j)
        a = j / ~136.0
        b = (j+1) / ~136.0
        m.quad([x,-h*a,0],[x,-h*b,0],[u,-k*b,0],[u,-k*a,0],0xffffffff)
    @fabric = builder.finish(7)
    @fabric.coverage("opaque",~0.5,true)
    [-1,1].each ->(s) @fabric.instance(-14+7*s,~28.39,z+~0.034)

  -> show(visible)
    @frame.visible = visible
    @fabric.visible = visible

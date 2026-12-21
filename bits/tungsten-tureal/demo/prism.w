use mercury
in Meridian

# Two astronomical filters in the path of the same white lamps.
# Geometry includes the opaque frame and the denser bevel so both
# participate in light transport, including where the disks cross.
+ Prism
  ro :panes, :mode, :flexing, :solid

  -> new(@scene,builder,dir)
    @scene.fragment(9,dir+"/prism.fs")
    @panes = []
    @mode = 0
    @mesh = @scene.mesh
    [-1,1].each ->(side)
      hue = side == -1 ? 0x28d9ee00 : 0xff662400
      128.times ->(i)
        a = ~6.28318530718*i / 128
        b = ~6.28318530718*(i+1) / 128
        p = [Math.cos(a),Math.sin(a)]
        q = [Math.cos(b),Math.sin(b)]
        @mesh.tri([0,0,0],rim(p,~2.79),rim(q,~2.79),hue+54)
        band(p,q,~2.79,~3.14,hue+112)
        band(p,q,~3.14,~3.25,hue+255)
      pane = builder.finish(9,false,true)
      pane.coverage("blend",~0.5,true)
      pane.reflects = false
      pane.visible = false
      @panes.push(pane)
    # A rotating brass astrolabe sits behind both glasses. The spoke
    # positions give the viewer a fixed reference when toggling IOR.
    gold = 0xffb750fd
    copper = 0xe6ac64fe
    builder.band(~3.81,~3.89,0,~0.14,copper)
    builder.band(~3.67,~3.7,0,~0.04,gold)
    builder.band(~1.14,~1.22,0,~0.15,copper)
    builder.band(~0.43,~0.49,0,~0.14,gold)
    96.times ->(i)
      a = i*~6.28318530718 / 96
      builder.wedge(0,0,0,~3.78,i%4 == 0 ? ~4.12 : ~3.97,a,a+~0.008,~0.09,i%4 == 0 ? gold : copper)
      if i%8 == 0
        builder.wedge(0,0,0,~0.48,~3.84,a-~0.008,a+~0.008,~0.068,copper)
        builder.sphere(~2.26*Math.cos(a),~2.26*Math.sin(a),0,~0.092,gold,6)
        u = Math.cos(a)
        v = Math.sin(a)
        r = i%24 == 0 ? ~2.14 : ~1.52
        @mesh.quad([u*~0.42,v*~0.42,~0.09],[u*~0.8+v*~0.14,v*~0.8-u*~0.14,~0.09],
          [u*r,v*r,~0.09],[u*~0.8-v*~0.14,v*~0.8+u*~0.14,~0.09],gold)
    builder.sphere(0,0,0,~0.31,0x4deffffc,12)
    @dial = builder.finish(3,true)
    @dial.instance(0,0,0)
    @dial.place(-19,~15.65,-~17.97)
    @dial.casts = false
    @dial.visible = false
    @scene.fragment(10,dir+"/enamel.fs")
    @scene.fragment(11,dir+"/orbits.fs")
    160.times ->(i)
      a = i*~0.03926990817
      b = (i+1)*~0.03926990817
      @mesh.tri([0,0,0],[~4.44*Math.cos(a),~4.44*Math.sin(a),0],[~4.44*Math.cos(b),~4.44*Math.sin(b),0],0xffffffff)
    @plate = builder.finish(10,false)
    @plate.place(-19,~15.65,-~18.10)
    @plate.ray_material(~0.11,~0.14,[~0.41,~0.92,~1.16],3,1,~0.27)
    @dial.ray_material(~0.42,~0.52,[1,~0.85,~0.65],0,-1)
    @dial.trace_casts = true
    @plate.casts = false
    @plate.local_caster = false
    @plate.visible = false
    @beam = Tureal:Light.new(38,[~98.0,~105.0,~118.0],~14.8,~22.5).place(-19,~15.65,-~2.0).aim(0,0,-1)
    # Twelve winding glass strips. They cross both each other and the
    # filter rims inside a single mesh, so center sorting is ambiguous.
    12.times ->(k)
      phase = k*~0.5235987756
      color = [0x50e8ff64,0xffbc5872,0xc3ebff4a][k%3]
      192.times ->(i)
        a = i*~0.03272492347
        b = (i+1)*~0.03272492347
        @mesh.quad(orbit(a,phase,0),orbit(b,phase,0),orbit(b,phase,1),orbit(a,phase,1),color)
    @bands = builder.finish(11,true)
    @bands.instance(0,0,0)
    @bands.place(-19,~15.65,-~15.3)
    @bands.coverage("blend",~0.5,true)
    @bands.ray_material(~0.4,~2.1)
    @bands.casts = false
    @bands.reflects = false
    @bands.probe_visible = false
    @bands.visible = false
    @mercury = Mercury.new(@scene,builder,dir)
    @second = Tureal:Light.new(38,[~58.0,~129.0,~175.0],~16.0,~25.0).place(-~21.5,~17.85,-~2.0).aim(0,0,-1)

    @lenses = []
    @shells = []
    @solid = true
    if @scene.hardware.available?()
      # Both options use the same front. The solid has a separately
      # curved rear surface and a skirt with outward winding.
      [false,true].each ->(closed)
        [-1,1].each ->(side)
          hue = side == -1 ? 0x28d9ee00 : 0xff662400
          128.times ->(i)
            a = ~6.28318530718*i / 128
            b = ~6.28318530718*((i+1)%128) / 128
            p = [Math.cos(a),Math.sin(a)]
            q = [Math.cos(b),Math.sin(b)]
            @mesh.tri([0,0,0],rim(p,~0.06975),rim(q,~0.06975),hue+54)
            39.times ->(k) band(p,q,(k+1)*~0.06975,(k+2)*~0.06975,hue+54)
            band(p,q,~2.79,~3.14,hue+112)
            band(p,q,~3.14,~3.25,hue+255)
            if closed
              @mesh.tri([0,0,-~0.46],back(q,~0.25),back(p,~0.25),hue+54)
              12.times ->(k)
                lo = (k+1)*~0.25
                hi = (k+2)*~0.25
                @mesh.quad(back(q,lo),back(q,hi),back(p,hi),back(p,lo),hue+54)
              @mesh.quad(rim(p,~3.25),back(p,~3.25),back(q,~3.25),rim(q,~3.25),hue+255)
          lens = builder.finish(9,false)
          lens.coverage("blend",~0.5,true)
          lens.visible = false
          lens.ray_material(~0.17,~0.19)
          lens.metal_deform(dir+"/flutes.metal",[1,side,closed ? 1 : 0,0])
          if closed
            @shells.push(lens)
          else
            @lenses.push(lens)
      @bands.metal_deform(dir+"/ribbons.metal",[1,0,0,0])
    @flexing = true

  -> back(p,r)
    [p[0]*r,p[1]*r,-~0.46]

  -> flex(enabled)
    return if @flexing == enabled
    @flexing = enabled
    @lenses.each_with_index ->(lens,i) lens.metal_controls([enabled ? 1 : 0,i == 0 ? -1 : 1,0,0])
    @shells.each_with_index ->(lens,i) lens.metal_controls([enabled ? 1 : 0,i == 0 ? -1 : 1,1,0])
    @bands.metal_controls([enabled ? 1 : 0,0,0,0])

  -> solid_lenses(enabled)
    return if @solid == enabled
    @solid = enabled
    configure_glass(@mode) if @mode >= 12

  -> orbit(a,phase,edge)
    r = ~4.8+~0.54*Math.sin(a*3+phase)+edge*(~0.019+~0.038*Math.cos(a*2+phase)**2)
    [r*Math.cos(a),~0.82*r*Math.sin(a),~1.8*Math.cos(a*3+phase)+~0.24*Math.sin(a)]

  -> rim(p,r)
    [p[0]*r,p[1]*r,0]

  -> band(p,q,lo,hi,color)
    @mesh.quad(rim(p,lo),rim(p,hi),rim(q,hi),rim(q,lo),color)

  -> select(mode)
    return if mode == @mode
    @mode = mode
    @dial.visible = mode != 0
    @plate.visible = mode != 0
    @bands.visible = mode == 6 || mode >= 11
    @mercury.select(mode >= 9,mode >= 10)
    @scene.weighted_transparency(mode == 6 || mode >= 9)
    @scene.cache_caustics = mode >= 5
    @scene.receiver_only = mode == 7
    @scene.offscreen_refraction = mode >= 3
    if mode >= 4
      @scene.reflection.room([-~21.2,~15.65,-~16.65],[-32,5,-~18.1,-6,29,-1],512)
      @scene.reflection.cached = true
    else
      @scene.reflection.enabled = false
    configure_glass(mode)

  -> configure_glass(mode)
    @optical = mode >= 12 ? (@solid ? @shells : @lenses) : @panes
    (@panes+@lenses+@shells).each ->(pane) pane.visible = false
    if mode >= 5
      @scene.caustics(@beam,@optical,~16.1,mode >= 9 ? 384 : 512,mode >= 12 ? ~9.8 : ~0.83,~0.36)
      @scene.add_caustic(@second,@optical,~16.1,320,mode >= 12 ? ~11.3 : ~1.05,~0.36) if mode >= 8
    else
      @scene.caustics(nil)
    @scene.transparency_layers(mode != 0 ? 2 : nil)
    @optical.each_with_index ->(pane,i)
      pane.visible = mode != 0
      index = mode >= 3 ? ~1.52 : ~1.0
      if mode == 0
        pane.clear_glass
      elsif mode == 1
        pane.glass(1,1,1)
      elsif mode >= 12 && @solid
        if i == 0
          pane.solid_glass(~0.048,~0.81,~0.99,index)
        else
          pane.solid_glass(~0.98,~0.37,~0.035,index)
      elsif i == 0
        pane.glass(~0.000002,~0.47,~1.0,index,~1.14)
      else
        pane.glass(~1.0,~0.014,~0.000001,index,~1.14)

  -> turn(t)
    @mercury.turn(t) if @mode >= 9
    @dial.pivot(0,0,0,0,0,1,@mode >= 4 ? ~0.0 : t*~0.209439510239)
    @bands.pivot(0,0,0,0,0,1,t*~0.21) if @bands.visible
    wave = Math.sin(t*~0.62831853)
    @optical.each_with_index ->(pane,i)
      sign = i == 0 ? -1 : 1
      pane.place(-19+sign*(~2.22+~0.68*wave),~15.63+sign*~0.3*wave,-~15.25+sign*~0.74*wave)
      pane.yaw = sign*(~0.39+~0.32*Math.cos(t*~0.62831853))

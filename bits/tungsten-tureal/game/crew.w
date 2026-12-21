use ../lib/scene
in Tidelight

# Articulated figures face local +Z. Each set of fittings is authored in
# bind space. The light and the marker follow the same joints as the mesh.
+ Mariner
  ro :node, :head, :rig, :feet, :grip

  -> new(scene,slot,@sailor)
    @m = scene.mesh
    @coat = @sailor ? 0x2478a5ff : 0xf57421ff
    @trim = @sailor ? 0xfff3daff : 0xffc137ff
    @cloth = @sailor ? 0xfc5632ff : 0x048681ff
    @skin = @sailor ? 0xb86c45ff : 0xf2a068ff
    @hair = @sailor ? 0x342134ff : 0x79302aff
    @ink = 0x18263aff
    @gold = 0xffc04aff
    @hide = 0x713f30ff
    @rig = Tureal:Rig.new
    @root = @rig.joint(-1,0,~0.30,0)
    @spine = @rig.joint(@root,0,~0.06,0)
    @head = @rig.joint(@spine,0,~0.24,0)
    @scarf = @rig.joint(@spine,-~0.12,~0.22,-~0.10)
    @feet = []
    @limbs = []
    [-1,1].each ->(side)
      hip = @rig.joint(@root,side*~0.073,0,0)
      knee = @rig.joint(hip,0,-~0.126,0)
      heel = @rig.joint(knee,0,-~0.119,0)
      shoulder = @rig.joint(@spine,side*~0.162,~0.15,0)
      elbow = @rig.joint(shoulder,0,-~0.13,0)
      grip = @rig.joint(elbow,0,-~0.13,0)
      @grip = grip if side == 1
      @limbs.push([hip,knee,heel,shoulder,elbow,grip])
      @feet.push(heel)
      limb(side,hip,knee,heel,shoulder,elbow,grip)
    costume()
    face()
    lantern_mesh() if !@sailor
    @m.upload(slot,true)
    @rig.bind
    stride()
    @node = scene.add(slot).bind_rig(@rig)
    @node.moving_caster = true
    @node.subject = true
    @node.scale = ~0.88 if @sailor
    move(~0.0,~0.0,~0.0)

  # Twelve-sided sections allow for oval cross-sections, overhangs and
  # sloping shoulders. The profile is [height, radius] from bottom to top.
  -> lathe(x,z,depth,profile,color)
    ring = nil
    profile.each ->(p)
      row = []
      12.times ->(i)
        a = (i+~0.5)*~0.5235987756
        row.push([x+Math.sin(a)*p[1],p[0],z+Math.cos(a)*p[1]*depth])
      if ring != nil
        12.times ->(i)
          j = (i+1)%12
          @m.quad(ring[i],ring[j],row[j],row[i],color)
      else
        12.times ->(i) @m.tri([x,p[0],z],row[(i+1)%12],row[i],color)
      ring = row
    12.times ->(i) @m.tri([x,profile.last[0],z],ring[i],ring[(i+1)%12],color)

  -> limb(side,hip,knee,heel,shoulder,elbow,grip)
    x = side*~0.073
    @m.weights(hip)
    lathe(x,0,~1.08,[[~0.146,~0.056],[~0.31,~0.070]],0x30435bff)
    @m.weights(knee)
    lathe(x,0,~1.1,[[~0.052,~0.053],[~0.19,~0.062]],@ink)
    @m.taper(x,~0.133,0,~0.065,~0.067,~0.034,10,@hide)
    @m.taper(x,~0.155,0,~0.068,~0.068,~0.009,10,@gold)
    @m.weights(heel)
    lathe(x,~0.032,~1.55,[[~0.0,~0.064],[~0.021,~0.068]],0x472a2bff)
    lathe(x,~0.032,~1.55,[[~0.021,~0.068],[~0.061,~0.065],[~0.082,~0.05]],@ink)
    x = side*~0.162
    @m.weights(shoulder)
    lathe(x,0,1,[[~0.351,~0.059],[~0.50,~0.073],[~0.54,~0.06],[~0.558,~0.026]],@coat)
    @m.weights(elbow)
    lathe(x,0,1,[[~0.26,~0.056],[~0.39,~0.063]],@coat)
    @m.taper(x,~0.275,0,~0.061,~0.061,~0.033,10,@trim)
    @m.taper(x,~0.265,0,~0.062,~0.062,~0.013,10,@ink)
    @m.weights(grip)
    lathe(x,0,~1.06,[[~0.196,~0.027],[~0.22,~0.05],[~0.26,~0.049],[~0.28,~0.029]],@hide)
    @m.block(x-side*~0.037,~0.228,~0.026,~0.036,~0.042,~0.042,0xa25a3bff)

  -> costume
    @m.weights(@root)
    lathe(0,0,~0.82,[[~0.242,~0.184],[~0.375,~0.145]],@coat)
    lathe(0,0,~0.82,[[~0.241,~0.186],[~0.264,~0.182]],@trim)
    @m.weights(@root,1,@spine,1)
    lathe(0,0,~0.85,[[~0.33,~0.161],[~0.384,~0.155]],@hide)
    @m.block(0,~0.333,~0.13,~0.074,~0.046,~0.021,@gold)
    @m.block(0,~0.342,~0.147,~0.05,~0.027,~0.008,@hide)
    @m.weights(@spine)
    lathe(0,0,~0.85,[[~0.349,~0.144],[~0.492,~0.168],[~0.554,~0.148],[~0.59,~0.09]],@coat)
    if @sailor
      lathe(0,0,~0.86,[[~0.435,~0.162],[~0.479,~0.17]],@trim)
    else
      [-1,1].each ->(side)
        x = side*~0.102
        @m.block(x,~0.385,~0.094,~0.031,~0.16,~0.03,@hide)
        @m.block(x,~0.445,~0.11,~0.035,~0.026,~0.018,@gold)
      @m.block(0,~0.365,-~0.16,~0.255,~0.215,~0.154,@hide)
      @m.block(0,~0.463,-~0.213,~0.263,~0.095,~0.065,0xb6653cff)
      @m.block(0,~0.428,-~0.249,~0.048,~0.053,~0.017,@gold)
      @m.taper(-~0.118,~0.382,-~0.182,~0.035,~0.035,~0.25,8,0xffeabcff)
      @m.taper(-~0.118,~0.589,-~0.182,~0.036,~0.036,~0.011,8,0xdb3427ff)
    3.times ->(i) @m.block(0,~0.397+~0.05*i,~0.129,~0.023,~0.023,~0.021,@gold)
    lathe(0,0,~0.89,[[~0.532,~0.16],[~0.566,~0.196],[~0.61,~0.18],[~0.632,~0.145]],@cloth)
    @m.weights(@scarf)
    @m.block(-~0.151,~0.544,-~0.194,~0.093,~0.048,~0.239,@cloth)
    @m.block(-~0.151,~0.541,-~0.281,~0.095,~0.054,~0.018,@trim)

  -> face
    @m.weights(@head)
    lathe(0,~0.009,~0.93,[[~0.583,~0.095],[~0.626,~0.155],[~0.705,~0.171],[~0.791,~0.16],[~0.84,~0.1]],@skin)
    lathe(0,-~0.046,~0.83,[[~0.575,~0.14],[~0.71,~0.179],[~0.813,~0.166]],@hair)
    [-1,1].each ->(side)
      @m.taper(side*~0.16,~0.636,0,~0.036,~0.036,~0.06,8,@skin)
      @m.block(side*~0.143,~0.674,~0.066,~0.043,~0.105,~0.055,@hair)
      @m.block(side*~0.062,~0.674,~0.149,~0.03,~0.043,~0.021,@ink)
      @m.block(side*~0.062,~0.699,~0.161,~0.012,~0.012,~0.007,0xfff6e1ff)
      @m.block(side*~0.067,~0.729,~0.142,~0.053,~0.014,~0.022,@hair)
      @m.block(side*~0.094,~0.651,~0.13,~0.04,~0.014,~0.018,@sailor ? 0xa4523cff : 0xe66a49ff)
    @m.block(0,~0.655,~0.152,~0.041,~0.034,~0.032,@skin)
    @m.block(0,~0.629,~0.149,~0.049,~0.011,~0.009,@hair)
    if @sailor
      lathe(0,0,1,[[~0.76,~0.195],[~0.838,~0.19]],@trim)
      lathe(0,0,1,[[~0.838,~0.181],[~0.9,~0.12],[~0.915,~0.07]],0x325480ff)
      @m.taper(0,~0.9,0,~0.044,~0.038,~0.038,9,@cloth)
      @m.block(0,~0.776,~0.187,~0.054,~0.044,~0.02,@ink)
    else
      lathe(0,0,~0.97,[[~0.749,~0.284],[~0.768,~0.29],[~0.81,~0.194]],@trim)
      lathe(0,0,1,[[~0.79,~0.193],[~0.901,~0.173],[~0.935,~0.119]],0xffb020ff)
      lathe(0,0,1,[[~0.805,~0.197],[~0.841,~0.191]],0x763b2bff)
      @m.block(0,~0.795,~0.179,~0.066,~0.057,~0.029,@gold)
      @m.block(0,~0.806,~0.199,~0.04,~0.033,~0.009,@cloth)

  -> lantern_mesh
    @m.weights(@grip)
    x = ~0.162
    @m.taper(x,~0.053,0,~0.074,~0.075,~0.026,8,@ink)
    @m.taper(x,~0.079,0,~0.061,~0.061,~0.10,8,0xfff8a5ff)
    @m.taper(x,~0.179,0,~0.077,~0.039,~0.03,8,@ink)
    @m.taper(x,~0.209,0,~0.023,~0.023,~0.03,8,@gold)
    4.times ->(i)
      a = i*~1.57079632679+~0.7854
      @m.taper(x+~0.063*Math.cos(a),~0.07,~0.063*Math.sin(a),~0.008,~0.008,~0.11,5,@hide)

  -> lantern
    @node.socket(@grip,0,-~0.121,0)

  -> angles(clip,id,values)
    keys = []
    values.each ->(angle) keys.push(Tureal:Affine.angles(angle,0,0))
    clip.track(id,"rotation",[0,~0.25,~0.5,~0.75,1],keys)

  -> stride
    clip = Tureal:Clip.new("Stride")
    # Heel strike, stance, toe off, swing. The other side is half a cycle ahead.
    @limbs.each_with_index ->(leg,i)
      angles(clip,leg[0],i == 0 ? [-~0.68,-~0.15,~0.62,-~0.70,-~0.68] : [~0.62,-~0.70,-~0.68,-~0.15,~0.62])
      angles(clip,leg[1],i == 0 ? [~0.1,~0.30,~0.36,~1.23,~0.1] : [~0.36,~1.23,~0.1,~0.30,~0.36])
      angles(clip,leg[2],i == 0 ? [~0.5,-~0.15,-~0.54,-~0.18,~0.5] : [-~0.54,-~0.18,~0.5,-~0.15,-~0.54])
    @rig.clips.push(clip)

  -> move(time,phase,pace)
    p = Tureal:Pose.new(@rig).mix(@rig.clips[0],phase,pace)
    breath = Math.sin(time*~2.7)
    swing = Math.cos(phase*~6.2831853)*pace
    p.rotate(@spine,~0.17*pace+~0.026*breath,-swing*~0.17)
    p.rotate(@head,-~0.12*pace+~0.04*breath,Math.sin(time*~1.5)*~0.24*(1-pace)+~0.11*swing)
    p.rotate(@scarf,~0.11+~0.48*pace+~0.11*Math.sin(time*~5.7),~0.26,0)
    @limbs.each_with_index ->(arm,i)
      side = i*2-1
      held = i == 1 && !@sailor
      pitch = held ? -~0.38+~0.18*swing : -side*~0.79*swing+~0.06*breath
      bend = held ? -~1.13 : -~0.24-~0.45*pace
      p.rotate(arm[3],pitch,held ? ~0.41 : 0,side*~0.21)
      p.rotate(arm[4],bend)
      # Counter-rotate the wrist so the lamp hangs below the handle.
      if held
        upper = Tureal:Affine.product(p.local[@spine][1],p.local[arm[3]][1])
        q = Tureal:Affine.product(upper,p.local[arm[4]][1])
        p.local[arm[5]][1] = [-q[0],-q[1],-q[2],q[3]]
    p.update
    # Find the supporting toe or heel using the skinned boot transforms.
    bottom = ~1.0
    @feet.each ->(foot)
      bottom = [bottom,p.socket(foot,0,-~0.055,-~0.064)[1],p.socket(foot,0,-~0.055,~0.128)[1]].min
    p.local[@root][0] = [0,~0.30-bottom,0]
    @node.skin(p.update)

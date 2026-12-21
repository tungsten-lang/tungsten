use prop
in Tidelight

# Local origins are at the waterline or ground plane. The front faces +Z.
+ Dockyard
  -> new(@m)

  -> build
    mill()
    @m.upload(140,true)
    rotor()
    @m.upload(145,true)
    boathouse()
    @m.upload(141,true)
    camp()
    @m.upload(142,true)
    buoy()
    @m.upload(143,true)
    @m.block(0,0,0,~0.5,~0.5,~0.5,0xdd3a80ff)
    @m.upload(144,true)
    pennant()
    @m.upload(149,true)
    distant()

  # The rigid foot and mast remain pickable throughout the wave.
  -> pennant
    @m.taper(0,0,0,~0.137,~0.092,~0.13,8,0x275065ff)
    @m.taper(0,~0.13,0,~0.092,~0.058,~0.05,8,0xe9a241ff)
    @m.taper(0,~0.18,0,~0.034,~0.022,~1.21,12,0x734336ff)
    @m.taper(0,~1.39,0,~0.062,~0.032,~0.106,8,0xf5b039ff)
    24.times ->(i)
      a = ~0.02+~0.027*i
      b = a+~0.027
      12.times ->(j)
        next if i >= 18 && (2*j-11).abs < (i-17)*2
        lo = ~0.946+~0.033*j
        hi = lo+~0.033
        paint = 0xd73439ff
        paint = 0xffbc39ff if i < 2 || j == 0 || j == 11
        paint = 0xfff1c4ff if (i-9).abs+(j-~5.5).abs <= 4
        paint = 0x177682ff if (i-9).abs+(j-~5.5).abs <= 2
        p = [a,lo,0]
        q = [b,lo,0]
        r = [b,hi,0]
        s = [a,hi,0]
        @m.quad(p,q,r,s,paint)
        @m.quad(s,r,q,p,paint)

  # At less than 20 pixels per tile, keep the silhouettes and major color
  # regions. The sails remain a separate, animated, pickable mesh.
  -> distant
    @m.taper(0,0,0,~0.32,~0.21,~1.04,6,0xffe4baff)
    @m.taper(0,~1.04,0,~0.29,0,~0.35,6,0x485875ff)
    @m.upload(150,true)
    @m.block(0,~0.16,0,~0.88,~0.09,~0.99,0xd4a163ff)
    @m.block(0,~0.25,-~0.12,~0.71,~0.39,~0.63,0xb94b3cff)
    ridge(~0.435,~0.64,~0.93,-~0.52,~0.27,0x314459ff,0xb94b3cff)
    @m.upload(151,true)
    ridge(~0.37,~0.02,~0.56,-~0.34,~0.26,0xffb143ff,0xe17a3cff)
    @m.tri([-~0.22,0,~0.27],[~0.22,0,~0.27],[0,~0.47,~0.27],0x604039ff)
    @m.upload(152,true)
    @m.taper(0,0,0,~0.23,~0.22,~0.17,5,0xc9392fff)
    @m.taper(0,~0.17,0,~0.23,~0.09,~0.12,5,0xfff4d3ff)
    @m.taper(0,~0.29,0,~0.075,~0.06,~0.39,4,0xda4234ff)
    @m.upload(153,true)
    4.times ->(i)
      a = ~0.55 + ~1.570796327*i
      sail(Math.cos(a),Math.sin(a),~0.0,~0.64,~0.145,~0.39,0xffefc9ff)
    @m.upload(155,true)

  -> .detail(node,key,rotor = false)
    if key == "mill" || key == "jetty" || key == "camp" || key == "buoy"
      node.lod(rotor ? 155 : 150+Prop.builtins.index(key),20)

  -> mill
    @m.taper(0,0,0,~0.35,~0.30,~0.22,10,0x61545aff)
    @m.taper(0,~0.2,0,~0.30,~0.205,~0.85,10,0xffe4baff)
    @m.taper(0,~1.04,0,~0.29,~0.025,~0.35,10,0x485875ff)
    @m.block(0,~0.02,~0.293,~0.14,~0.34,~0.07,0x804938ff)
    @m.block(~0.244,~0.56,0,~0.03,~0.16,~0.105,0x24435aff)
    @m.block(0,~0.88,~0.29,~0.095,~0.095,~0.32,0x5c403bff)

  -> rotor
    # Four double-sided canvas sails and contrasting wooden spars.
    4.times ->(i)
      a = ~0.55 + ~1.570796327*i
      co = Math.cos(a)
      si = Math.sin(a)
      sail(co,si,~0.13,~0.62,~0.13,~0.385,0xffefc9ff)
      sail(co,si,~0.0,~0.66,~0.032,~0.40,0x974938ff)
      sail(co,si,~0.54,~0.60,~0.13,~0.39,0xef6e3fff)
    @m.block(0,~0.85,~0.421,~0.14,~0.14,~0.075,0xffbc49ff)

  -> sail(co,si,start,stop,w,z,color)
    a = [co*start,~0.92+si*start,z]
    b = [co*stop,~0.92+si*stop,z]
    c = [co*stop-si*w,~0.92+si*stop+co*w,z]
    d = [co*start-si*w,~0.92+si*start+co*w,z]
    @m.quad(a,b,c,d,color)
    @m.quad(d,c,b,a,color)

  -> boathouse
    [-~0.35,~0.35].each ->(x)
      [-~0.41,~0.41].each ->(z)
        @m.taper(x,0,z,~0.06,~0.055,~0.36,7,0x694738ff)
    7.times ->(j)
      @m.block(0,~0.19,j*~0.145 - ~0.435,~0.88,~0.06,~0.135,j%2 == 0 ? 0xd4a163ff : 0xbe8550ff)
    @m.block(0,~0.25,-~0.12,~0.71,~0.38,~0.63,0xb94b3cff)
    @m.block(0,~0.25,~0.20,~0.43,~0.32,~0.02,0x613c3bff)
    @m.block(0,~0.25,~0.22,~0.03,~0.32,~0.02,0xd2996bff)
    2.times ->(j)
      @m.block(~0.36,~0.4,~0.04-j*~0.27,~0.02,~0.145,~0.13,0xb6ece7ff)
    @m.block(0,~0.61,-~0.12,~0.78,~0.055,~0.70,0xffdfacff)
    ridge(~0.435,~0.64,~0.93,-~0.52,~0.27,0x314459ff,0xb94b3cff)

  -> camp
    ridge(~0.37,~0.02,~0.56,-~0.34,~0.26,0xffb143ff,0xe17a3cff)
    @m.tri([-~0.22,0,~0.27],[~0.22,0,~0.27],[0,~0.47,~0.27],0x604039ff)
    @m.taper(0,0,~0.31,~0.019,~0.018,~0.61,5,0x634d3aff)
    @m.block(-~0.28,0,~0.36,~0.19,~0.16,~0.15,0x86593fff)
    @m.block(-~0.28,~0.16,~0.36,~0.215,~0.03,~0.17,0xbd8d5aff)
    @m.taper(~0.33,0,~0.38,~0.055,~0.055,~0.13,6,0xf85c2eff)
    @m.taper(~0.33,~0.13,~0.38,~0.053,~0.049,~0.08,6,0xffed8bff)

  -> ridge(w,y,h,back,front,color,wall)
    a = [-w,y,back]
    b = [w,y,back]
    c = [0,h,back]
    d = [-w,y,front]
    e = [w,y,front]
    f = [0,h,front]
    @m.quad(a,d,f,c,color)
    @m.quad(c,f,e,b,color)
    @m.tri(a,c,b,wall)
    @m.tri(d,e,f,wall)

  -> buoy
    @m.taper(0,0,0,~0.22,~0.23,~0.11,10,0xc9392fff)
    @m.taper(0,~0.11,0,~0.23,~0.08,~0.12,10,0xfff4d3ff)
    @m.taper(0,~0.23,0,~0.08,~0.05,~0.27,8,0xda4234ff)
    @m.taper(0,~0.5,0,~0.11,~0.11,~0.04,8,0x334558ff)
    @m.taper(0,~0.54,0,~0.072,~0.072,~0.11,8,0xffda6aff)
    @m.taper(0,~0.65,0,~0.10,0,~0.09,8,0xee5536ff)

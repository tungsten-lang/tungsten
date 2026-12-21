in Tidelight

+ RescueCoast
  -> new(@m)

  # The tops of the refuge platforms stay level with the walking surface
  # when the sea covers the rest of the bar.
  -> sandbar(x,z,i,known,high)
    if !high
      @m.block(x,0,z,~1.0,~0.07,~1.0,known ? 0xe7a958ff : 0x59737eff)
      @m.block(x,~0.07,z,~0.98,~0.05,~0.98,known ? 0xffdb85ff : 0x82989fff)
      5.times ->(j)
        a = x + Math.sin(i*5+j*21)*~0.4
        b = z + Math.cos(i*7+j*19)*~0.4
        @m.taper(a,~0.12,b,~0.06,~0.034,~0.043,6,known ? 0xfff0bbff : 0x78878aff)
    else
      4.times ->(j)
        @m.block(x,~0.058,z-~0.25+j*~0.16,~0.71,~0.062,~0.148,known ? 0x946042ff : 0x46596fff)
    [-~0.36,~0.36].each ->(offset)
      a = x + offset
      b = z - offset
      @m.taper(a,0,b,~0.049,~0.048,~0.45,7,0x664536ff)
      @m.taper(a,~0.45,b,~0.05,~0.05,~0.065,7,known ? 0xfff1d2ff : 0x6e818cff)
      @m.taper(a,~0.515,b,~0.05,~0.05,~0.069,7,known ? 0xd63729ff : 0x4e6778ff)

  -> camp(x,y,z,used)
    a = x - ~0.26
    b = z - ~0.19
    @m.taper(a,y,b,~0.05,~0.026,~1.28,7,0x53382fff)
    @m.block(a,y+~0.82,b,~0.16,~0.11,~0.13,0x8d7252ff)
    @m.block(a,y+~0.95,b,~0.05,~0.22,~0.05,0xffde86ff)
    @m.block(x+~0.29,y,z-~0.15,~0.29,~0.23,~0.3,0xa0613fff)
    @m.block(x+~0.29,y+~0.23,z-~0.15,~0.31,~0.045,~0.32,0xebae6cff)
    if !used
      3.times ->(j)
        @m.block(a+~0.26,y+~0.97+j*~0.1,b,~0.46,~0.101,~0.035,j == 1 ? 0xfff4d7ff : 0xfc473aff)
      sailor(x-~0.13,y,z+~0.19)

  -> sailor(x,y,z)
    [-~0.072,~0.072].each ->(dx)
      @m.block(x+dx,y,z,~0.114,~0.14,~0.17,0x1b344bff)
    @m.taper(x,y+~0.12,z,~0.17,~0.18,~0.25,9,0x276d9dff)
    @m.taper(x,y+~0.26,z,~0.182,~0.18,~0.05,9,0xf4ebd5ff)
    @m.taper(x,y+~0.35,z,~0.19,~0.19,~0.07,9,0xff6241ff)
    @m.taper(x,y+~0.42,z,~0.134,~0.152,~0.15,9,0xb16e45ff)
    @m.taper(x,y+~0.57,z,~0.19,~0.19,~0.07,10,0xfff4d9ff)
    @m.taper(x,y+~0.64,z,~0.14,~0.12,~0.065,10,0x31557aff)

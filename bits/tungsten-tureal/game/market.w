in Tidelight

# A folded canvas stall. A sold-out trader shutters the counter and
# lowers the prism, giving a persistent cue even with the HUD hidden.
+ Market
  -> .draw(m,x,y,z,sold,far)
    oak = 0x774338ff
    trim = 0xefad53ff
    cloth = sold ? 0x57737aff : 0xe64f68ff
    sail = sold ? 0x9ba3a0ff : 0xffda94ff
    m.block(x,y,z,~0.91,~0.085,~0.78,oak)
    m.block(x,y+~0.085,z+~0.19,~0.79,~0.268,~0.26,0xc96938ff)
    m.block(x,y+~0.354,z+~0.19,~0.84,~0.043,~0.31,trim)
    [-1,1].each ->(side)
      a = x+side*~0.37
      m.block(a,y,z-~0.29,~0.049,~0.87,~0.049,oak)
      m.block(a,y,z+~0.22,~0.043,~0.697,~0.043,oak)
      if !far
        m.block(a,y+~0.57,z+~0.22,~0.061,~0.058,~0.061,trim)
        m.taper(a,y+~0.868,z-~0.29,~0.046,~0.012,~0.135,6,trim)
    7.times ->(j)
      tint = j%2 == 1 ? sail : cloth
      a = x-~0.49+j*~0.14
      b = a+~0.14
      # A high ridge at the rear and a scalloped valance over the street.
      m.quad([a,y+~0.75,z-~0.43],[a,y+~0.92,z-~0.21],[b,y+~0.92,z-~0.21],[b,y+~0.75,z-~0.43],tint)
      m.quad([a,y+~0.92,z-~0.21],[a,y+~0.68,z+~0.43],[b,y+~0.68,z+~0.43],[b,y+~0.92,z-~0.21],tint)
      m.tri([a,y+~0.68,z+~0.43],[a+~0.07,y+~0.55,z+~0.436],[b,y+~0.68,z+~0.43],tint)
    if sold
      m.block(x,y+~0.39,z+~0.21,~0.72,~0.29,~0.036,oak)
    else
      m.taper(x,y+~0.461,z+~0.367,0,~0.104,~0.143,5,0x59ffeffd)
      m.taper(x,y+~0.604,z+~0.367,~0.104,0,~0.091,5,0x45e8e0fd)
    return if far
    m.block(x,y+~0.828,z-~0.31,~0.96,~0.048,~0.047,trim)
    m.block(x,y+~0.651,z+~0.376,~0.968,~0.031,~0.031,oak)
    m.block(x,y+~0.14,z+~0.326,~0.72,~0.139,~0.018,cloth)
    [-1,1].each ->(side)
      a = x+side*~0.391
      m.taper(a,y+~0.423,z+~0.296,~0.036,~0.065,~0.116,6,sold ? oak : 0xffce55fa)
      m.taper(a,y+~0.539,z+~0.296,~0.071,~0.026,~0.039,6,oak)
      3.times ->(n)
        m.taper(x+side*(~0.149+~0.076*n),y+~0.398,z+~0.206,~0.052,~0.049,~0.045+n*~0.02,7,side == 1 ? 0x32bfaeff : 0xff944aff)

in Platte

# Model units are fractions of a hex radius. Use a shared draft for each
# parcel so clearing a field or founding a town only replaces that parcel.
+ Miniatures
  -> new(@m)
    @bark = 0x72442aff
    @oak = 0xab653aff
    @iron = 0x38414aff
    @linen = 0xffedbfff
    @brick = 0xb94127ff

  -> fir(x,y,z,h,k)
    @m.taper(x,y,z,h*~0.052,h*~0.025,h*~0.63,5,@bark)
    colors = [[0x174835ff,0x206047ff,0x398858ff],[0x235553ff,0x317065ff,0x519671ff],[0x405a29ff,0x577b30ff,0x80a82fff]]
    3.times ->(j)
      @m.taper(x,y+h*(~0.17+j*~0.215),z,h*(~0.295-j*~0.052),0,h*~0.50,7,colors[k%3][j])

  -> cottonwood(x,y,z,h,k)
    @m.taper(x,y,z,h*~0.082,h*~0.036,h*~0.69,6,@bark)
    crown = [0xde8b22ff,0xdeaa31ff,0x91ab32ff][k%3]
    [-1,1].each ->(u)
      @m.taper(x+h*~0.14*u,y+h*(~0.36+u*~0.05),z,~0.12*h,~0.28*h,~0.23*h,6,0xb57826ff)
      @m.taper(x+h*~0.14*u,y+h*(~0.59+u*~0.05),z,~0.28*h,~0.1*h,~0.24*h,6,crown)
    @m.taper(x,y+h*~0.72,z,~0.245*h,~0.10*h,~0.26*h,6,k%3 == 2 ? 0xdacc49ff : 0xffca53ff)

  -> boulder(x,y,z,h)
    @m.taper(x,y,z,h*~0.75,h*~0.62,h*~0.49,6,0x75645bff)
    @m.taper(x,y+h*~0.49,z,h*~0.65,h*~0.34,h*~0.43,6,0xa89276ff)
    @m.taper(x,y+h*~0.92,z,h*~0.34,0,h*~0.13,6,0xd3bc93ff)

  -> banner(x,y,z,h,color)
    @m.block(x,y,z,~0.025,h,~0.025,@bark)
    @m.taper(x,y+h,z,~0.034,0,~0.073,6,0xe6a536ff)
    @m.block(x+~0.145,y+h-~0.2,z,~0.29,~0.18,~0.015,color)
    @m.block(x+~0.05,y+h-~0.2,z,~0.025,~0.18,~0.019,@linen)

  -> cabin(x,y,z,s,color,roof)
    w = ~0.34*s
    d = ~0.245*s
    e = y+~0.43*s
    top = e+~0.23*s
    @m.block(x,y,z,w*2,s*~0.43,d*2,color)
    @m.block(x,y,z,~0.71*s,~0.065*s,~0.53*s,0x7d6652ff)
    @m.block(x+w*~0.32,e-~0.04*s,z-d*~0.5,s*~0.1,s*~0.35,s*~0.1,@bark)
    @m.block(x+w*~0.32,e+~0.26*s,z-d*~0.5,s*~0.13,s*~0.06,s*~0.13,@brick)
    @m.block(x,y,z+d,s*~0.145,s*~0.32,~0.028,@bark)
    @m.block(x,y+s*~0.29,z+d,s*~0.19,s*~0.042,~0.04,@linen)
    @m.tri([x-w,e,z+d],[x+w,e,z+d],[x,top,z+d],color)
    @m.tri([x+w,e,z-d],[x-w,e,z-d],[x,top,z-d],color)
    [-1,1].each ->(sign)
      edge = x+sign*w*~1.14
      a = z+sign*d*~1.25
      b = z-sign*d*~1.25
      @m.quad([x,top,a],[edge,e-~0.03*s,a],[edge,e-~0.03*s,b],[x,top,b],roof)
      @m.block(edge,e-~0.065*s,z,s*~0.025,s*~0.043,d*~2.5,@bark)
      @m.block(x+w*~0.64*sign,y+s*~0.165,z+d,s*~0.142,s*~0.159,~0.02,@linen)
      @m.block(x+w*~0.64*sign,y+s*~0.187,z+d,s*~0.093,s*~0.11,~0.03,0x315161ff)
      @m.block(x+w*sign,y+s*~0.16,z,s*~0.034,s*~0.17,s*~0.16,0x3f5560ff)
      @m.block(x+w*sign,y,z+d*~0.96,s*~0.047,s*~0.43,s*~0.046,@linen)
    @m.block(x,top-~0.023*s,z,~0.052*s,~0.044*s,d*~2.51,@bark)

  -> fence(x,y,z)
    5.times ->(j) @m.block(x+j*~0.22,y,z,~0.035,~0.21,~0.038,@bark)
    @m.block(x+~0.44,y+~0.125,z,~0.95,~0.04,~0.039,0xe0a967ff)

  -> wheel(x,y,z,r)
    12.times ->(j)
      a = j*~0.5235987756
      b = a+~0.5235987756
      u = Math.cos(a)*r
      v = Math.sin(a)*r
      p = Math.cos(b)*r
      q = Math.sin(b)*r
      @m.quad([x+u,y+v,z],[x+p,y+q,z],[x+p*~0.76,y+q*~0.76,z],[x+u*~0.76,y+v*~0.76,z],@iron)
      @m.tri([x,y,z],[x+u,y+v,z],[x+u-v*~0.12,y+v+u*~0.12,z],@oak) if j%2 == 0
    @m.block(x,y-~0.032,z,~0.067,~0.064,~0.044,@bark)

  -> wagon(x,y,z,s)
    @m.block(x,y+~0.145*s,z,~0.82*s,~0.17*s,~0.42*s,@oak)
    @m.block(x,y+~0.265*s,z,~0.845*s,~0.048*s,~0.44*s,@bark)
    @m.block(x+~0.53*s,y+~0.16*s,z,~0.50*s,~0.035*s,~0.047*s,@bark)
    [-1,1].each ->(side)
      wheel(x+~0.276*s*side,y+~0.158*s,z+~0.24*s,~0.16*s)
      wheel(x+~0.276*s*side,y+~0.158*s,z-~0.24*s,~0.16*s)
    # Rounded canvas hood and five dark seams over the bows.
    10.times ->(j)
      a = j*~0.31415926536
      b = a+~0.31415926536
      u = z+Math.cos(a)*~0.227*s
      v = y+(~0.31+Math.sin(a)*~0.356)*s
      p = z+Math.cos(b)*~0.227*s
      q = y+(~0.31+Math.sin(b)*~0.356)*s
      l = x-~0.414*s
      r = x+~0.414*s
      @m.quad([l,v,u],[r,v,u],[r,q,p],[l,q,p],@linen)
      @m.tri([r,y+~0.311*s,z],[r,q,p],[r,v,u],j == 0 || j == 9 ? @linen : 0x654732ff)
      @m.tri([l,y+~0.311*s,z],[l,v,u],[l,q,p],@linen)
      5.times ->(k)
        t = l+k*~0.20*s
        @m.quad([t,v+~0.004,u],[t+~0.016,v+~0.004,u],[t+~0.016,q+~0.004,p],[t,q+~0.004,p],0xc99b62ff)

  -> settler(x,y,z,c)
    @m.block(x,y,z,~0.067,~0.115,~0.065,@iron)
    @m.taper(x,y+~0.068,z,~0.066,~0.048,~0.13,7,c)
    @m.block(x,y+~0.195,z,~0.08,~0.092,~0.08,0xe8ae76ff)
    @m.taper(x,y+~0.27,z,~0.094,~0.091,~0.014,8,0x684025ff)
    @m.taper(x,y+~0.28,z,~0.053,~0.044,~0.052,8,0xb38043ff)

  -> works(plot,x,y,z)
    case plot
    when "Town"
      cabin(x-~0.16,y,z-~0.19,~1.22,0xf4d28dff,@brick)
      cabin(x+~0.45,y,z+~0.06,~0.62,@linen,@iron)
      banner(x-~0.58,y,z+~0.04,~1.2,0x207773ff)
      fence(x-~0.41,y,z+~0.48)
    when "Cottage"
      cabin(x-~0.19,y,z,~0.91,0xf6d19bff,0xbd4f25ff)
      cabin(x+~0.34,y,z-~0.09,~0.68,0xb15b28ff,0x5a3e30ff)
      cottonwood(x+~0.36,y,z+~0.36,~0.49,1)
      fence(x-~0.4,y,z+~0.49)
    when "Farm"
      @m.block(x,y,z,~1.19,~0.046,~1.04,0xaa6736ff)
      9.times ->(j)
        @m.block(x-~0.52+j*~0.13,y+~0.04,z,~0.092,~0.075,~1.0,j%3 == 0 ? 0xf4b934ff : 0xffda57ff)
      fence(x-~0.43,y,z+~0.524)
      cabin(x-~0.35,y+~0.095,z-~0.23,~0.68,0xb9361aff,0x594837ff)
    when "Mill"
      cabin(x-~0.265,y,z+~0.03,~0.88,0xdeb58bff,0x23736dff)
      4.times ->(k)
        @m.taper(x-~0.37+k*~0.17,y,z+~0.47,~0.083,~0.064,~0.19,8,0xfce2a9ff)
      # Raised mill, sails on the south face.
      @m.taper(x+~0.24,y,z-~0.21,~0.19,~0.106,~0.63,8,@linen)
      @m.taper(x+~0.24,y+~0.63,z-~0.21,~0.17,0,~0.188,8,@brick)
      4.times ->(j)
        a = j*~1.5707963268+~0.65
        u = Math.cos(a)
        v = Math.sin(a)
        cx = x+~0.24
        cy = y+~0.54
        @m.quad([cx,cy,z],[cx+u*~0.355,cy+v*~0.355,z],[cx+u*~0.355-v*~0.075,cy+v*~0.355+u*~0.075,z],[cx-v*~0.036,cy+u*~0.036,z],@linen)
      @m.block(x+~0.19,y+~0.49,z-~0.025,~0.1,~0.10,~0.08,@brick)
    when "Logging camp"
      fir(x-~0.35,y,z-~0.31,~1.02,0)
      fir(x+~0.27,y,z-~0.42,~0.8,1)
      cabin(x-~0.24,y,z+~0.06,~0.68,@oak,@iron)
      3.times ->(j)
        @m.block(x+~0.32,y,z+j*~0.125,~0.56,~0.117,~0.113,@bark)
        @m.block(x+~0.6,y+~0.01,z+j*~0.125,~0.024,~0.10,~0.1,0xffcc79ff)
    when "Iron pit"
      boulder(x,y,z-~0.21,~0.81)
      @m.block(x-~0.18,y,z+~0.23,~0.36,~0.31,~0.18,0x272321ff)
      [-1,1].each ->(u)
        @m.block(x-~0.18+u*~0.192,y,z+~0.32,~0.061,~0.39,~0.085,@oak)
        @m.block(x-~0.18+u*~0.086,y,z+~0.476,~0.021,~0.04,~0.36,@iron)
      @m.block(x-~0.18,y+~0.34,z+~0.32,~0.51,~0.082,~0.12,@oak)
    when "Forge"
      cabin(x,y,z,~1.06,@brick,0x394444ff)
      @m.taper(x-~0.29,y,z+~0.14,~0.13,~0.08,~0.96,6,0x793e2dff)
      @m.taper(x-~0.29,y+~0.89,z+~0.14,~0.108,~0.108,~0.09,6,@iron)
      @m.block(x,y+~0.02,z+~0.268,~0.104,~0.23,~0.04,0xff8b12ff)
      boulder(x+~0.42,y,z+~0.19,~0.27)

  -> fort(x,y,z,rival)
    cabin(x-~0.17,y,z-~0.17,~1.05,rival ? @brick : @linen,rival ? @iron : @brick)
    cabin(x+~0.33,y,z+~0.14,~0.76,@oak,0x5e4231ff)
    6.times ->(j)
      @m.block(x-~0.55+j*~0.192,y,z+~0.452,~0.177,~0.27,~0.067,@oak) if j != 2
      @m.block(x+~0.56,y,z-~0.42+j*~0.174,~0.061,~0.27,~0.161,@bark)
    banner(x+~0.26,y,z-~0.36,~1.17,rival ? @brick : 0x215c79ff)

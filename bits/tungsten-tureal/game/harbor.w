in Tidelight

# The cottage occupies the back of the cell. Its door faces +Z, leaving
# room in front for the keeper and any returning crew.
+ Harbor
  -> new(@m)
    @oak = 0x62392bff
    @paint = 0xffebbcff
    @sea = 0x17526aff
    @frame = 0x3c3040ff

  -> window(x,y,z,dx,dz)
    # One set of fittings for all four walls.
    [-1,1].each ->(side)
      @m.block(x+dz*side*~0.089,y,z+dx*side*~0.089,dx == 0 ? ~0.041 : ~0.025,~0.178,dz == 0 ? ~0.041 : ~0.025,@sea)
    @m.block(x,y,z,dx == 0 ? ~0.137 : ~0.023,~0.174,dz == 0 ? ~0.137 : ~0.023,0x376376fe)
    @m.block(x+dx*~0.015,y,z+dz*~0.015,dx == 0 ? ~0.012 : ~0.017,~0.179,dz == 0 ? ~0.012 : ~0.017,@paint)
    [~0.0,~0.093,~0.171].each ->(h)
      @m.block(x+dx*~0.015,y+h,z+dz*~0.015,dx == 0 ? ~0.155 : ~0.023,~0.012,dz == 0 ? ~0.155 : ~0.023,@paint)
    @m.block(x,y-~0.022,z,dx == 0 ? ~0.181 : ~0.061,~0.022,dz == 0 ? ~0.181 : ~0.061,@oak)

  -> roof(x,y,z)
    left = x-~0.403
    right = x+~0.403
    [-1,1].each ->(side)
      gable = x+side*~0.344
      a = [gable,y,z-~0.298]
      b = [gable,y+~0.312,z]
      c = [gable,y,z+~0.298]
      if side == 1
        @m.tri(a,b,c,@paint)
      else
        @m.tri(c,b,a,@paint)
      @m.block(gable,y+~0.075,z,~0.027,~0.104,~0.11,@sea)
      @m.block(gable,y+~0.115,z,~0.03,~0.013,~0.11,@paint)
      @m.block(x,y-~0.039,z+side*~0.346,~0.826,~0.043,~0.052,@oak)
      7.times ->(j)
        low = y+j*~0.048
        high = low+~0.048
        u = z+side*(7-j)*~0.05
        v = z+side*(6-j)*~0.05
        l = side == 1 ? left : right
        r = side == 1 ? right : left
        # Overlapping ceramic courses and shaded drip edges.
        @m.quad([l,low,u],[r,low,u],[r,high,v],[l,high,v],j%2 == 0 ? 0xe66137ff : 0xd34928ff)
        @m.quad([l,low-~0.015,u],[r,low-~0.015,u],[r,low,u],[l,low,u],0x9f3823ff)
        8.times ->(k)
          px = l+side*(k+~0.5)*~0.1
          @m.quad([px,low+~0.001,u],[px+side*~0.008,low+~0.001,u],[px+side*~0.008,high+~0.001,v],[px,high+~0.001,v],0xf08549ff)
      [-1,1].each ->(end_side)
        q = x+~0.395*end_side
        a = [q,y-~0.041,z+side*~0.37]
        b = [q,y+~0.311,z]
        c = [q,y+~0.363,z]
        d = [q,y+~0.011,z+side*~0.37]
        @m.quad(a,b,c,d,@paint)
        @m.quad(d,c,b,a,@paint)
    @m.block(x,y+~0.322,z,~0.837,~0.042,~0.064,0xc9472bff)

  -> flag(x,y,z)
    @m.taper(x,y,z,~0.036,~0.018,~1.38,9,@oak)
    @m.taper(x,y+~1.38,z,~0.042,~0.024,~0.061,9,0xf6bd55ff)
    @m.taper(x,y,z,~0.076,~0.056,~0.108,8,@frame)
    12.times ->(j)
      a = x+~0.04*j
      b = a+~0.04
      top = y+~1.326-j*~0.005
      h = j > 7 ? ~0.126-(j-7)*~0.015 : ~0.126
      next_h = j >= 7 ? ~0.126-(j-6)*~0.015 : ~0.126
      color = j == 1 ? 0xf36426fc : 0xffc431fc
      [-1,1].each ->(side)
        p = [a,top-~0.126,z]
        q = [b,top-~0.131,z]
        r = [b,top-~0.131+next_h*side,z]
        s = [a,top-~0.126+h*side,z]
        @m.quad(p,q,r,s,color)
        @m.quad(s,r,q,p,color)

  -> draw(x,y,z)
    a = x-~0.147
    b = z-~0.176
    @m.block(a,y,b,~0.728,~0.074,~0.632,0x686270ff)
    @m.block(a,y+~0.073,b,~0.687,~0.488,~0.59,0xf2c183ff)
    [-1,1].each ->(s)
      @m.block(a,y+~0.071,b+s*~0.299,~0.716,~0.053,~0.033,@sea)
      @m.block(a,y+~0.508,b+s*~0.299,~0.716,~0.048,~0.038,@oak)
      [-1,1].each ->(k)
        @m.block(a+s*~0.329,y+~0.07,b+k*~0.287,~0.06,~0.481,~0.061,@oak)
        window(a+s*~0.35,y+~0.23,b+k*~0.13,s,0)
        window(a+k*~0.194,y+~0.23,b+s*~0.302,0,s)
    @m.block(a,y+~0.072,b+~0.316,~0.186,~0.367,~0.039,@oak)
    @m.block(a,y+~0.076,b+~0.332,~0.144,~0.339,~0.022,@sea)
    @m.block(a+~0.046,y+~0.215,b+~0.35,~0.021,~0.034,~0.022,0xffbc52ff)
    @m.block(a,y+~0.419,b+~0.33,~0.211,~0.029,~0.073,@paint)
    @m.block(a,y,b+~0.397,~0.247,~0.037,~0.135,0x997666ff)
    @m.block(a,y+~0.037,b+~0.367,~0.232,~0.037,~0.107,0xcfac7eff)
    roof(a,y+~0.543,b)
    @m.block(a-~0.223,y+~0.603,b-~0.105,~0.124,~0.401,~0.13,0x814234ff)
    @m.block(a-~0.223,y+~0.989,b-~0.105,~0.151,~0.053,~0.154,0x52373aff)
    @m.block(a-~0.223,y+~1.041,b-~0.105,~0.088,~0.005,~0.089,@frame)
    flag(x+~0.32,y,z-~0.27)

use ../lib/hud
in Platte

# A small set of printed symbols for the almanac, resource strip and map.
+ Printer
  -> new(@ui)
    @ink = 0x182f30ff
    @brass = 0xedba65ff
    @white = 0xfff0cbff
    @gold = 0xffcb6bff

  -> tree(x,y,h,c)
    @ui.box(x-1,y-h,2,h,c)
    3.times ->(j)
      r = h*(~0.14+j*~0.05)
      top = y-h+j*h*~0.19
      @ui.triangle(x,top,x-r,top+h*~0.48,x+r,top+h*~0.48,c)

  -> hills(x,y,w,h)
    @ui.box(x,y,w,h,0xf1cb83ff)
    @ui.disk(x+w*~0.73,y+h*~0.44,h*~0.30,0xffedb6ff)
    colors = [0xd2975fff,0x996f51ff,0x556451ff,0x284e43ff]
    4.times ->(j)
      c = colors[j]
      48.times ->(k)
        a = x+w*k / 48
        b = x+w*(k+1) / 48
        level = h*(~0.64-j*~0.142+~0.063*Math.sin(k*~0.3+j*2)+~0.026*Math.cos(k*~0.67))
        following = h*(~0.64-j*~0.142+~0.063*Math.sin((k+1)*~0.3+j*2)+~0.026*Math.cos((k+1)*~0.67))
        @ui.triangle(a,y+h-level,b,y+h-following,b,y+h,c)
        @ui.triangle(a,y+h-level,b,y+h,a,y+h,c)
    15.times ->(j)
      tree(x+w-10-j*6,y+h-3,h*(~0.18+~0.048*((j*7)%8)),@ink)
    @ui.box(x,y+h-6,w,7,@ink)
    # Canvas hood, bed, yoke and spoked wheels.
    u = x+w*~0.58
    v = y+h-19
    @ui.disk(u-21,v-18,17,@white)
    @ui.box(u-21,v-35,37,34,@white)
    @ui.disk(u+16,v-18,17,0xbf864aff)
    @ui.box(u,v-18,33,17,0xbf864aff)
    @ui.disk(u+17,v-16,11,@ink)
    @ui.box(u+6,v-16,22,15,@ink)
    3.times ->(k) @ui.line(u-20+k*13,v-35,u-20+k*13,v,2,0xd2934dff)
    @ui.box(u-38,v-5,72,11,@ink)
    @ui.line(u+32,v,u+56,v+6,4,@ink)
    [-21,20].each ->(dx)
      @ui.disk(u+dx,v+5,12,@ink)
      @ui.disk(u+dx,v+5,9,0xbb8950ff)
      3.times ->(j)
        a = j*~1.0472
        p = Math.cos(a)*10
        q = Math.sin(a)*10
        @ui.line(u+dx-p,v+5-q,u+dx+p,v+5+q,2,@ink)
    tree(x+17,y+h,h*~0.77,@ink)
    tree(x+40,y+h,h*~0.5,@ink)
    3.times ->(k)
      a = x+73+k*21
      b = y+19+k%2*8
      @ui.line(a-5,b-2,a,b+1,2,@ink)
      @ui.line(a,b+1,a+5,b-2,2,@ink)

  -> seal(x,y,s = 1)
    @ui.disk(x,y,23*s,@brass)
    @ui.disk(x,y,21*s,@ink)
    @ui.disk(x+4*s,y-4*s,11*s,@brass)
    @ui.triangle(x-19*s,y+8*s,x-5*s,y-8*s,x+9*s,y+8*s,@ink)
    @ui.triangle(x-2*s,y+8*s,x+8*s,y-3*s,x+18*s,y+8*s,@ink)
    @ui.line(x-17*s,y+6*s,x-5*s,y-8*s,2*s,@white)
    @ui.line(x-5*s,y-8*s,x+6*s,y+5*s,2*s,@white)
    @ui.line(x+2*s,y,x+8*s,y-6*s,2*s,@white)
    @ui.line(x+8*s,y-6*s,x+17*s,y+4*s,2*s,@white)
    @ui.line(x-11*s,y+9*s,x+12*s,y+9*s,2*s,@brass)
    @ui.line(x-6*s,y+13*s,x+7*s,y+13*s,2*s,@brass)

  -> icon(k,x,y)
    case k
    when 6
      @ui.disk(x,y+3,11,0xf7d899ff)
      @ui.triangle(x-9,y+5,x,y-16,x+9,y+5,0xf7d899ff)
      @ui.triangle(x-6,y-15,x+6,y-15,x,y-6,@white)
      @ui.box(x-5,y-10,10,3,0xa65c33ff)
      @ui.disk(x,y+3,6,0xd6984aff)
      @ui.text(x-3,y-3,"F",13,@ink,1)
    when 0
      @ui.line(x-7,y+13,x+4,y-9,2,@gold)
      3.times ->(i)
        u = x-3+i*3
        v = y+5-i*6
        @ui.triangle(u,v+2,u-5,v-4,u-5,v-10,@gold)
        @ui.triangle(u,v+2,u+10,v-2,u+6,v-6,@gold)
      @ui.triangle(x+3,y-8,x+6,y-17,x+8,y-11,@white)
    when 1
      3.times ->(i)
        u = x+(i == 1 ? 5 : -6)
        v = y+(i == 2 ? -5 : 5)
        @ui.line(u,v,u+9,v-8,11,0xb5713bff)
        @ui.disk(u,v,6,0x774a2aff)
        @ui.disk(u,v,5,0xedb875ff)
        @ui.disk(u,v,3,0xb87840ff)
        @ui.disk(u,v,1,0xffcd84ff)
    when 2
      @ui.triangle(x-13,y+6,x-5,y-10,x+7,y+10,0x97c0c8ff)
      @ui.triangle(x+7,y+10,x-5,y-10,x+7,y-6,0xd1e4daff)
      @ui.triangle(x+7,y+10,x+7,y-6,x+13,y+5,0x6794a6ff)
    when 3
      @ui.line(x-10,y+11,x+6,y-8,6,0xd59550ff)
      @ui.line(x-2,y-13,x+12,y-2,8,0xbad6d4ff)
      @ui.line(x-3,y-10,x+9,y,2,0x70909aff)
    when 4
      @ui.disk(x,y,12,0xb97832ff)
      @ui.disk(x,y-2,11,0xffd075ff)
      @ui.disk(x,y-2,8,0xe2a246ff)
      @ui.centered(x,y-10,"$",16,@ink,1)
    when 5
      [-7,7].each ->(u)
        @ui.disk(x+u,y-5,4,0x79bcadff)
        @ui.box(x+u-4,y+1,8,9,0x79bcadff)
      @ui.disk(x,y-9,5,@white)
      @ui.box(x-5,y-2,10,13,@white)

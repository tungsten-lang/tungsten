in Tidelight

# The editor inset and Strata use the same camera and the same data.
+ GridView
  ro :channel, :layers, :angle
  -> new(@scene)
    @channel = 0
    @layers = 24
    @angle = ~0.58
    @names = ["Surface color","Surface normals","Outgoing light","Indirect light"]

  -> title
    @names[@channel]

  -> select(channel,layers,angle)
    @channel = channel
    @layers = [[1,layers].max,24].min
    @angle = angle

  -> adjust(key)
    case key
    when 91
      @layers -= 1 if @layers > 1
    when 93
      @layers += 1 if @layers < 24
    when 44
      @angle -= ~0.15707963268
    when 46
      @angle += ~0.15707963268
    when 291
      @channel = (@channel+1)%4

  -> render(x,y,w,h,tilt,span)
    @scene.irradiance.view(@scene,x,y,w,h,@channel,@layers,@angle,tilt,span)

  -> scale(ui,x,y,width)
    24.times ->(i)
      dx = i*width / 24
      color = i >= @layers ? 0x274551ff : (i+1 == @layers ? 0xffbd5aff : 0x67d8caff)
      ui.box(x+dx,y,(i+1)*width / 24-dx-2,9,color)

  -> panel(ui,x,y)
    ui.panel(x,y,307,472)
    ui.cap(x+16,y+16,"LIGHTING    /    F2",0xffcc70ff)
    ui.text(x+16,y+42,title(),26,0xfff7dfff,2)
    if !render(x+8,y+83,291,266,~0.68,~132.0)
      ui.text(x+16,y+167,"Enable indirect light",17,0xffcf70ff,1)
      ui.text(x+16,y+193,"in enhanced graphics",17,0x99c4c6ff)
    scale(ui,x+16,y+364,276)
    ui.text(x+16,y+387,"Layers   [@layers] / 24",17,0xfff7dfff,1)
    ui.text(x+183,y+387,"\[  \]   Height",16,0x99c4c6ff)
    ui.text(x+16,y+417,",  .   Rotate",16,0x99c4c6ff)
    ui.text(x+148,y+417,"F3   Frame stats",16,0x79e6d2ff)
    ui.text(x+16,y+442,"F2   Next view / close",15,0x99c4c6ff)

use ../lib/light_grid
in Tidelight

# Immutable placement. Heights are in quarter tiles. Aim starts at north
# and turns clockwise in eighths. A bare light sits at the tile center.
+ Lamp
  ro :hue, :power, :radius, :height, :aim, :when_active, :mount, :size

  -> .palette
    ["Gold","Tangerine","Rose","Orchid","Blue","Lagoon","Jade","White"]

  -> .conditions
    ["always","night","day","high","low"]

  -> new(@hue = 0,@power = 3,@radius = 3,@height = 4,@aim = 0,@when_active = "always",@mount = 1,@size = 2)
    raise "Invalid lamp color" if @hue < 0 || @hue >= Lamp.palette.size
    raise "Invalid lamp power" if @power < 1 || @power > 10
    raise "Invalid lamp range" if @radius < 1 || @radius > 8
    raise "Invalid lamp height" if @height < 1 || @height > 12
    raise "Invalid lamp aim" if @aim < 0 || @aim > 8
    raise "Invalid lamp schedule" if !Lamp.conditions.include?(@when_active)
    raise "Invalid lamp mount" if @mount < 0 || @mount > 4
    raise "Invalid lamp size" if @size < 0 || @size > 4

  -> size_name
    ["Pinpoint","Small","Normal","Large","Wide"][@size]

  -> spread
    [~0.0,~0.5,~1.0,~2.0,~3.5][@size]

  -> color
    [0xffb04bff,0xff692aff,0xff4680ff,0xc779ffff,0x598affff,0x37ddffff,0x43ffc0ff,0xfff4ddff][@hue]

  -> direction
    ["Point","North","North east","East","South east","South","South west","West","North west"][@aim]

  -> mounting
    ["Bare","Post  NE","Post  SE","Post  SW","Post  NW"][@mount]

  -> offset
    [[0,0],[~0.34,-~0.34],[~0.34,~0.34],[-~0.34,~0.34],[-~0.34,-~0.34]][@mount]

  -> enabled?(night,high)
    return night if @when_active == "night"
    return !night if @when_active == "day"
    return high if @when_active == "high"
    return !high if @when_active == "low"
    true

  -> light(x,y,z)
    rgb = []
    tint = color()
    [24,16,8].each ->(bits)
      c = ((tint >> bits) & 255) / ~255.0
      rgb.push(c*c*@power*~0.68)
    p = offset()
    if @aim == 0
      lamp = Tureal:Light.new(@radius,rgb)
    else
      a = (@aim-1)*~0.7853981633974483
      lamp = Tureal:Light.new(@radius,rgb,19,35).aim(Math.sin(a),-~0.78,-Math.cos(a))
    lamp.source_size(spread())
    lamp.place(x+p[0],y+@height*~0.25,z+p[1])

  -> rotate
    next_aim = @aim == 0 ? 0 : (@aim+1)%8+1
    Lamp.new(@hue,@power,@radius,@height,next_aim,@when_active,@mount == 0 ? 0 : @mount%4+1,@size)

  -> adjust(field,delta)
    modes = Lamp.conditions
    mode = modes.index(@when_active)
    values = [@hue,@power,@radius,@height,@aim,mode,@mount,@size]
    raise "Unknown lamp control" if field < 0 || field >= values.size
    max = [Lamp.palette.size-1,10,8,12,8,modes.size-1,4,4][field]
    n = values[field]+delta
    values[field] = (field >= 1 && field <= 3) ? [[n,1].max,max].min : (n+max+1)%(max+1)
    Lamp.new(values[0],values[1],values[2],values[3],values[4],modes[values[5]],values[6],values[7])

  -> encode
    line = "[@hue] [@power] [@radius] [@height] [@aim] [@when_active] [@mount]"
    @size == 2 ? line : line+" [@size]"

  -> .decode(words)
    [1,2,3,4,5,6,8].each ->(i)
      raise "Invalid lamp number" if words[i].to_i.to_s != words[i]
    size = 2
    if words.size == 10
      size = words[9].to_i
      raise "Invalid lamp size" if words[9] != size.to_s || size == 2
    Lamp.new(words[2].to_i,words[3].to_i,words[4].to_i,words[5].to_i,words[6].to_i,words[7],words[8].to_i,size)

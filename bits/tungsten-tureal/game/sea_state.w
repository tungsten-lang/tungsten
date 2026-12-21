in Tidelight

# One immutable set of controls for the whole chart. Heading is the
# direction of travel, clockwise from north, in eighth turns.
+ SeaState
  ro :heading, :height, :speed, :foam, :tint, :finish

  -> .names
    ["Original","Lagoon","Trade winds","Squall","Glacier"]

  -> .directions
    ["North","NE","East","SE","South","SW","West","NW"]

  -> .colors
    ["Cobalt","Jade","Slate","Ice"]

  -> .finishes
    ["Classic","Glass","Satin","Choppy"]

  -> .preset(index)
    case index
    when 0
      nil
    when 1
      SeaState.new(5,1,2,2,1)
    when 2
      SeaState.new(2,3,3,3,0)
    when 3
      SeaState.new(7,6,5,6,2)
    when 4
      SeaState.new(4,2,2,4,3)
    else
      raise "Unknown sea state"

  -> new(@heading,@height,@speed,@foam,@tint,@finish = 0)
    values().each ->(n) raise "Expected whole steps" if type(n) != "Int"
    raise "Invalid wave heading" if @heading < 0 || @heading > 7
    raise "Invalid swell height" if @height < 0 || @height > 6
    raise "Invalid wave speed" if @speed < 1 || @speed > 5
    raise "Invalid foam" if @foam < 0 || @foam > 6
    raise "Invalid sea color" if @tint < 0 || @tint >= SeaState.colors.size
    raise "Invalid water finish" if @finish < 0 || @finish >= SeaState.finishes.size

  -> values
    [@heading,@height,@speed,@foam,@tint,@finish]

  -> adjust(field,delta)
    raise "Invalid sea control" if field < 0 || field > 5 || (delta != -1 && delta != 1)
    settings = values()
    n = settings[field]+delta
    case field
    when 0
      n = (n+8)%8
    when 4,5
      n = (n+4)%4
    when 2
      n = [[n,1].max,5].min
    else
      n = [[n,0].max,6].min
    settings[field] = n
    SeaState.new(settings[0],settings[1],settings[2],settings[3],settings[4],settings[5])

  -> encode
    @finish == 0 ? values().slice(0,5).join(" ") : values().join(" ")

  -> .decode(words,finishes = false)
    raise "Invalid sea controls" if words.size != 5 && !(finishes && words.size == 6)
    p = words.map ->(word) word.to_i
    raise "Expected canonical sea controls" if p.join(" ") != words.join(" ")
    SeaState.new(p[0],p[1],p[2],p[3],p[4],p.size == 6 ? p[5] : 0)

  -> wind
    angle = @heading*~0.7853981633974483
    [Math.sin(angle),-Math.cos(angle),@height / ~6.0,@speed / ~3.0]

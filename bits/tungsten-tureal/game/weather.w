use ../lib/cloud_layer
in Tidelight

# Wind is independent of the surface swell. A speed of zero pins
# the cloud deck to world coordinates for still compositions.
+ Weather
  ro :heading, :speed, :scale, :cover, :opacity

  -> .names
    ["Clear","High haze","Cumulus","Front","Overcast"]

  -> .preset(i)
    case i
    when 0
      nil
    when 1
      Weather.new(3,2,5,2,3)
    when 2
      Weather.new(2,3,3,3,5)
    when 3
      Weather.new(6,6,4,4,6)
    when 4
      Weather.new(7,1,5,5,5)
    else
      raise "Unknown weather preset"

  -> new(@heading,@speed,@scale,@cover,@opacity)
    values().each_with_index ->(v,i)
      raise "Invalid weather control" if type(v) != "Int" || v < (i < 2 ? 0 : 1) || v > (i == 0 ? 7 : 6)

  -> values
    [@heading,@speed,@scale,@cover,@opacity]

  -> encode
    values().join(" ")

  -> .decode(words)
    raise "Expected five cloud controls" if words.size != 5
    v = words.map ->(s) s.to_i
    raise "Expected canonical cloud controls" if v.join(" ") != words.join(" ")
    Weather.new(v[0],v[1],v[2],v[3],v[4])

  -> adjust(field,step)
    raise "Invalid cloud edit" if field < 0 || field > 4 || (step != 1 && step != -1)
    v = values()
    n = v[field]+step
    v[field] = field == 0 ? (n+8)%8 : [[n,field == 1 ? 0 : 1].max,6].min
    Weather.new(v[0],v[1],v[2],v[3],v[4])

  -> layer
    angle = @heading*~0.7853981633974483
    v = @speed*~0.41
    Tureal:CloudLayer.new(~11.0,~1.15+~1.45*@scale,Math.sin(angle)*v,-Math.cos(angle)*v,~0.14+@cover*~0.104,@opacity*~0.157)

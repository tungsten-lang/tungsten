use ../lib/library
in Tidelight

# Immutable chart value. A tile can independently hold scenery and audio.
+ Emitter
  ro :key, :volume, :radius, :when_active

  -> .builtins
    ["bell","gulls","breakers","wind","chimes"]

  -> .conditions
    ["always","day","night","low","high"]

  -> new(@key = "bell",@volume = 40,@radius = 8,@when_active = "always")
    raise "Unknown sound" if !Emitter.builtins.include?(@key) && !Tureal:Library.wave?(@key)
    raise "Invalid volume" if @volume < 0 || @volume > 100
    raise "Invalid sound range" if @radius < 1 || @radius > 32
    raise "Unknown sound condition" if !Emitter.conditions.include?(@when_active)

  -> adjust(gain,range,condition)
    modes = Emitter.conditions
    mode = modes[(modes.index(@when_active)+condition+modes.size)%modes.size]
    Emitter.new(@key,[[@volume+gain,0].max,100].min,[[@radius+range,1].max,32].min,mode)

  -> enabled?(night,high)
    return night if @when_active == "night"
    return !night if @when_active == "day"
    return high if @when_active == "high"
    return !high if @when_active == "low"
    true

  -> encode
    "[@key] [@volume] [@radius] [@when_active]"

  -> .decode(words)
    [1,3,4].each ->(n)
      raise "Invalid sound number" if words[n].to_i.to_s != words[n]
    Emitter.new(words[2],words[3].to_i,words[4].to_i,words[5])

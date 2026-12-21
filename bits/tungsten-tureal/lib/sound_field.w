use mixer
in Tureal

# Virtualize distant loops. A source consumes mixer time only if audible
# and in the loudest set, but shares the transport of the entire field.
+ SoundSource
  ro :id, :sound, :x, :y, :z, :range, :volume, :pitch, :offset
  rw :weight

  -> new(@id,@sound,@x,@y,@z,@range,@volume,@pitch = ~1.0,@offset = 0)
    raise "Invalid sound range" if @range <= 0
    raise "Invalid sound gain" if @volume < 0
    raise "Invalid sound pitch" if @pitch <= 0 || @pitch > 16
    raise "Invalid offset" if @offset < 0
    @weight = ~0.0

  -> rank(x,y,z)
    a = x-@x
    b = y-@y
    c = z-@z
    f = 1-(a*a+b*b+c*c) / (@range.to_f*@range)
    @weight = f > 0 ? f*f*@volume : ~0.0

  -> phase(clock)
    sample = clock*@pitch*@sound.rate / ~48000.0+@offset
    sample-(sample / @sound.frames).floor*@sound.frames

+ SoundField
  ro :active, :sources

  -> new(@mix,@bus = "sea",@limit = 8)
    raise "Invalid source budget" if @limit < 1
    @active = {}
    @sources = []
    @last = nil

  -> replace(@sources)
    @last = nil

  -> clear
    @active.values.each ->(voice) voice.stop(480)
    @active = {}
    replace([])

  -> update(x,y,z)
    if @last != nil && @last[0] == x && @last[1] == y && @last[2] == z
      stolen = false
      @active.values.each ->(voice) stolen = true if voice.done
      return if !stolen
    @last = [x,y,z]
    heard = []
    @sources.each ->(s)
      s.rank(x,y,z)
      heard.push(s) if s.weight > ~0.0001
    # Retain an existing voice when two weights are almost equal.
    if heard.size > @limit
      heard = heard.sort_by ->(s) -s.weight*(@active.has_key?(s.id) ? ~1.06 : ~1.0)
    keep = {}
    [heard.size,@limit].min.times ->(j)
      s = heard[j]
      keep[s.id] = s
    @active.keys.each ->(id)
      v = @active[id]
      s = keep[id]
      if s == nil || v.done || v.sound != s.sound || v.pitch != s.pitch
        v.stop(480)
        @active.delete(id)
    keep.values.each ->(s)
      v = @active[s.id]
      if v == nil
        v = @mix.play(s.sound,@bus,s.volume,0,s.pitch,true,0,1)
        v.start_at(s.phase(@mix.clock)) if !v.done
        v.send = ~0.18
        @active[s.id] = v
      v.volume = s.volume
      v.place(s.x,s.y,s.z,s.range)

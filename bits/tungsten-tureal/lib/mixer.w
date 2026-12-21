use audio_dsp
in Tureal

+ Sound
  ro :samples, :channels, :rate, :frames

  -> new(@samples,@channels = 1,@rate = 48000)
    raise "Expected mono or stereo PCM" if @channels != 1 && @channels != 2
    raise "Invalid sample rate" if @rate < 8000 || @rate > 384000
    raise "Incomplete sound" if @samples.size < @channels || @samples.size % @channels != 0
    @frames = @samples.size / @channels

+ Voice
  ro :sound, :bus, :priority, :delay, :cursor, :done
  rw :volume, :pan, :pitch, :send

  -> new(@sound,@bus,@volume,@pan,@pitch,@looping,@delay,@priority)
    raise "Negative sound delay" if @delay < 0
    @cursor = ~0.0
    @send = ~0.0
    @life = -1
    @release = 0
    @done = false
    @gains = f64[5]
    @fresh = true
    @location = nil

  -> place(x,y,z,radius)
    raise "Invalid audible range" if radius <= 0
    @location = [x,y,z,radius]
    self

  # Starting partway through an ambient loop needs the normal gain ramp
  # from silence to avoid a discontinuity at the first audible sample.
  -> start_at(frame)
    raise "Voice already started" if !@fresh || @done
    raise "Invalid source frame" if frame < 0 || frame >= @sound.frames
    @cursor = frame.to_f
    @fresh = false
    self

  -> gate(frames,release)
    raise "Invalid voice length" if frames < 1 || release < 0
    @life = frames
    @release = release
    self

  -> stop(fade = 240)
    if fade <= 0 || @delay > 0 || @fresh
      @done = true
    elsif @life < 0 || @life > fade
      @life = fade
      @release = fade

  -> gains(level,listener)
    raise "Invalid playback rate" if @pitch <= 0 || @pitch > 16
    volume = @volume*level
    pan = @pan
    if @location != nil
      dx = @location[0]-listener[0]
      dy = @location[1]-listener[1]
      dz = @location[2]-listener[2]
      range = @location[3]
      d2 = dx*dx+dy*dy+dz*dz
      fade = [~0.0,1-d2 / (range*range)].max
      volume *= fade*fade
      pan += (dx*listener[3]-dz*listener[4]) / Math.sqrt(d2+listener[5]*listener[5])
    pan = [[pan,-~1.0].max,~1.0].min
    # Constant power mono panning. Preserve stereo width at the center.
    left = volume*Math.sqrt(1-pan)
    right = volume*Math.sqrt(1+pan)
    if @sound.channels == 1
      left *= ~0.7071067811865476
      right *= ~0.7071067811865476
    if @fresh
      @gains[0] = left
      @gains[1] = right
      @fresh = false
    elsif @gains[2] != left || @gains[3] != right
      @gains[4] = ~256.0
    @gains[2] = left
    @gains[3] = right

  -> render(out,wet,count,level,listener)
    return if @done
    if @delay >= count
      @delay -= count
      return
    gains(level,listener)
    step = @pitch*@sound.rate / ~48000.0
    @cursor = tu_sum_voice(@sound.samples,@sound.channels,@sound.frames,out,wet,@delay,count,@cursor,step,@looping,@gains,@send,@life,@release)
    if @life > 0
      @life -= count-@delay
      @done = true if @life <= 0
    @delay = 0
    @done = true if !@looping && @cursor >= @sound.frames

+ Mixer
  ro :clock, :voices, :dropped, :master

  -> new(@limit = 64)
    raise "Invalid voice limit" if @limit < 1
    @voices = []
    @clock = 0
    @dropped = 0
    @levels = {}
    @master = ~1.0
    @room = f64[9538]
    @wet = f64[0]
    @state = f64[6]
    @state[4] = @master
    listen(0,0,0,0)

  -> listen(x,y,z,yaw,width = ~1.0)
    raise "Invalid listener width" if width <= 0
    @listener = [x,y,z,Math.cos(yaw),Math.sin(yaw),width]

  -> gain(bus,value)
    raise "Invalid channel gain" if value < 0 || value > 1
    if bus == "master"
      if @master != value
        @master = value
        @state[5] = ~480.0
        @state[4] = @master if @clock == 0
    else
      @levels[bus] = value

  -> play(sound,bus = "effects",volume = ~1.0,pan = ~0.0,pitch = ~1.0,looping = false,delay = 0,priority = 0)
    v = Voice.new(sound,bus,volume,pan,pitch,looping,delay,priority)
    if @voices.size >= @limit
      @voices = @voices.reject ->(item) item.done
    if @voices.size >= @limit
      victim = @voices.first
      @voices.each ->(item) victim = item if item.priority < victim.priority
      @dropped += 1
      if victim.priority > priority
        v.stop(0)
        return v
      victim.stop(0)
      @voices.delete(victim)
    @voices.push(v)
    v

  -> stop(bus,fade = 240)
    @voices.each ->(v)
      v.stop(fade) if v.bus == bus

  # Callers retaining PCM get independent blocks by default. A live stream
  # can reuse the previous block once the queue has copied its samples.
  -> render(count,out = nil)
    raise "Invalid mixer block" if count < 1 || count > 48000
    size = count*2
    out = f64[size] if out == nil || out.size != size
    @wet = f64[size] if @wet.size < size
    tu_clear_audio(out,@wet,size)
    @voices.each ->(v)
      v.render(out,@wet,count,@levels[v.bus] || ~1.0,@listener)
    @voices = @voices.reject ->(item) item.done
    tu_master(out,@wet,@room,@state,count,@clock,@master)
    @clock += count
    out

use ../lib/output
use audio_settings
use score
use ambience
in Tidelight

# One clock drives both the interactive stream and the offline recorder.
# The game sends a movement cue at the crossed tile boundary, including
# any intermediate pickup or delivery in a single long order.
+ Soundscape
  ro :mix, :score, :steps, :arrivals, :ambience

  -> new(@settings,recording = nil)
    @mix = Tureal:Mixer.new
    @bank = Orchestra.new
    @ambience = Ambience.new(@mix,@bank)
    @score = Score.new(@mix,@bank)
    @sea = @mix.play(@bank.surf,"sea",~0.0,0,~1.0,true,0,10)
    @wind = @mix.play(@bank.surf,"sea",~0.0,0,~0.58,true,0,10)
    @next_bird = 88000
    @bird = 0
    @steps = 0
    @arrivals = 0
    @block = nil
    @writer = recording == nil ? nil : Tureal:WaveWriter.new(recording)

  -> close
    @writer.close if @writer != nil

  -> click
    @mix.play(@bank.tap,"ui",~0.27,0,~1.1,false,0,7).send = ~0.05

  -> build
    @mix.play(@bank.wood,"ui",~0.27,-~0.08,~1.55).send = ~0.18
    @mix.play(@bank.tap,"ui",~0.20,~0.06,~1.3,false,3100)

  -> tune(sound,keys,level,spacing,delay = 0)
    keys.each_with_index ->(key,i)
      pitch = Math.pow(~2.0,key / ~12.0)
      pan = (i-keys.size*~0.5)*~0.085
      @mix.play(sound,"effects",level,pan,pitch,false,delay+i*spacing,6).send = ~0.40

  -> command(v,i)
    return if v.trail.size > 0
    if v.status == "lost"
      @mix.play(@bank.gust,"effects",~0.85,0,~0.58)
      tune(@bank.bow,[-5,-7,-12,-15],~0.21,12300)
    elsif i == -1
      tune(@bank.harp,[0,7,14,16],~0.18,4970)
      @mix.play(@bank.gust,"effects",~0.61,-~0.29,~0.87)
    elsif i == -2
      @mix.play(@bank.gust,"effects",~0.79,~0.16,~1.27)
      tune(@bank.pipe,[0,7],~0.15,12100)
    elsif v.level.grid.tiles[i] == "M"
      tune(@bank.wood,[-2,5],~0.24,2600)
      tune(@bank.bell,[4,7,14],~0.14,3730,4200)
    else
      tune(@bank.wood,[-4,0,5],~0.42,5100)
      tune(@bank.harp,[0,7],~0.14,2100,10500)

  -> arrive(event,won)
    @arrivals += 1 if event != nil
    case event
      when "crew"
        tune(@bank.harp,[2,7,9,14],~0.236,3840)
      when "timber"
        tune(@bank.wood,[-2,4],~0.28,3350)
      when "prism"
        tune(@bank.bell,[4,7,14],~0.122,4310)
      when "beacon"
        tune(@bank.bell,[-12,-5,0,7],~0.26,7000)
        @mix.play(@bank.gust,"effects",~0.56,0,~0.72)
      when "home"
        tune(@bank.harp,[0,4,7,12],~0.246,4820)
    if won
      tune(@bank.bass,[0,7,12],~0.25,11250)
      tune(@bank.bell,[-5,0,4,7,12],~0.19,6840,8500)
      tune(@bank.bow,[-5,0,4,7,14],~0.123,3900)

  -> journey(v,prior,current,close)
    grid = v.level.grid
    # Two contacts per stride. Tick 4 marks the arrival at a cell.
    step = (prior*4).floor+1
    last = [(current*4).floor,v.trail.size*4].min
    while step <= last
      index = (step-1) / 4
      cell = v.trail[index]
      if step%4 == 0
        arrive(v.arrivals[index],index == v.trail.size-1 && v.status == "won")
      elsif step%2 == 1
        kind = grid.tiles[cell]
        sample = kind == "=" ? @bank.wood : (kind == "s" ? @bank.sand : @bank.grass)
        volume = close ? ~0.31 : ~0.154
        pitch = [~1.0,~0.92,~1.081,~0.951,~1.039][@steps%5]
        x = cell%grid.width
        z = cell / grid.width
        voice = @mix.play(sample,"effects",volume,0,pitch)
        voice.place(x,0,z,~24.0).send = ~0.104
        if v.convoy[index]
          @mix.play(sample,"effects",volume*~0.66,0,pitch*~1.15,false,2270).place(x-~0.24,0,z,~24.0)
        @steps += 1
      step += 1

  -> birds(n,camera)
    if @mix.clock+n > @next_bird
      delay = @next_bird-@mix.clock
      if @score.night < ~0.75 && !@score.settled
        x = camera.x + Math.cos(@bird*~2.4)*~5.6
        z = camera.z + Math.sin(@bird*~2.4)*~5.6
        voice = @mix.play(@bank.bird,"sea",~0.083,0,~0.88+~0.11*(@bird%4),false,delay)
        voice.place(x,4,z,~12.0).send = ~0.56
        if @bird%3 != 1
          @mix.play(@bank.bird,"sea",~0.053,0,~0.79,false,delay+36600).place(x+2,4,z,~14.0).send = ~0.56
      @next_bird += [417600,819200,547200,1104000][@bird%4]
      @bird += 1

  -> render(n,session,camera,night,background,reuse = nil)
    v = session.voyage
    @settings.apply(@mix,background)
    editing = session.mode == "edit"
    @score.sailing = !editing
    @score.night = night
    @score.tide = !editing && v.high?
    @score.escort = !editing && v.escort
    @score.settled = !editing && v.status != "sailing"
    @score.schedule(n)
    @mix.listen(camera.x,0,camera.z,camera.yaw,camera.span*~0.44)
    @ambience.field.update(camera.x,0,camera.z)
    # The sound of breakers rises as the camera approaches open water.
    grid = session.level.grid
    sea = 0
    [-2,0,2].each ->(dz)
      [-2,0,2].each ->(dx)
        i = grid.index(camera.x.round+dx,camera.z.round+dz)
        sea += 1 if i < 0 || ".~s".include?(grid.tiles[i])
    @sea.volume = ~0.168+~0.017*sea+(@score.tide ? ~0.105 : ~0.0)
    @wind.volume = ~0.067+night*~0.064
    birds(n,camera)
    @mix.render(n,reuse)

  -> tick(session,camera,night,background)
    n = @writer != nil ? 800 : Tureal:Audio.needed
    return if n == 0
    @block = render(n,session,camera,night,background,@block)
    if @writer == nil
      Tureal:Audio.push(@block)
    else
      @writer.push(@block)

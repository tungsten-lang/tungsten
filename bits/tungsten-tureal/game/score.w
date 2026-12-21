use orchestra
in Tidelight

# "Soundings", in 6/8. Pitch numbers count semitones from D. Each tick
# spans one eighth note, exactly 15000 samples at 48 kHz. The transport
# advances from rendered audio, independent of game and display timing.
+ Score
  ro :beat
  rw :night, :sailing, :escort, :tide, :settled

  -> new(@mix,@bank)
    @beat = 0
    @next = @mix.clock
    @night = ~0.0
    @sailing = true
    @escort = false
    @tide = false
    @settled = false
    # Bass followed by five plucked or bowed pitches.
    d = [0,-5,0,4,7,14]
    g = [-7,-7,0,4,9,12]
    b = [-3,-3,0,4,7,12]
    a = [-5,-5,2,7,11,14]
    e = [2,-3,2,5,9,12]
    fs = [4,-5,0,4,7,12]
    gs = [5,-3,0,5,9,16]
    sus = [7,-5,2,5,7,12]
    @harmony = [d,fs,g,a,b,g,e,sus,d,fs,g,gs,b,e,a,d,b,a,g,fs,e,g,sus,a,d,b,g,fs,e,g,a,d]
    @picking = [[1,3,4,2,5,3],[1,2,4,3,2,4],[2,3,5,4,3,2],[1,0,4,2,3,0]]
    # Per bar, [offset, pitch, length in ticks]. Gaps leave room for
    # the shore and give the answering phrase a different breath.
    @melody = [
      [[2,7,1],[3,14,2],[5,16,1]],
      [[0,19,3],[3,16,1],[4,14,2]],
      [[0,12,4],[5,9,1]],
      [[0,7,4]],
      [[1,4,1],[2,7,1],[3,12,3]],
      [[0,9,2],[2,7,1],[3,5,2],[5,4,1]],
      [[0,2,3],[3,5,2]],
      [[0,7,4]],
      [[0,12,3],[4,14,1],[5,16,1]],
      [[0,19,2],[2,16,1],[3,14,2],[5,12,1]],
      [[0,9,3],[3,12,2],[5,14,1]],
      [[0,16,5]],
      [[0,12,2],[3,7,2]],
      [[0,9,2],[2,5,1],[3,2,3]],
      [[0,4,2],[2,2,2],[4,-1,2]],
      [[0,0,5]],
      [],[[3,7,2],[5,11,1]],
      [[0,12,4],[4,9,2]],
      [[0,7,3],[3,4,2]],
      [[0,5,3],[4,9,1],[5,12,1]],
      [[0,16,4],[4,14,2]],
      [[0,12,4]],[[0,11,3],[4,7,2]],
      [[0,14,3],[3,16,2],[5,19,1]],
      [[0,21,3],[3,19,2],[5,16,1]],
      [[0,12,3],[3,9,3]],
      [[0,7,4]],
      [[1,2,1],[2,5,1],[3,9,2],[5,12,1]],
      [[0,16,2],[2,14,1],[3,12,2],[5,9,1]],
      [[0,7,2],[2,11,1],[3,14,3]],
      [[0,12,5]]]

  -> note(sample,key,amp,pan,offset,duration,release,send)
    pitch = Math.pow(~2.0,key / ~12.0)
    voice = @mix.play(sample,"music",amp,pan,pitch,false,offset,2)
    voice.gate(duration,release)
    voice.send = send

  -> step(delay)
    bar = (@beat / 6)%@harmony.size
    tick = @beat%6
    chord = @harmony[bar]
    if tick == 0
      note(@bank.bass,chord[0],~0.245,~0.01,delay,93200,18000,~0.12)
      if bar%2 == 0 || @night > ~0.4 || @tide
        amount = ~0.062+@night*~0.052+(@escort ? ~0.022 : ~0.0)
        note(@bank.bow,chord[2]-12,amount,-~0.41,delay+120,124000,46700,~0.54)
        note(@bank.bow,chord[3],amount*~0.82,~0.44,delay+1090,111000,42500,~0.51)
    if tick == 3 && @sailing && !@settled && bar%4 != 3
      note(@bank.bass,chord[0]+7,~0.095,-~0.06,delay+312,45000,9500,~0.22)
    pick = @picking[bar%4][tick]
    if pick > 0 && (@sailing || tick%2 == 0)
      energy = [~0.205,~0.137,~0.146,~0.188,~0.128,~0.104][tick]
      pan = tick%2 == 0 ? -~0.3 : ~0.34
      lag = [0,206,124,0,307,173][tick]
      note(@bank.harp,chord[pick],energy*(1-~0.36*@night),pan,delay+lag,76000,20400,~0.35)
    if !@settled
      @melody[bar].each ->(phrase)
        if phrase[0] == tick
          life = phrase[2]*15000
          if @sailing
            note(@bank.pipe,phrase[1]-12,~0.146-~0.047*@night,~0.097,delay,life,life > 20000 ? 10200 : 5600,~0.49)
          if @night > ~0.24 || !@sailing
            note(@bank.bell,phrase[1]-12,~0.093,-~0.17,delay+380,67600,22000,~0.55)
    if @escort && tick == 3
      note(@bank.harp,chord[3]+12,~0.111,-~0.51,delay,44800,8600,~0.55)
    @beat += 1

  -> schedule(frames)
    while @next < @mix.clock+frames
      step(@next-@mix.clock)
      @next += 15000

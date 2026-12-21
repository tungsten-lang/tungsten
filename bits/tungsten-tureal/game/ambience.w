use ../lib/sound_field
use emitter
in Tidelight

# One positional source needs a single direction. Average the two channels
# of stereo WAVs when loading them, keeping the original bytes for export.
-> tide_loop_samples(bytes,offset,channels,n,out) (u8[] i64 i64 i64 f64[]) i64
  i = 0 ## i64
  while i < n
    j = offset+i*channels*2
    a = bytes[j]+256*bytes[j+1] ## i64
    a -= 65536 if a >= 32768
    if channels == 2
      b = bytes[j+2]+256*bytes[j+3] ## i64
      b -= 65536 if b >= 32768
      out[i] = ((a+b) ## f64) / ~65536.0
    else
      out[i] = (a ## f64) / ~32768.0
    i += 1
  n

-> tide_repeat(src,n,out,limit,offset,rate,gain) (f64[] i64 f64[] i64 i64 f64 f64) i64
  at = ~0.0
  i = offset
  while i < limit && at < n-1
    k = at ## i64
    out[i] += gain*(src[k]+(src[k+1]-src[k])*(at-(k ## f64)))
    at += rate
    i += 1
  i

+ Ambience
  ro :field, :preview

  -> new(@mix,@bank)
    @field = Tureal:SoundField.new(@mix)
    @sounds = {"wind": @bank.surf,"breakers": @bank.surf}
    @preview = nil

  -> phrase(sound,seconds,notes)
    n = seconds*48000
    out = f64[n]
    notes.each ->(a)
      tide_repeat(sound.samples,sound.frames,out,n,a[0],a[1],a[2])
    Tureal:Sound.new(out)

  -> sample(library,key)
    if @sounds[key] == nil
      if key == "bell"
        @sounds[key] = phrase(@bank.bell,14,[[0,~0.50,~0.86],[65800,~0.498,~0.46]])
      elsif key == "gulls"
        @sounds[key] = phrase(@bank.bird,11,[[0,~0.95,~0.85],[34900,~0.83,~0.41],[205000,~1.12,~0.39]])
      elsif key == "chimes"
        @sounds[key] = phrase(@bank.bell,9,[[0,~1.0,~0.46],[9090,~1.5,~0.39],[32380,~1.125,~0.41],[78200,~2.0,~0.3]])
      else
        clip = library.checked(key).clip
        mono = f64[clip.frames]
        tide_loop_samples(clip.bytes,clip.offset,clip.channels,clip.frames,mono)
        @sounds[key] = Tureal:Sound.new(mono,1,clip.rate)
    @sounds[key]

  -> pitch(point)
    return ~0.42 if point.key == "wind"
    return ~1.26 if point.key == "breakers"
    ~1.0

  -> listen(library,point)
    sound = sample(library,point.key)
    @preview.stop(480) if @preview != nil
    @preview = @mix.play(sound,"sea",point.volume*~0.005,0,pitch(point),true,0,6)
    @preview.gate(144000,14400)
    @preview.send = ~0.18

  -> sync(session,coast)
    island = session.level
    grid = island.grid
    editing = session.mode == "edit"
    v = session.voyage
    night = editing ? coast.lighting.preview == 2 : (island.moonlit || v.ap <= 1)
    active = []
    keep = island.waves
    # A new brush sample can be auditioned before it has been placed.
    if editing && session.editor.audio?
      keep.push(session.editor.emitter.key)
    else
      @preview.stop(480) if @preview != nil
      @preview = nil
    @sounds.keys.each ->(key)
      @sounds.delete(key) if key.size > 64 && !keep.include?(key)
    island.sounds.each ->(i,point)
      if (editing || v.seen[i]) && point.enabled?(night,coast.high) && point.volume > 0
        begin
          sound = sample(session.library,point.key)
          # Stagger the cues deterministically, including on replay.
          start = (i*80429)%sound.frames
          # Editor ranges are horizontal distances. The listener and
          # chart emitters share a plane, even on elevated terrain.
          active.push(Tureal:SoundSource.new(i,sound,i%grid.width,0,i / grid.width,point.radius,point.volume*~0.004,pitch(point),start))
        rescue error
          session.notify("Sound unavailable")
          << error
    @field.replace(active)

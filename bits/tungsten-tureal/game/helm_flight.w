use app
use regatta
in Tidelight

# Two continuous takes. The cut loads the same chart as --regatta-editor.
# Only button samples drive the game and the editor within each take.
+ HelmFlight
  -> new(@assets,storage)
    @app = App.new(@assets,storage+"/helm-"+Random.uuid.to_s,true)
    @pixels = nil
    @pad = @app.helm.pad
    @origin = @app.session.voyage.pos
    @keys = {2:"rs",46:"left",76:"a",132:"view",162:"left",194:"a",260:"x",314:"b",342:"x",394:"menu",564:"b",
      600:"rs",898:"x",940:"y",1002:"view"}

  -> sample(t)
    key = @keys[t]
    bits = key == nil ? 0 : @pad.mask(key)
    bits = @pad.mask("rt") if t >= 14 && t < 28
    if t == 586
      raise "Unexpected orders" if @app.session.voyage.log != [@origin-1,@origin-2,-2] || @app.menu
      Regatta.editor(@app,@assets)
      @editor = @app.session.editor
      @before = @editor.level.encode
      @existing = @editor.level.props[164]
    if t >= 606 && t < 660 && t%6 == 0
      cell = @app.helm.cell
      if cell != 156
        key = cell%25 == 6 ? (cell > 156 ? "up" : "down") : (cell%25 > 6 ? "left" : "right")
        bits = @pad.mask(key)
    if t >= 664 && t < 850
      raise "Missed start" if t == 664 && @app.helm.cell != 156
      bits = @pad.mask("a")
      bits += @pad.mask("right") if t >= 694 && t < 814 && (t-694)%15 == 0
    [0,bits,0,0,0,0]

  -> check(t)
    raise "Render fallback" if @app.coast.film_error != ""
    raise "Missing course" if t == 242 && @app.hud.planner.next_order != @origin-2
    raise "Missing guide" if t == 440 && !@app.menu
    if t == 880
      @after = @editor.level.encode
      # The fifth site already has a hand-rotated mill on Windward.
      raise "Layout" if @editor.past.size != 1 || @editor.level.props.size != 34
      raise "Existing mill changed" if !@existing.same_placement?(@editor.level.props[164])
    raise "Undo" if t == 922 && @editor.level.encode != @before
    raise "Redo" if t == 964 && @editor.level.encode != @after
    raise "Playtest" if t == 1079 && @app.session.mode != "test"

  -> caption
    return ["RT","Zoom in"] if @tick < 42
    return ["D-PAD + A","Move one tile"] if @tick < 126
    return ["VIEW","Plot a course"] if @tick < 186
    return ["A","Pin the destination"] if @tick < 250
    return ["X","Travel one leg"] if @tick < 317
    return ["X","Survey the coast"] if @tick < 390
    return ["D-PAD","Aim at the ridge"] if @tick < 653
    return ["HOLD A + D-PAD","Draw a row of windmills"] if @tick < 846
    return ["RELEASE A","Keep the existing mill"] if @tick < 892
    return ["X","Undo the row"] if @tick < 936
    return ["Y","Restore the row"] if @tick < 995
    ["VIEW","Playtest Windward"]

  # Capture the complete HUD before the window swaps buffers.
  -> draw(ui)
    if @tick < 390 || @tick >= 586
      words = caption()
      x = ui.w-302
      y = 96
      ui.panel(x,y,280,76)
      ui.cap(x+16,y+12,words[0],0xffcf70ff)
      ui.text(x+15,y+35,words[1],21,0xfff8eaff,1)
      ui.box(x,y+74,280*@tick / 1079,2,0x7fe4caff)
    if @pixels != nil && @tick%2 == 1
      raise "Readback" if !ccall("w_tu_read_rgba",@pixels)

  -> step(t)
    @tick = t
    @app.frame("","",sample(t),self)

  -> play
    @app.connect_audio
    1080.times ->(t)
      break if ccall("w_tu_quit") || ccall("w_tu_key",256)
      step(t)
    close()

  -> record(video,sound)
    @pixels = u8[1280*800*4]
    @app.record_audio(sound)
    file = File.open(video,"wb")
    begin
      1080.times ->(t)
        step(t)
        check(t)
        if t%2 == 1
          raise "Frame [t] truncated" if file.write(@pixels) != @pixels.size
    ensure
      file.close
      close()

  -> close
    @app.finish_audio
    @app.coast.scene.close

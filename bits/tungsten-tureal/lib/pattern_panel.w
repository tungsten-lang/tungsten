in Tureal

# Keep the time cursor and view independent of the shader's uniforms.
# The inspector installs a replacement only after its first valid frame.
+ PatternPanel
  ro :map, :flat, :playing

  -> new(@ui,@map,previous = nil)
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @muted = 0x99c4c6ff
    @mint = 0x81edd6ff
    @playing = true
    @flat = true
    @start = 0
    @scrub = false
    @pressed = false
    if previous != nil
      @playing = previous.playing
      @flat = previous.flat
      @map.mouse = previous.map.mouse
      @map.render(previous.map.time,previous.map.delta,previous.map.frame)

  -> layout
    @w = @ui.w-314
    @side = [@ui.h-186,@w-68].min
    @x = (@w-@side) / 2
    @y = 82
    @bar = @ui.h-55

  -> seek(time)
    @playing = false
    t = [[time,~0.0].max,~86400.0].min
    @map.render(t,~1.0 / 60,(t*60).round)

  -> input
    @playing = !@playing if ccall("w_tu_key",80)
    @flat = !@flat if ccall("w_tu_key",32)
    seek(@map.time-~0.25) if ccall("w_tu_key",263)
    seek(@map.time+~0.25) if ccall("w_tu_key",262)
    if @ui.click
      @scrub = @ui.inside(48,@bar-20,@w-96,42)
      @pressed = @flat && @ui.inside(@x,@y,@side,@side)
    if @scrub
      seek(@start+(@ui.mx-48)*~10.0/(@w-96))
      @scrub = false if !@ui.held
      return
    changed = @pressed
    m = @map.mouse
    if @pressed
      m[0] = [[(@ui.mx-@x)*@map.size / @side,1].max,@map.size].min
      m[1] = [[(@side+@y-@ui.my)*@map.size / @side,1].max,@map.size].min
      if @ui.click
        m[2] = m[0]
        m[3] = m[1]
      else
        m[3] = -m[3].abs
        if !@ui.held
          m[2] = -m[2].abs
          @pressed = false
    if @playing
      dt = [ccall("w_tu_dt"),~0.1].min
      if @map.time+dt > 86400
        seek(~0.0)
      else
        @map.render(@map.time+dt,dt,@map.frame+1)
    elsif changed
      @map.render(@map.time,@map.delta,@map.frame)

  -> preview
    if @flat
      @ui.box(@x-2,@y-2,@side+4,@side+4,0x39616bff)
      @ui.box(@x,@y,@side,@side,0x071827ff)
      @map.draw(@x,@y,@side)
    @ui.cap(30,32,"T U R E A L     /     PATTERN STUDIO",@gold)
    @ui.text(@w-245,31,"GLSL    /    mainImage",18,@muted,3)
    @start = (@map.time / ~10.0).floor*10 if !@scrub
    span = @w-96
    x = 48+((@map.time-@start)*span / ~10.0).round
    x = [[x,48].max,48+span].min
    @ui.box(48,@bar,span,3,0x31505eff)
    @ui.box(48,@bar,x-48,3,@gold)
    11.times ->(i)
      mark = 48+span*i / 10
      @ui.box(mark,@bar-3,1,10,@muted)
      @ui.text(mark-5,@bar+14,"[@start+i]",15,@muted,3)
    @ui.disk(x,@bar+1,6,@gold)

  -> panel(name,embedded,notice,target)
    preview()
    x = @ui.w-282
    @ui.panel(x-18,14,286,@ui.h-28)
    @ui.cap(x,36,"PROCEDURAL TEXTURE",@mint)
    @ui.text(x,64,name,21,@white,1)
    @flat = true if @ui.button(x,108,122,36,"Texture",@flat)
    @flat = false if @ui.button(x+128,108,122,36,"Lit cube",!@flat)
    @ui.cap(x,170,"BAKE SIZE")
    [256,512,1024,2048].each_with_index ->(n,i)
      if @ui.button(x+64*i,194,58,34,n.to_s,n == @map.size,16) && n != @map.size
        return "size[n]"
    @ui.cap(x,254,"PLAYBACK")
    @ui.text(x+127,251,"[(@map.time*100).round / ~100.0] s",18,@mint,3)
    jump = @ui.button(x,279,56,36,"<")
    play = @ui.button(x+62,279,126,36,@playing ? "Pause   P" : "Play    P",@playing)
    step = @ui.button(x+194,279,56,36,">")
    @playing = !@playing if play
    seek(@map.time-~0.25) if jump
    seek(@map.time+~0.25) if step
    @ui.cap(x,341,"INPUTS")
    @map.channels.each_with_index ->(dims,i)
      @ui.text(x,369+i*23,"iChannel[i]",16,@muted,3)
      @ui.text(x+123,369+i*23,dims == "" ? "Empty" : dims,16,dims == "" ? @muted : @white)
    if @ui.h >= 840
      @ui.cap(x,491,"WORKFLOW")
      @ui.text(x,519,"Drop a .glsl file to replace.",17,@white)
      @ui.text(x,545,"Space changes the preview.",17,@muted)
      @ui.text(x,571,@flat ? "Drag the image for iMouse." : "Drag to orbit. Q / E turn light.",17,@muted)
      @ui.text(x,597,"Drag the ruler to set time.",17,@muted)
    y = @ui.h-187
    @ui.text(x,y-24,notice,16,@gold)
    return "reload" if @ui.button(x,y,250,34,"Reload    R")
    return "bake" if @ui.button(x,y+39,250,34,"Save PNG")
    if embedded
      return "apply" if @ui.button(x,y+78,250,34,"Bake for [target]",true,16)
    return "close" if @ui.button(x,y+117,250,34,embedded ? "Back to chart     Esc" : "Close     Esc")
    ""

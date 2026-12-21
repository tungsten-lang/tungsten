use audio_settings
in Tidelight

+ AudioPanel
  ro :row

  -> new(@ui,@settings)
    @row = 0
    @drag = -1
    @labels = ["Master","Music","Coast","Effects","Interface"]
    @captions = ["All game audio","Harp, strings and woodwinds","Waves, wind and distant gulls","Travel, discoveries and beacons","Menus and editing"]
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @aqua = 0x79e6d2ff

  -> act(action)
    if action == "up" || action == "down"
      @row = (@row+(action == "up" ? 4 : 1))%5
    elsif action == "softer" || action == "louder"
      @settings.adjust(@row,action == "softer" ? -5 : 5)
    elsif action == "mute"
      @settings.toggle
    elsif action == "defaults"
      @settings.reset
    elsif action == "back"
      @settings.save
      return true
    false

  -> command(hidden)
    x = @ui.w / 2 - 311
    y = @ui.h / 2 - 280
    @ui.box(0,0,@ui.w,@ui.h,0x001321a8)
    @ui.panel(x,y,622,560)
    @ui.cap(x+32,y+26,"T I D E L I G H T    /    SETTINGS",@aqua)
    @ui.text(x+30,y+51,"Audio",36,@white,2)
    action = ""
    action = "mute" if @ui.button(x+447,y+46,142,40,@settings.muted ? "Unmute    F8" : "Mute all   F8",@settings.muted)
    if !hidden
      action = "back" if ccall("w_tu_key",256)
      action = "up" if ccall("w_tu_key",265)
      action = "down" if ccall("w_tu_key",264)
      action = "softer" if ccall("w_tu_key",263)
      action = "louder" if ccall("w_tu_key",262)
      @drag = -1 if !@ui.held && !@ui.click
    @labels.each_with_index ->(label,i)
      top = y+108+66*i
      if !hidden && @ui.click && @ui.inside(x+22,top,578,64)
        @row = i
        @drag = i if @ui.inside(x+199,top,309,64)
      if !hidden && @drag == i
        value = ((@ui.mx-x-212)*~100.0 / 282).round
        @settings.adjust(i,value-@settings.levels[i])
      if @row == i
        @ui.box(x+21,top,580,63,0x173949ff)
        @ui.box(x+21,top,3,63,@gold)
      level = @settings.levels[i]
      color = @row == i ? @gold : @aqua
      @ui.text(x+33,top+11,label,18,@white,1)
      @ui.text(x+33,top+37,@captions[i],13,0xa9c9cfff)
      @ui.box(x+212,top+28,282,6,0x315866ff)
      bar = 282*level / 100
      @ui.box(x+212,top+28,bar,6,color)
      @ui.disk(x+212+bar,top+31,8,color)
      @ui.text(x+527,top+22,"[level]%",18,@white,1)
    tip = @settings.error
    tip = "Drag a slider or use the arrow keys. Changes are saved on return." if tip == ""
    @ui.text(x+33,y+452,tip,16,0xa9c9cfff)
    action = "defaults" if @ui.button(x+32,y+491,187,43,"Restore defaults")
    action = "back" if @ui.button(x+336,y+491,254,43,"Back to menu      Esc",true)
    action

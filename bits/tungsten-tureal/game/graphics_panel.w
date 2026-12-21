in Tidelight

# Leave the center of the scene clear for direct comparison.
+ GraphicsPanel
  ro :row

  -> new(@ui,@coast)
    @settings = @coast.graphics
    @row = 0
    @labels = ["Rendering","Sea reflections","Contact shading","Bloom","Sun shadows","Lamp shadows"]
    @captions = ["Color, edges and depth","Mirror the coast in the waves","Darken creases and footfalls","Glow around bright lights","Shadow map resolution","Maximum pixels per cube face"]
    @labels.push("Indirect light")
    @captions.push("Bounce color off nearby surfaces")
    @labels.push("Light bounces")
    @captions.push("Diffuse lighting passes")
    @labels.push("Temporal AA")
    @captions.push("Smooth fine edges across frames")
    @labels.push("Skylight")
    @captions.push("Trace longer rays toward the sky")
    @labels.push("Render scale")
    @captions.push("Scene only, keeps text sharp")
    @labels.push("Soft sunlight")
    @captions.push("Sharpen shadows near contact")
    @labels.push("Soft lamp shadows")
    @captions.push("Soften edges far from objects")
    @labels.push("Reflection scale")
    @captions.push("Fraction of scene width and height")

  -> act(action)
    case action
    when "up","down"
      @row = (@row+@labels.size+(action == "up" ? -1 : 1)) % @labels.size
    when "lower","higher"
      @settings.change(@row,action == "lower" ? -1 : 1) if active?(@row)
    when "defaults"
      @settings.reset
    when "back"
      @settings.save
      return true
    @coast.scene.shadow_quality(@settings.shadow)
    false

  -> active?(i)
    return @settings.enhanced && @settings.reflections if i == 13
    return @settings.enhanced && @settings.local > 0 if i == 12
    return @settings.enhanced && @settings.indirect if i == 7 || i == 9
    i == 0 || i == 4 || i == 5 || @settings.enhanced

  -> label(flag)
    @settings.enhanced ? (flag ? "On" : "Off") : "Inactive"

  -> command(hidden)
    x = 22
    y = (@ui.h-648) / 2
    @ui.panel(x,y,391,648)
    @ui.cap(x+24,y+23,"T I D E L I G H T    /    SETTINGS")
    @ui.text(x+22,y+50,"Graphics",37,0xfff7dfff,2)
    action = ""
    if !hidden
      action = "back" if ccall("w_tu_key",256)
      action = "up" if ccall("w_tu_key",265)
      action = "down" if ccall("w_tu_key",264)
      action = "lower" if ccall("w_tu_key",263)
      action = "higher" if ccall("w_tu_key",262) || ccall("w_tu_key",257)
    values = [@settings.enhanced ? "Enhanced" : "Standard",label(@settings.reflections),label(@settings.contact),label(@settings.bloom),"[@settings.shadow] px"]
    values.push(@settings.local == 0 ? "Off" : "[@settings.local] px")
    values.push(label(@settings.indirect))
    values.push(active?(7) ? "[@settings.bounces]" : "Inactive")
    values.push(label(@settings.temporal))
    values.push(active?(9) ? label(@settings.skylight) : "Inactive")
    scale = @settings.percent == 0 ? "Auto" : "[@settings.percent]%"
    scale = "Fast" if @settings.percent == -1
    if @settings.percent <= 0 && @coast.film != nil
      scale = "[scale]   [@coast.film.percent]%"
    values.push(active?(10) ? scale : "Inactive")
    values.push(label(@settings.soft_sun))
    values.push(active?(12) ? label(@settings.soft_lamps) : "Inactive")
    mirror = @settings.mirror_divisor == 4 ? "Quarter" : (@settings.mirror_divisor == 2 ? "Half" : "Full")
    values.push(active?(13) ? mirror : "Inactive")
    @labels.each_with_index ->(name,i)
      top = y+83+i*33
      if @row == i
        @ui.box(x+13,top,365,33,0x163c4bff)
        @ui.box(x+13,top,3,33,0xffcc70ff)
      @ui.text(x+24,top+2,name,18,active?(i) ? 0xfff7dfff : 0x7d9b9fff,1)
      @ui.text(x+24,top+18,@captions[i],14,0xabced0ff)
      if active?(i)
        if @ui.button(x+243,top+2,123,29,values[i],@row == i,16)
          @row = i
          action = "higher"
      else
        @ui.text(x+272,top+12,values[i],16,0x7d9b9fff)
    tip = @coast.film_error != "" ? @coast.film_error : @settings.error
    tip = "Use arrows or click to preview. Back saves." if tip == ""
    @ui.text(x+24,y+556,tip,16,0x9ddbdcff)
    action = "defaults" if @ui.button(x+22,y+588,142,42,"Defaults")
    action = "back" if @ui.button(x+173,y+588,194,42,"Back       Esc",true)
    action

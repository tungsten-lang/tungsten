in Tidelight

# Read a program for display without handing it to the graphics driver.
# Enabling and disabling operate on the material ID selected on this page.
+ ShaderReview
  ro :key, :offset, :error

  -> new(@ui,@session,@surfaces,selected = nil)
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @aqua = 0x79e6d2ff
    @muted = 0x9dbbc2ff
    @keys = @surfaces.programs.keys.sort
    @rows = 12
    select(@keys.index(selected) || 0)

  -> select(index)
    @index = (index+@keys.size) % @keys.size
    @key = @keys[@index]
    name = @session.model_name(@key)
    @label = name.size > 23 ? name.slice(0,20) + "..." : name
    @offset = 0
    @error = ""
    @source = nil
    @lines = []
    @numbers = []
    begin
      @source = @surfaces.source(@key)
      @source.replace("\r\n","\n").replace("\r","\n").split("\n").each_with_index ->(line,i)
        text = line.replace("\t","    ")
        pos = 0
        @numbers.push((i+1).to_s)
        while pos+80 < text.size
          @lines.push(text.slice(pos,80))
          @numbers.push("")
          pos += 80
        @lines.push(text.slice(pos,text.size-pos))
    rescue error
      @error = "File missing or changed. Reimport this material."
      << error

  -> scroll(delta)
    @offset = [[@offset+delta,@lines.size-@rows].min,0].max

  -> act(action)
    case action
      when "previous_shader"
        select(@index-1)
      when "next_shader"
        select(@index+1)
      when "up"
        scroll(-@rows)
      when "down"
        scroll(@rows)
      when "disable"
        @surfaces.disable(@key)
        return true
      when "enable"
        return false if @source == nil || @error != ""
        begin
          @surfaces.enable(@key,@source)
          return true
        rescue error
          @error = "Could not enable this shader. Check the source file."
          << error
    false

  -> command(hidden)
    if !hidden
      return "back" if ccall("w_tu_key",256)
      return "previous_shader" if ccall("w_tu_key",263)
      return "next_shader" if ccall("w_tu_key",262)
      return "up" if ccall("w_tu_key",266)
      return "down" if ccall("w_tu_key",267)
      wheel = ccall("w_tu_wheel")
      scroll(wheel > 0 ? -3 : 3) if wheel != 0
    x = (@ui.w-926)/2
    y = (@ui.h-606)/2
    @ui.box(0,0,@ui.w,@ui.h,0x001725b5)
    @ui.panel(x,y,926,606)
    @ui.cap(x+30,y+24,"CHART SHADERS    /    [@index+1] OF [@keys.size]",@gold)
    @ui.text(x+28,y+49,@label,32,@white,2)
    enabled = @surfaces.enabled?(@key)
    status = enabled ? "Custom shader on" : "Stock shader"
    @ui.text(x+590,y+55,status,19,@aqua,1)
    if @keys.size > 1
      return "previous_shader" if @ui.button(x+795,y+44,46,40,"<")
      return "next_shader" if @ui.button(x+850,y+44,46,40,">")
    @ui.text(x+30,y+99,"SHA-256   [@surfaces.programs[@key]]",16,@muted,3)
    @ui.box(x+30,y+132,866,272,0x051a26ff)
    last = [@offset+@rows,@lines.size].min
    i = @offset
    while i < last
      top = y+143+(i-@offset)*21
      @ui.text(x+40,top,@numbers[i],15,@muted,3)
      @ui.text(x+101,top,@lines[i],16,@white,3)
      i += 1
    if @lines.size > @rows
      scale = ~272.0 / @lines.size
      @ui.box(x+892,y+132+scale*@offset,4,[scale*@rows,4].max,@aqua)
      return "up" if @ui.button(x+708,y+415,88,30,"PgUp")
      return "down" if @ui.button(x+804,y+415,92,30,"PgDn")
    @ui.text(x+30,y+420,"surface.fs    /    material [@key.slice(0,16)]",17,@muted,3)
    @ui.text(x+30,y+465,"Custom GLSL runs on your GPU. Enable it only if you trust the creator.",19,@white,1)
    note = "Your choice lasts until you quit. The texture works with the stock shader."
    @ui.text(x+30,y+493,@error == "" ? note : @error,18,@error == "" ? @muted : @gold)
    return "back" if @ui.button(x+30,y+535,249,44,"Back       Esc",true)
    if enabled
      return "disable" if @ui.button(x+626,y+535,270,44,"Use stock shader")
    elsif @error == ""
      return "enable" if @ui.button(x+626,y+535,270,44,"Enable for this session")
    ""

use course
in Tidelight

# Command previews have no side effects. Both the chart inset and the
# terrain overlay use the same cells and day boundaries.
+ CoursePanel
  ro :active, :course

  -> new(@ui,@hud)
    @gold = 0xffcc77ff
    @aqua = 0x7eead8ff
    @white = 0xfff7e4ff
    @muted = 0xb9d4d9ff
    @ink = 0x062534ff
    close()

  -> close
    @active = false
    @course = nil

  -> sync(session)
    v = session.voyage
    close() if v != @voyage || !["play","test"].include?(session.mode) || v.status != "sailing"
    @voyage = v
    @grid = v.level.grid
    pin(@course.target) if @course != nil && !@course.current?(v)

  -> toggle
    if @active
      close()
    else
      @active = true

  -> pin(i)
    return if !@active || i < 0 || i >= @grid.count
    @course = Course.new(@voyage,i)

  -> next_order
    return nil if !@active || @course == nil || !@course.current?(@voyage)
    @course.command

  -> inset(view)
    return if @course == nil
    w = @grid.width
    a = @course.origin
    @course.path.each_with_index ->(i,k)
      color = k < @course.today ? @gold : @aqua
      @ui.line(view.sx(a%w),view.sy(a / w),view.sx(i%w),view.sy(i / w),~2.0,color)
      a = i
    n = @course.target
    x = view.sx(n%w)
    y = view.sy(n / w)
    @ui.disk(x,y,7,@ink)
    @ui.diamond(x,y,5,@gold)

  -> trace
    return if @course == nil || @course.state == "here"
    a = @hud.sx(@course.origin)
    b = @hud.sy(@course.origin)
    day = @course.start_day
    flags = []
    @course.path.each_with_index ->(i,k)
      x = @hud.sx(i)
      y = @hud.sy(i)
      if day != @course.days[k]
        flags.push([a,b,@course.days[k]])
        day = @course.days[k]
      color = k < @course.today ? @gold : @aqua
      @ui.line(a,b,x,y,~7.5,0x052437da)
      if k < @course.today
        @ui.line(a,b,x,y,~3.8,color)
      else
        @ui.line(a,b,a*~0.25+x*~0.75,b*~0.25+y*~0.75,~3.0,color)
      @ui.disk(x,y,~5.3,@ink)
      @ui.disk(x,y,~3.5,color)
      a = x
      b = y
    # The dashed forecast can extend only as far as the known coast.
    if @course.state == "scout"
      @ui.diamond(a,b,11,@aqua)
    if @hud.pixels_per_tile >= 23
      flags.each ->(flag)
        x = flag[0]
        y = flag[1]
        @ui.line(x,y,x,y-17,~2.5,@ink)
        @ui.box(x-21,y-39,42,24,@ink)
        @ui.text(x-16,y-35,"D[flag[2]]",16,@aqua,1)
    target = @course.target
    x = @hud.sx(target)
    y = @hud.sy(target)
    color = @course.command == nil && @course.state != "here" ? 0xff9b74ff : @gold
    @ui.line(x,y,x,y-26,~3.5,@ink)
    @ui.disk(x,y-30,13,@ink)
    @ui.diamond(x,y-30,9,color)
    @ui.disk(x,y-30,~3.2,color)

  -> message
    return "Pin a destination on the terrain" if @course == nil
    case @course.state
    when "here"
      "Destination reached"
    when "fog"
      "Survey to reveal more of the coast"
    when "shoal"
      "Build from the adjacent shore first"
    when "market"
      "Trade from a neighboring tile"
    when "route","scout"
      goal = @course.state == "scout" ? "Scout" : "Arrive"
      "[goal] on day [@course.day]    /    [@course.remaining] AP left"
    else
      "No known route before the storm"

  -> panel(width,y)
    @ui.panel(22,y,width-44,88)
    x = width-434
    title = "PLOT A COURSE"
    if @course != nil
      n = @course.target
      goal = @course.state == "scout" ? "FOG" : "PIN"
      title = "[goal]    /    [n%@grid.width+1], [n / @grid.width+1]"
    @ui.cap(40,y+15,title,@gold)
    @ui.text(39,y+40,message(),width < 1140 ? 19 : 23,@white,1)
    if width >= 1140
      @ui.line(x-299,y+15,x-299,y+73,1,0x3d606cff)
      @ui.box(x-276,y+26,25,4,@gold)
      @ui.text(x-238,y+18,"Today",17,@white,1)
      @ui.box(x-276,y+56,10,3,@aqua)
      @ui.box(x-261,y+56,10,3,@aqua)
      @ui.text(x-238,y+48,"After resting",17,@muted)
    action = ""
    action = "port_pin" if @ui.button(x,y+15,99,36,"Harbor",false,17)
    action = "plan" if @ui.button(x+106,y+15,92,36,"Close",false,17)
    order = next_order()
    if order == nil
      action = "survey" if @ui.button(x+205,y+15,191,36,"Survey     2 AP",false,17)
    else
      label = order == -1 ? "Wait one day" : "Move     [@course.cost] AP"
      action = "advance_course" if @ui.button(x+205,y+15,191,36,label,true,17)
    hint = order == nil ? "Click to pin    /    Esc closes" : "Enter confirms one leg    /    Esc closes"
    hint = order == nil ? "A   Pin     /     X   Survey     /     B   Close" : "A   Pin     /     X   Confirm one leg     /     B   Close" if @ui.gamepad
    @ui.text(x,y+59,hint,16,@muted)
    action

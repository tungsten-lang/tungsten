in Tidelight

# The script sets five pins. All nineteen commands, including waits,
# come from the planner. A custom voyage keeps this run out of records.
+ Passage
  ro :wide, :voyage, :stage

  -> .frames
    1200

  -> new(@game,assets)
    @game.play_chart(assets+"/levels/bell.isle")
    @voyage = @game.session.voyage
    @game.act("plan")
    @panel = @game.hud.planner
    @camera = @game.camera
    @coast = @game.coast
    @ui = @game.hud.ui
    [7,8,9,11].each ->(row) @coast.graphics.change(row)
    @wide = false
    @overview = ~0.0
    @x = ~10.0
    @z = ~9.0
    @light = ~0.15
    @last = ""
    @white = 0xfff7e4ff
    @gold = 0xffca73ff
    @aqua = 0x7ce8d7ff
    @muted = 0xb0c9ceff

  -> toggle
    @wide = !@wide

  -> ease(value)
    t = [[value,~0.0].max,~1.0].min
    t*t*(3-2*t)

  -> cue(i)
    @frame = i
    @stage = [i / 58,18].min
    @phase = i-@stage*58
    if @phase == 0
      case @stage
      when 0
        @game.select_cell(171)
        @title = "The western light"
      when 3
        @game.act("port_pin")
        @title = "Recover the prism"
      when 5
        @title = "Wait for the ebb"
      when 7
        @game.select_cell(186)
        @title = "The eastern flats"
      when 11
        @title = "Find the stranded crew"
      when 13
        @game.select_cell(122)
        @title = "The eastern light"
      when 16
        @game.act("port_pin")
        @title = "Bring the crew home"
    if @phase == 45
      order = @panel.next_order
      raise "No course at [i]" if order == nil
      @last = order == -1 ? "Rest until dawn" : "Move   /   [@panel.course.cost] AP"
      @game.act("advance_course")
      raise "Missed confirmation [i]" if @voyage.log.size != @stage+1
    @title = "Safe in port" if i >= 1130
    @light += (~0.13+~0.83*(8-@voyage.ap) / 8-@light)*~0.095
    view(i)
    @light

  -> view(i)
    # Track the animated party across the shoals. Open up on rests to
    # show the change of tide, then descend as the lanterns come on.
    person = @coast.courier
    if i > 0
      @x += (person.x-@x)*~0.24
      @z += (person.z-@z)*~0.24
    @overview += ((@wide ? ~1.0 : ~0.0)-@overview)*~0.18
    arrival = ease((i-1080) / ~70.0)
    open = ~1.0-ease(i / ~78.0)
    rest = ~0.0
    [3,5,8,10,14,17].each ->(j)
      rest += ease((i-58*j) / ~36.0)-ease((i-58*j-51) / ~45.0)
    span = ~6.7+~6.4*open+~3.45*rest-~2.4*arrival
    x = @x+(~10.0-@x)*@overview
    z = @z+(~7.0-@z)*@overview
    yaw = ~0.7+~0.48*Math.sin(i*~0.006)-~0.45*arrival
    pitch = ~0.71+~0.21*rest-~0.22*arrival
    @camera.reset(x,z,span+(~18.5-span)*@overview)
    @camera.turn(yaw*(1-@overview)-@camera.yaw)
    @camera.tilt(pitch+(~1.22-pitch)*@overview)
    @camera.focus(x,~0.64,z)
    @camera.pan(0,~0.025*@ui.h)

  -> sample
    @moving = @game.moving?()

  -> draw
    w = @ui.w
    y = @ui.h-101
    @panel.trace if !@moving
    @ui.box(25,24,217,42,0x041c29ed)
    @ui.box(25,24,3,42,@gold)
    @ui.cap(42,37,"BELL SHOAL    /    09",@gold)
    @ui.box(w-325,24,300,42,0x041c29ed)
    tide = @voyage.high? ? "HIGH TIDE" : "LOW TIDE"
    @ui.cap(w-309,37,"DAY   [@voyage.day] / 7      [tide]",@voyage.high? ? @aqua : @white)
    @ui.box(0,y,w,101,0x041c29f6)
    @ui.box(0,y,(@frame+1)*w / Passage.frames,3,@aqua)
    @ui.cap(29,y+19,"LIGHTS   [@voyage.lit] / 2     SAFE   [@voyage.rescued] / 1",@gold)
    @ui.text(28,y+42,@title,w < 1200 ? 27 : 34,@white,2)
    x = w*36 / 100
    done = @voyage.status == "won" && !@moving
    action = @moving || @phase >= 45 ? @last : @panel.message
    @ui.cap(x,y+19,done ? "EXPEDITION COMPLETE" : "ACTIONS LEFT     [@voyage.ap]",@muted)
    @ui.text(x,y+49,done ? "All hands ashore" : action,19,@aqua,1)
    @ui.text(w-280,y+25,@wide ? "Tab    Follow the crew" : "Tab    Show the chart",17,@white,1)
    @ui.text(w-280,y+56,"Space   Pause       H   Hide",16,@muted)

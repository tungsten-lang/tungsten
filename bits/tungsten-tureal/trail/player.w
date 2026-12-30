use board
use ledger
in Platte

+ Player
  ro :game, :board, :selected, :ui, :page, :help, :notice
  -> new(assets,@path,seed,metal = false)
    @example = assets+"/Cottonwood.trail"
    @crossroads = assets+"/Crossroads.trail"
    @ui = Tureal:Hud.new
    @ledger = Ledger.new(@ui)
    @board = Board.new(assets,@ui.w,@ui.h,metal)
    @former = nil
    @last_time = ~0.0
    @drag = nil
    @exit = false
    start(Company.new(seed))

  -> start(game)
    @game = game
    @selected = game.wagon
    @notice = ""
    @page = 0
    @help = false
    @confirm = ""
    @board.sync(game,~0.0)
    @board.center(game.grid.xs[@selected],game.grid.zs[@selected],@ui.w,@ui.h,@ledger.side)
    refresh()

  -> refresh
    @options = @page == 1 ? @game.trade_options : (@page == 2 ? [] : @game.options(@selected))
    @options = @game.freight_options if @page == 3

  -> center
    @board.focus(@selected,@ledger.side)

  -> save
    return if @game.packing
    begin
      File.mkdir_p(File.dirname(@path))
      File.atomic_write(@path,@game.encode)
      @notice = "Journal saved. Press F9 to restore."
    rescue error
      @notice = "Could not write the journal."

  -> load(path)
    begin
      raise "Missing journal" if !File.file?(path)
      game = Company.restore(File.read(path))
      @former = nil
      start(game)
      @notice = "Week [game.week] restored."
    rescue error
      @notice = "No valid saved journal found."

  -> dispatch(id,n = 0)
    @notice = ""
    if id == "again" || id == "new" || id == "load" || id == "exit"
      if !@game.packing && @game.outcome == "" && @confirm != id
        @confirm = id
        @notice = "Repeat to leave this run, or press F5 to save."
        return
    @confirm = ""
    case id
    when "exit"
      @exit = true
    when "help"
      @help = !@help
    when "again","new"
      @former = id == "again" ? @game : nil
      start(id == "again" ? @game.repack : Company.new((@game.valley.seed*48271)%999983+1))
    when "lead"
      people = @game.roster
      if @game.act("lead",people[(people.index(@game.leader)+1)%people.size])
        @selected = @game.wagon
        center()
    when "load"
      load(@path)
    when "town"
      load(@example) if @game.packing
    when "crossroads"
      if @game.packing
        load(@crossroads)
        @page = 3 if !@game.packing
    when "depot"
      @selected = @game.lines[n].cell
      @page = 0
      center()
    when "save"
      save()
    when "center","fort"
      @selected = id == "fort" ? @game.valley.fort : @game.wagon
      @page = 0
      center()
    when "in","out"
      @board.zoom((@ui.w-@ledger.side)*~0.5,@ui.h*~0.5,id == "in" ? 2 : -2)
    when "tab"
      @page = n if !@game.packing
    when "select"
      @page = 0
      @selected = n
    when "gear"
      @game.act(id,n)
    when "next","depart"
      if !@game.act(id,@selected)
        @notice = "The wagon can carry 100 lb."
    when "action"
      if n < @options.size
        row = @options[n]
        if @game.act(row[0],@selected)
          @page = 1 if row[0] == "move" && @game.wagon == @game.valley.fort
        else
          @notice = @game.orders == 0 ? "End the week for three new orders." : row[3]
    refresh()

  -> key(k)
    ccall("w_tu_key",k)

  -> down(k)
    ccall("w_tu_down",k) ? 1 : 0

  -> controls(dt)
    if @help
      @help = false if key(256) || key(72) || key(47) || @ui.click
      return
    if key(256)
      dispatch("exit")
      return
    dispatch("help") if key(72) || key(47)
    dispatch("load") if key(298)
    dispatch("save") if key(294)
    dispatch("center") if key(32)
    dispatch("new") if @game.packing && key(78)
    dispatch("town") if @game.packing && key(84)
    dispatch("crossroads") if @game.packing && key(67)
    dispatch("lead") if @game.packing && @game.roster.size > 1 && key(80)
    if !@game.packing
      dispatch("tab",0) if key(76)
      dispatch("tab",1) if key(77)
      dispatch("tab",2) if key(74)
      dispatch("tab",3) if key(70)
      dispatch("again") if key(82)
    if key(257) && @game.outcome == ""
      dispatch(@game.packing ? "depart" : "next")
    7.times ->(k)
      dispatch(@game.packing ? "gear" : "action",k) if key(49+k)
    camera = @board.camera
    side = @ledger.side
    if @ui.mx < @ui.w-side && @ui.my > 73
      d = ccall("w_tu_wheel")
      @board.zoom(@ui.mx,@ui.my,d) if d != 0
      if ccall("w_tu_held",1)
        camera.pan(@drag[0]-@ui.mx,@drag[1]-@ui.my) if @drag != nil
        @drag = [@ui.mx,@ui.my]
      else
        @drag = nil
    else
      @drag = nil
    camera.pan((down(68)-down(65))*dt*650,(down(83)-down(87))*dt*650)
    rotation = down(69)-down(81)
    if rotation != 0
      camera.pan(-side*~0.5,0)
      camera.turn(rotation*dt*~1.9)
      camera.pan(side*~0.5,0)
    @board.clamp(side)

  -> instructions
    w = 620
    x = (@ui.w-w) / 2
    y = (@ui.h-546) / 2
    @ui.box(0,0,@ui.w,@ui.h,0x00181aca)
    @ui.box(x,y,w,546,0xf6e8caff)
    @ui.box(x,y,w,5,0xc28532ff)
    x += 33
    @ui.text(x,y+24,"The winter charter",33,0x192f30ff,2)
    lines = [
      "Ship 8 lots of tools to Fort Kearny and reach 9 families by week 40.",
      "Choose up to 100 lb of gear. Each week you have three orders.",
      "Select a meadow under your wagon and found Cottonwood.",
      "Build within two hexes of town. Each staffed plot uses one family.",
      "Start a farm and a logging camp. Add an iron pit and a forge.",
      "A forge needs 2 timber and 1 ore per tool. Grain feeds families.",
      "Select a hex and scout to it. A wagon can move 4 points per order.",
      "Reach the fort once to trade. Select a ? camp to meet a traveler.",
      "Repack after meeting a traveler. Press P to play as them."
    ]
    lines.each_with_index ->(s,k) @ui.text(x,y+79+k*29,s,17,0x34463cff)
    @ui.box(x,y+356,w-66,1,0xbc9860ff)
    @ui.text(x,y+376,"WASD or right drag to pan    /    Q E rotate    /    Scroll to zoom",16,0x225445ff,1)
    @ui.text(x,y+405,"Space centers the wagon    /    1-7 choose    /    Enter confirms week",16,0x225445ff,1)
    @ui.text(x,y+434,"L Land   M Market   F Routes   J Journal   F5 Save   F9 Load   R Repack",15,0x225445ff,1)
    @ui.text(x,y+463,"Esc leaves   /   F5 before leaving keeps your current expedition",16,0x225445ff,1)
    @ui.text(x,y+503,"CLICK TO RETURN",13,0x9a432bff,1,2)

  # Scripted input uses real screen-space hit testing. Captures never
  # open a sound device or consume events from the user's desktop.
  -> frame(time,scripted = false,mx = -1,my = -1,click = false,photo = nil)
    @ui.read(scripted)
    @ui.point(mx,my,click,click) if scripted
    @ledger.size
    @board.camera.width = @ui.w
    @board.camera.height = @ui.h
    was_help = @help
    controls([time-@last_time,~0.05].min) if !scripted
    @last_time = time
    ccall("w_tu_begin",0x244747ff)
    @board.draw(@game,time,@ledger.side)
    @ledger.draw(@game,@board,@selected,@page,@options,@notice,@former)
    instructions() if @help
    @board.scene.finish if @board.metal
    raise "Capture failed" if photo != nil && !ccall("w_tu_capture",photo)
    ccall("w_tu_end")
    command = @ledger.command
    dispatch(command[0],command[1]) if command != nil && !@help && !was_help

  -> run
    while !@exit && !ccall("w_tu_quit")
      frame(ccall("w_tu_time"))

  -> close
    @board.scene.close

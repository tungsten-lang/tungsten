use ../game/app
GC.enable

-> check(app,name)
  app.frame("build/course-[name].png")
  raise "Fallback" if app.coast.film_error != ""

-> sail(app)
  v = app.session.voyage
  panel = app.hud.planner
  orders = File.read("tests/bell.route").strip.split(" ").map ->(s) s.to_i
  app.act("plan")
  raise "Missing controls" if !panel.active || panel.course != nil
  check(app,"choose")
  [171,199,186,122,199].each_with_index ->(goal,k)
    before = v.log.size
    if goal == v.home
      app.act("port_pin")
    elsif k == 0
      picked = app.pick(app.hud.sx(goal),app.hud.landmark_y(goal))
      raise "Distant beacon" if picked != goal || v.seen[goal]
      app.select_cell(picked)
    else
      app.select_cell(goal)
    raise "Destructive pin" if v.log.size != before || panel.course.target != goal
    while v.pos != goal
      j = v.log.size
      plan = panel.course
      raise "Course [k] [j]" if !plan.current?(v) || panel.next_order != orders[j] || panel.next_order == nil
      plan.path.each ->(n) raise "Exposed fog" if !v.seen[n]
      if [0,3,4,8,12,16,18].include?(j)
        check(app,"leg-[j]")
      app.act("advance_course")
      raise "Miss [j]" if v.log.size != j+1 || v.log.last != orders[j]
      if v.trail.size > 0
        raise "Wrong path" if plan.path.take(plan.today) != v.trail
        app.act("advance_course")
        raise "Double move" if v.log.size != j+1
      app.animate(~3.6)
      if j == 12
        raise "Camp" if !v.escort
        app.act("save")
  raise "Victory" if v.log != orders || v.status != "won" || v.lit != 2 || v.rescued != 1 || v.ap != 0
  raise "Stale course" if panel.active || panel.course != nil
  check(app,"victory")

width = argv().include?("--small") ? 1024 : 1440
height = width == 1024 ? 680 : 900
raise "Window" if !ccall("w_tu_open","Bell Shoal",width,height,true)
begin
  root = "build/course-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  s = app.session
  app.act("map8")
  app.act("atlas")
  raise "Atlas" if app.hud.atlas.chapter != 4
  check(app,"atlas")
  app.act("atlas")
  check(app,"bell")
  sail(app)
  app.act("watch8")
  app.act("seek13")
  raise "Replay" if s.mode != "replay" || !s.voyage.escort || app.hud.planner.active
  app.act("finish")
  raise "Finish" if s.voyage.status != "won"
  app.act("stop_replay")
  app.act("open")
  raise "Restore" if s.index != 8 || !s.voyage.escort || s.voyage.log.size != 13
  app.act("plan")
  app.act("port_pin")
  raise "Resume" if app.hud.planner.course.target != s.voyage.home
  app.act("edit")
  raise "Editor" if app.hud.planner.active || s.editor.level.encode != s.atlas[8].encode
  check(app,"editor")
  app.act("test")
  app.act("plan")
  app.select_cell(171)
  app.act("advance_course")
  raise "Playtest" if s.mode != "test" || s.voyage.log != [195]
  app.act("edit")
  app.act("leave")
  raise "Campaign" if s.voyage.log.size != 13 || !s.voyage.escort
  app.act("map6")
  app.act("plan")
  app.select_cell(3141)
  check(app,"inset")
  raise "Inset" if !app.navigator.visible
  app.act("plan")
  raise "Cancel" if app.hud.planner.active || s.voyage.log.size > 0
  app.coast.scene.close
  << "PASS [width] Bell Shoal, 19 confirmations, fog, tide, rescue, record, restore, replay, editor and inset"
ensure
  ccall("w_tu_close")

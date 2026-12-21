# The hover, click and first 23 follow-up frames all count. Use the
# same presentation, streaming, UI and admission rules on both runs.
use ../game/app
GC.enable

-> trial(app,location,k,hints)
  nav = app.navigator
  c = app.coast
  s = c.stream
  f = c.scene.irradiance
  x = nav.view.sx(location[0])
  y = nav.view.sy(location[1])
  raise "Queue still busy" if s.pending.size > 0
  paced = Env.get("TUREAL_WINDOWED_CAPTURE") != nil
  lines = []
  ready = -1
  48.times ->(i)
    cpu = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    if i < 24
      nav.hover(x,y,~1.0 / 60,false) if hints
    elsif i == 24
      raise "Missed chart" if !nav.point(x,y,true,true)
    elsif i == 25
      nav.point(x,y,false,false)
    app.frame()
    wall = (paced ? ccall("w_tu_dt") : ccall("w_tu_time")-start)*1000
    thread = (ccall("w_tu_thread_time")-cpu)*1000
    raise "Fallback" if c.film_error != "" || !f.using_paths
    raise "Storage" if s.reserve.bytes > s.reserve.limit || f.history.size > f.history.limit
    raise "Budget" if c.prepared+c.streamed > c.stream_budget
    a = nav.hint
    if a != nil && a.ready && ready < 0
      ready = i
    if i == 24
      raise "Unexpected prediction" if hints != f.predicted
      raise "Missing detail" if c.prepared+c.streamed != 2
      raise "Unexpected repair" if hints && s.reserve.limit >= 32*1024*1024 && f.voxels > 0 && c.prepared == 2
    layers = a == nil ? 0 : a.layers
    raise "Empty interval" if wall <= 0
    lines.push("Step [k] [i] [wall] [thread] [c.streamed] [c.prepared] [c.stream_triangles] [s.pending.size] [s.resident.size] [s.reserve.bytes] [f.voxels] [f.updated_paths] [layers] [ready] [f.predicted]")
  lines.each ->(line) << line

raise "Window" if !ccall("w_tu_open","Chart arrival",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/arrival-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  app.camera.reset(40,36,~85.0)
  if argv().include?("--sky")
    app.coast.graphics.change(7)
    app.coast.graphics.change(9)
  8.times -> app.frame()
  [[18,30],[61,53],[21,39],[65,30]].each_with_index ->(loc,i)
    trial(app,loc,i,argv().include?("--hint"))
  app.coast.scene.close
ensure
  ccall("w_tu_close")

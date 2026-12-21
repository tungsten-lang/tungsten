# A full victory through the player. --bench measures the first frame
# after each order without the regression readbacks. --reverse swaps
# both the camera sequence and the first player on each order.
use ../game/app
GC.enable

-> player(root,local,index)
  app = Tidelight:App.new("assets",root,true)
  app.local_orders = local
  app.coast.cache_edits = local
  app.act("map[index]")
  app.camera.reset(40,44,~12.5) if index == 6
  app.coast.settle
  6.times -> app.frame()
  app

-> capture(app)
  pixels = ByteArray.new(1440*900*4)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  frames = app.coast.film.view_snapshot
  raise "HDR" if frames.include?(nil)
  frames.push(pixels)
  frames

-> compare(players,frames,j)
  frames[0].each_with_index ->(image,k)
    raise "Frame [j] plane [k]" if image != frames[1][k]
  a = players[0]
  b = players[1]
  raise "Topology [j]" if a.coast.triangles != b.coast.triangles || a.coast.rebuilt != b.coast.rebuilt
  raise "Markers [j]" if a.navigator.markers != b.navigator.markers
  raise "Lighting [j]" if a.coast.lighting.active != b.coast.lighting.active
  raise "Missed change [j]" if b.coast.edit_cells == nil || a.coast.edit_cells != nil

-> travel(name,index,bench,view,first)
  route = File.read("tests/[name].route").strip.split(" ").map ->(i) i.to_i
  root = "build/passage-"+Random.uuid.to_s
  players = [player(root+"-scan",false,index),player(root+"-local",true,index)]
  records = []
  route.each_with_index ->(i,j)
    frames = [nil,nil]
    2.times ->(k)
      side = (k+j+first)%2
      app = players[side]
      v = app.session.voyage
      coast = app.coast
      if view == "travel"
        app.camera.reset(v.pos%80,v.pos / 80,~12.5)
        app.camera.turn((j / 21)*~1.570796327)
      mapped = coast.scene.mesh.mapped_bytes
      cpu = ccall("w_tu_thread_time")
      start = ccall("w_tu_time")
      app.order(i)
      middle = ccall("w_tu_time")
      app.frame()
      wall = (ccall("w_tu_time")-start)*1000
      work = (ccall("w_tu_thread_time")-cpu)*1000
      raise "Order [j]" if v.log.size != j+1 || coast.film_error != ""
      if bench
        records.push("Passage [view] [j] [i] [side] [wall] [(middle-start)*1000] [work] [coast.scene.mesh.mapped_bytes-mapped] [coast.scene.mesh.mirror_bytes] [coast.shore_bytes] [app.navigator.updated_rows] [coast.rebuilt] [coast.triangles] [coast.scene.casters] [coast.scene.submitted]")
      else
        frames[side] = capture(app)
      app.animate(~2.0)
    compare(players,frames,j) if !bench
  records.each ->(line) << line
  players.each ->(app)
    raise "Victory" if app.session.voyage.status != "won"
    app.coast.scene.close
  << "PASS [name] [view] [route.size] orders and safe return"

raise "Window" if !ccall("w_tu_open","Voyage orders",1440,900,true)
begin
  if argv().include?("--bench")
    first = argv().include?("--reverse") ? 1 : 0
    views = ["fixed","travel"]
    2.times ->(i) travel("strait",6,true,views[(i+first)%2],first)
  else
    travel("strait",6,false,"travel",0)
    travel("market",7,false,"fixed",0)
ensure
  ccall("w_tu_close")

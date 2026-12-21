use ../game/app
GC.enable

# Exercise exactly the same commands with and without scenery deltas.
# Keep the rest of the chart cache enabled in both cases. Time only
# Scenery.sync on the drawing thread and compare real rendered frames.
+ Discovery
  -> new(@local,@dir)
    @game = Tidelight:App.new("assets",@dir+"/player-"+Random.uuid.to_s,true)
    @game.act("map6")
    @game.act("edit")
    s = @game.session
    g = s.level.grid
    s.level.props.keys.each ->(i) s.level.props.delete(i)
    keys = ["mill","camp","jetty","buoy","cutter"]
    g.count.times ->(i)
      if (i%g.width+i / g.width)%2 == 0
        s.level.props[i] = Tidelight:Prop.new(keys[(i%g.width+3*(i / g.width))%5],i%24,65+i%42)
    @game.act("test")
    raise "Invalid expedition" if s.mode != "test"
    @coast = @game.coast
    @scenery = @game.scenery
    @v = s.voyage
    @level = @v.level
    << "Placements [@level.props.size]"
    @grid = @level.grid
    @scene = @coast.scene
    @game.frame

  -> step(cmd,t)
    previous = @scenery.visible
    raise "Command [cmd]" if !@v.command(cmd)
    @coast.build(@grid,@v,false,false,0,@level,@v.changes)
    @game.hud.sync(@coast.edit_cells)
    @game.navigator.sync(@game.session,@v.high?,@coast.edit_cells)
    cells = @local ? @coast.edit_cells : nil
    start = ccall("w_tu_thread_time")
    @scenery.sync(@coast,@level,@v,false,nil,cells)
    elapsed = (ccall("w_tu_thread_time")-start)*1000
    @game.animate(~1.0)
    @game.camera.reset(@v.pos%@grid.width,@v.pos / @grid.width,~11.0)
    photo = t%20 == 0 || t == 121
    name = @dir+"/discovery-[t]-[@local].png"
    @game.frame(photo ? name : "")
    raise "Fallback" if @coast.film_error != ""
    count = @scenery.visible
    << "Discovery [t] [@local ? 1 : 0] [count-previous] [count] [@scenery.updated] [elapsed] [@scenery.patched ? 1 : 0]"
    order = @scenery.groups.values.map ->(group) group.cells.dup
    # Cover old and newly inserted positions in the same batch.
    picks = []
    if photo
      @scenery.groups.values.each ->(group)
        if group.cells.size > 0
          [group.cells.first,group.cells[group.cells.size / 2],group.cells.last].each ->(i)
            x = @game.camera.project_x(i%@grid.width,i / @grid.width)
            y = @game.camera.project_y(i%@grid.width,@coast.altitude(@grid,i)+~0.1,i / @grid.width)
            picks.push(@scenery.pick(@game.camera.sightline(x,y),-1))
    [count,order,picks,@scene.casters,@scene.submitted,photo ? Crypto:SHA256.hexdigest(File.read_bytes(name)) : ""]

  -> close
    raise "Missing victory" if @v.status != "won"
    @scene.close

raise "Window" if !ccall("w_tu_open","Discovery",1280,800,true)
begin
  dir = argv().size == 0 ? "build" : argv()[0]
  a = Discovery.new(false,dir)
  b = Discovery.new(true,dir)
  File.read("tests/strait.route").strip.split(" ").each_with_index ->(cmd,t)
    pair = t%2 == 0 ? [a,b] : [b,a]
    left = pair[0].step(cmd.to_i,t)
    right = pair[1].step(cmd.to_i,t)
    raise "Mismatch at [t]" if left != right
  a.close
  b.close
  << "PASS dense discoveries, batch order, picking, camera and shadow counts, exact captures and victory"
ensure
  ccall("w_tu_close")

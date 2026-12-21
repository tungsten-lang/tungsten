use ../game/app
GC.enable

# Compare both F4 settings on the same saved chart. Passing
# identical files is a control run with no assignments in either chart.
+ PreviewTrial
  -> new(@dir,source,proxy,@alternate)
    @name = @alternate ? "lod" : "full"
    @app = Tidelight:App.new("assets",@dir+"/"+@name,true)
    @app.act("edit")
    @e = @app.session.editor
    @e.replace(Tidelight:Island.new(28,28,7))
    @app.act("objects")
    @app.act("Grid")
    @app.session.import_model(source)
    key = @app.session.add_model(proxy)
    @assigned = key != @e.object.key
    @app.session.assign_detail(@e.object.key,[[48,key]]) if @assigned
    @app.session.store
    @app.session.restore
    @app.rebuild
    @app.camera.reset(11,16,~21.0)
    @app.coast.settle
    @scene = @app.coast.scene
    @scene.lod_enabled = @alternate
    @g = @e.level.grid
    @base = @e.level.encode
    @e.begin_layout(@g.index(6,6))
    @app.scenery.preview_layout(@app.coast,@e.object,@e.layout_at(@g.index(6,6)))
    raise "Missing asset" if @app.scenery.missing > 0 || @app.scenery.ghost == nil
    ghost = @app.scenery.ghost
    raise "Live shadow" if ghost.node.casts || ghost.node.probe_visible

  -> frame(side,i)
    last = @g.index(5+side,5+side)
    start = ccall("w_tu_time")
    @app.scenery.preview_layout(@app.coast,@e.object,@e.layout_at(last))
    preview = ccall("w_tu_time")
    @app.frame()
    finish = ccall("w_tu_time")
    ghost = @app.scenery.ghost
    raise "Lost preview" if ghost.cells.size != side*side || @app.coast.film_error != ""
    raise "Detail selection" if @assigned && ghost.node.detail.active != [@alternate ? 1 : 0]
    raise "Premature commit" if @app.scenery.visible != 0 || @e.level.encode != @base
    wait = ccall("w_tu_last_wait")
    << "Layout [@name] [side] [i] [(preview-start)*1000] [(finish-start)*1000] [wait] [@scene.submitted]" if i >= 0
    if i == 0
      raise "Capture" if !ccall("w_tu_capture",@dir+"/[@name]-[side].png")

  -> close
    if @alternate && @assigned
      @app.camera.reset(11,16,~9.0)
      @app.frame()
      raise "Full model not restored" if @app.scenery.ghost.node.detail.active != [0]
      @app.camera.reset(11,16,~21.0)
      @app.frame()
      raise "Alternate not restored" if @app.scenery.ghost.node.detail.active != [1]
    @app.commit_layout(-1)
    raise "Cancel failed" if @app.scenery.ghost != nil || @e.level.encode != @base
    @scene.close

args = argv()
raise "Use tools/bench-layout" if args.size != 3
raise "Window" if !ccall("w_tu_open","Imported layouts",1440,900,true)
begin
  a = PreviewTrial.new(args[0],args[1],args[2],false)
  b = PreviewTrial.new(args[0],args[1],args[2],true)
  16.times ->(k)
    order = k%2 == 0 ? [a,b] : [b,a]
    [4,8,16].each ->(side)
      order.each ->(trial) trial.frame(side,k-4)
  a.close
  b.close
  << "PASS imported placement preview, detail selection, zoom, visibility and cancellation"
ensure
  ccall("w_tu_close")

in Tidelight

# Replay the same three camera tracks and sky on both laps. The chart
# reads the cell IDs emitted by each pass, including off-camera casters.
+ Headlands
  ro :full, :draws, :camera_tris, :mirror_tris, :sun_tris, :packed, :channel, :trace

  -> .frames
    540

  -> new(@game)
    @game.act("map6")
    @game.act("edit")
    @game.act("lighting")
    @coast = @game.coast
    @scene = @coast.scene
    @camera = @game.camera
    @ui = @game.hud.ui
    @grid = @game.session.level.grid
    @map = Tureal:PlanView.new(@grid,240)
    @map.center(164,165)
    @scene.trace_cells(@grid.count)
    @coast.graphics.change(7)
    @coast.graphics.change(9)
    @full = true
    @channel = 0
    @gold = 0xffc475ff
    @aqua = 0x74ebcbff
    @blue = 0x78adffff
    @muted = 0x9abfcaff
    @paper = 0xfff7e6ff
    @colors = [0x355462ff,@aqua,@blue,@gold]
    @labels = ["ALL PASSES","CAMERA","REFLECTION","SUN"]
    @places = ["Glass Strait","West light","South channel"]
    @reference = {}

  -> key(k)
    @channel = k-48 if k >= 48 && k <= 51

  -> toggle
    @full = !@full
    @scene.cell_culling = !@full
    @coast.shore_lookup(!@full)

  -> view(x,y,z,span,yaw,pitch)
    @camera.reset(x,z,span)
    @camera.turn(yaw-@camera.yaw)
    @camera.tilt(pitch)
    @camera.focus(x,y,z)
    @camera.pan(0,@ui.h*~0.065)

  -> cue(i)
    @frame = i%270
    @shot = @frame / 90
    if @frame == 0
      @full = i == 0
      @scene.cell_culling = !@full
      @coast.shore_lookup(!@full)
      @scene.invalidate_geometry
      @coast.film.reset_history if @coast.film != nil
    t = (@frame%90) / ~89.0
    u = t*t*(3-2*t)
    if @shot == 0
      view(~39.5,0,~33.5,~76.0-~18.0*u,~0.24+~0.37*u,~0.84-~0.19*u)
    elsif @shot == 1
      view(21,~0.92,39,~12.6-~5.1*u,~0.66-~0.94*u,~0.68-~0.29*u)
    else
      view(61,~1.04,53,~7.7-~2.4*u,~0.17+~0.83*u,~0.44-~0.12*u)
    light = [~0.27,~0.51,~0.94][@shot]
    @game.daylight(light)
    @coast.settle
    light

  -> sample
    @trace = @scene.cell_trace
    @packed = @coast.overview.active
    film = @coast.film
    @draws = @scene.calls+film.mirror_calls+@scene.shadow_calls
    @camera_tris = @scene.submitted
    @mirror_tris = film.reflected
    @sun_tris = @scene.casters
    @now = [@camera_tris,@mirror_tris,@sun_tris,@draws]
    @reference[@frame] = @now if @full

  -> chart
    @ui.panel(30,28,268,279)
    @ui.cap(45,42,"CELLS   /   "+@labels[@channel],@paper)
    @ui.box(44,69,240,192,0x0a3444ff)
    scale = @map.scale
    # One color per ID. Camera takes precedence on the combined chart.
    bits = @channel == 0 ? 7 : [0,4,2,1][@channel]
    palette = [0,3,2,2,1,1,1,1]
    i = 0
    while i < @grid.count
      if @grid.tiles[i] != "."
        shade = palette[@trace[i] & bits]
        @ui.box(@map.left+(i%@grid.width)*scale,@map.top+(i / @grid.width)*scale,scale,scale,@colors[shade])
      i += 1
    @map.footprint(@camera).each ->(edge)
      @ui.line(edge[0],edge[1],edge[2],edge[3],3,0x031b27ba)
      @ui.line(edge[0],edge[1],edge[2],edge[3],~1.3,@paper)
    @ui.text(44,274,"0   All       1   View       2   Water       3   Sun",14,@muted,1)

  -> metric(x,y,width,index,label,accent)
    value = @now[index]
    base = @reference[@frame]
    @ui.disk(x+4,y+9,4,accent)
    @ui.cap(x+17,y,label,@muted)
    @ui.text(x,y+24,@ui.grouped(value),32,@paper,1)
    @ui.box(x,y+74,width,5,0x355462ff)
    if base != nil && base[index] > 0
      @ui.box(x,y+74,width*value / base[index],5,accent)
      if !@full
        delta = (base[index]-value)*100 / base[index]
        note = delta > 0 ? "[delta]% fewer" : "Unchanged"
        @ui.text(x,y+88,note,16,accent,1)
    if @full
      @ui.text(x,y+88,"Reference",16,@muted)

  -> draw
    w = @ui.w
    y = @ui.h-149
    chart()
    @ui.panel(w-303,28,273,143)
    @ui.cap(w-283,42,"HEADLANDS    /    TUREAL",@gold)
    name = @full ? "Whole sectors" : (@packed ? "Packed terrain" : "Cell culling")
    @ui.text(w-284,68,name,28,@paper,2)
    shared = @ui.grouped(@scene.shared_corners)
    @ui.text(w-283,108,"[shared] shared sun corners",16,@aqua,1)
    @ui.text(w-283,133,@full ? "Shore   /   25 samples" : "Shore   /   1 lookup",16,@muted,1)
    @ui.box(0,y,w,149,0x061b25f9)
    @ui.box(0,y,w,3,0x365864ff)
    @ui.box(0,y,w*(@frame+1) / 270,3,@full ? @gold : @aqua)
    @ui.cap(34,y+22,"TIDELIGHT   /   SHOT 0[@shot+1]",@gold)
    @ui.text(32,y+49,@places[@shot],34,@paper,2)
    @ui.text(34,y+109,"Tab   Switch     Space   Pause     H   Hide",15,@muted)
    col = (w-330) / 4
    metric(308,y+21,col-32,0,"VIEW TRIS",@aqua)
    metric(308+col,y+21,col-32,1,"WATER TRIS",@blue)
    metric(308+2*col,y+21,col-32,2,"SUN TRIS",@gold)
    metric(308+3*col,y+21,col-32,3,"DRAW CALLS",@paper)

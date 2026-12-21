# Alternate a full fixture, light grid and scene rebuild with the live
# editor path. Time recovery separately. Never mix readbacks with timing.
use ../game/tour
GC.enable

+ LampEdits
  -> new
    @images = argv().include?("--images")
    @log = []
    @apps = []
    @roots = []
    2.times ->(side)
      root = "build/bench-edits-"+Random.uuid.to_s
      @roots.push(root)
      game = Tidelight:App.new("assets",root,true)
      tour = Tidelight:Lanterns.new(game,"assets")
      game.act("lamps")
      game.act("lamp_select")
      game.session.editor.target(215)
      game.daylight(~0.97)
      game.animate(~0.0)
      tour.view(~15.13,~0.43,~9.38,~3.1,~0.41,~0.93)
      @apps.push(game)

  -> draw(game)
    c = game.coast
    ccall("w_tu_begin",0x0d3444ff)
    c.draw(~0.0)
    ccall("w_tu_end")
    raise "Fallback" if c.film_error != ""
    return if !@images
    data = u8[1440*900*4]
    raise "Readback" if !ccall("w_tu_read_rgba",data)
    [data,c.film.view_snapshot,c.scene.local_shadows.snapshot]

  -> change(side,field,direction)
    game = @apps[side]
    layer = game.coast.lighting.layer
    start = layer.rebuilds
    updates = layer.size_edits
    grids = layer.grid_edits
    cpu = ccall("w_tu_thread_time")
    a = ccall("w_tu_time")
    if side == 0
      game.session.editor.adjust_lamp(field,direction)
      layer.invalidate
      game.rebuild
      game.coast.film.reset_history
    else
      game.tune_lamp(field,direction)
    b = ccall("w_tu_time")
    cpu = ccall("w_tu_thread_time")-cpu
    game.session.backup
    finish = ccall("w_tu_time")
    [(b-a)*1000,cpu*1000,(finish-b)*1000,layer.rebuilds-start,layer.size_edits-updates,layer.grid_edits-grids]

  -> run
    @apps.each ->(game) draw(game)
    fields = @images ? [7,0,1,2,3,4,5,6] : [7,0,4]
    count = @images ? 2 : 48
    warm = @images ? 0 : 8
    fields.each ->(field)
      (count+warm).times ->(i)
        values = [nil,nil]
        direction = i%2 == 0 ? 1 : -1
        2.times ->(j)
          side = (i+j)%2
          sample = change(side,field,direction)
          values[side] = sample
          if !@images && i >= warm
            @log.push("Edit [field] [i-warm] [side] [sample.join(" ")]")
        raise "Width upload" if field == 7 && (values[1][3] != 0 || values[1][4] != 1)
        raise "Grid upload" if [1,2,4].include?(field) && (values[1][3] != 0 || values[1][5] != 1) && !@images
        raise "Reference" if values[0][3] != 1
        a = @apps[0]
        b = @apps[1]
        g = a.coast.scene.light_grid
        h = b.coast.scene.light_grid
        raise "Grid" if g.data != h.data || g.spreads != h.spreads || g.volumes != h.volumes
        chart = a.session.level.encode
        raise "History" if a.session.editor.past.size != b.session.editor.past.size
        raise "Save mismatch" if chart != b.session.level.encode
        @roots.each ->(root) raise "Recovery" if File.read(root+"/recovery.isle") != chart
        if @images
          raise "Render [field] [i]" if draw(a) != draw(b)
    @log.each ->(line) << line
    << "PASS [count*fields.size] paired lamp edits, grid, history, recovery, images [@images]"

  -> close
    @apps.each ->(game) game.coast.scene.close

raise "Device" if !ccall("w_tu_open","Lamp edits",1440,900,true)
begin
  edits = LampEdits.new
  begin
    edits.run
  ensure
    edits.close
ensure
  ccall("w_tu_close")

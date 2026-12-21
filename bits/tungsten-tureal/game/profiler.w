use ../lib/frame_stats
use grid_view
use timeline
in Tidelight

+ Profiler
  ro :stats, :grid, :flow, :lamp, :loupe, :magnified, :history
  ro :timeline

  -> new(@ui,@coast)
    @scene = @coast.scene
    @grid = nil
    @timeline = nil
    @flow = false
    @history = false
    @lamp = false
    @loupe = false
    @stats = Tureal:FrameStats.new
    @gold = 0xffcf70ff
    @aqua = 0x79e6d2ff
    @muted = 0x99c4c6ff
    @white = 0xfff7dfff
    reset()

  -> reset
    @extra = 0
    @last = nil
    @last_instances = @scene.instance_stats
    @grid_counts = "..."
    @stats.clear
    @timeline = Timeline.new(@ui) if @timeline != nil

  -> inspect_time
    @timeline = Timeline.new(@ui)

  -> start(editing)
    @editing = editing
    @x = editing ? 294 : 22
    @y = editing ? 87 : 177
    if @timeline != nil
      if @last != nil
        active = @coast.graphics.enhanced && @coast.film != nil
        @timeline.sample(active ? @coast.film.percent : 100)
      @last = true
      return
    @extra = @ui.h >= 830 ? 94 : 0
    now = ccall("w_tu_time")
    if @last != nil
      @stats.record((now-@last)*1000,@coast.stream_ms,@scene.shadow_ms,@scene.color_ms)
    @last = now

  -> toggle_lamp
    @lamp = !@lamp
    @history = false if @lamp
    @flow = false if @lamp
    @loupe = false if @lamp

  -> lamp_channel
    return 0 if !@lamp || @grid != nil || @coast.graphics.local == 0
    @scene.light_grid.lamp_channel(@scene.camera.x,@scene.camera.z)

  -> toggle_flow
    @flow = !@flow
    @history = false if @flow
    @lamp = false if @flow
    @loupe = false if @flow

  -> toggle_loupe
    @loupe = !@loupe
    @history = false if @loupe
    @flow = false if @loupe
    @lamp = false if @loupe

  # Follow the pointer without taking it away from the chart tools.
  # Keep the same panel footprint so it blocks the same cells as F3.
  -> camera_panel
    @ui.cap(@x+16,@y+15,"CAMERA    /    4X",@gold)
    @ui.text(@x+215,@y+13,"Shift K",16,@muted,1)
    film = @coast.film
    w = 68
    h = 36+@extra / 8
    @magnified = false
    if @coast.graphics.enhanced && film != nil && @ui.w >= w && @ui.h >= h
      sx = [[@ui.mx-w / 2,0].max,@ui.w-w].min
      sy = [[@ui.my-h / 2,0].max,@ui.h-h].min
      if film.loupe(false,sx,sy,w,h,@x+17,@y+70,4)
        @magnified = film.loupe(true,sx,sy,w,h,@x+17,@y+249+@extra / 2,4)
    if @magnified
      @ui.cap(@x+16,@y+47,"SINGLE SAMPLE",@gold)
      @ui.cap(@x+16,@y+226+@extra / 2,"TEMPORAL AA",@aqua)
    else
      @ui.text(@x+16,@y+66,"Use Enhanced and Temporal AA",17,@white,1)
      @ui.text(@x+16,@y+91,"at any render scale.",17,@white,1)
    row(409+@extra,"Opaque triangles",@ui.grouped(@scene.solid_triangles))
    row(432+@extra,"All triangles",@ui.grouped(@scene.submitted))
    @ui.text(@x+16,@y+463+@extra,"K   Motion      Shift K   Back to stats",16,@aqua,1)

  -> toggle_history
    @history = !@history
    @lamp = false
    @flow = false
    @loupe = false

  -> motion_view
    return if (!@flow && !@history) || @grid != nil
    film = @coast.film
    @visible = @coast.graphics.enhanced && film != nil && (@history ? film.history_view(~0.66) : film.flow_view(~0.66))
    if @visible
      @ui.box((@ui.w*~0.66).round,0,2,@ui.h,@aqua)

  -> inspect_grid
    @timeline = nil
    @last = nil
    if @grid == nil
      @grid = GridView.new(@scene)
    else
      @grid.adjust(291)

  -> inside?
    @ui.inside(@x,@y,307,@grid == nil ? 495+@extra : 472)

  -> ms(v)
    n = (v*100).round
    "[n / 100].[n%100 < 10 ? "0" : ""][n%100]"

  -> row(y,title,value)
    @ui.text(@x+16,@y+y,title,16,@muted)
    @ui.text(@x+162,@y+y,value,16,@white,1)

  -> draw
    if @timeline != nil
      @timeline.panel(@x,@y)
      return
    instances = @scene.instance_stats
    hits = instances[2]-@last_instances[2]
    writes = instances[3]-@last_instances[3]
    @last_instances = instances
    if @grid != nil
      @grid.panel(@ui,@x,@y)
      return
    @ui.panel(@x,@y,307,495+@extra)
    if @loupe
      camera_panel()
      return
    @ui.cap(@x+16,@y+15,"TUREAL   /   FRAME",@gold)
    @ui.text(@x+238,@y+14,"F12  ms",15,@muted,1)
    if @coast.graphics.enhanced && @coast.film != nil
      @ui.text(@x+186,@y+13,"[@coast.film.percent]%",17,@aqua,1)
    @ui.box(@x+16,@y+42,275,52,0x061b25ff)
    @ui.line(@x+16,@y+69,@x+291,@y+69,1,0x455866ff)
    @stats.samples.each_with_index ->(v,i)
      h = [[1,(v*~1.5).round].max,51].min
      @ui.box(@x+18+i*2,@y+94-h,2,h,v > 17 ? @gold : @aqua)
    @ui.text(@x+261,@y+56,"60",13,@muted)
    row(106,"p50 / p95   ms","[ms(@stats.median)] / [ms(@stats.p95)]")
    row(129,"CPU   sun / color","[ms(@stats.shadow)] / [ms(@stats.color)]")
    row(152,"Color   tris / calls","[@scene.submitted] / [@scene.calls]")
    row(175,"Sun   tris / calls","[@scene.casters] / [@scene.shadow_calls]")
    if @editing
      row(198,"Built / copied tris","[@coast.uploaded] / [@coast.copied]")
    else
      row(198,"LOD   full / low","[@scene.placements(0)] / [@scene.placements(1)]")
    stream = @coast.stream
    loaded = stream == nil ? @coast.sectors.size : stream.resident.size
    waiting = stream == nil ? 0 : stream.pending.size
    row(221,"Chunks   full / all","[loaded] / [@coast.sectors.size]")
    row(244,"Queue / CPU ms","[waiting] / [ms(@stats.stream)]")
    film = @coast.film
    if @coast.graphics.enhanced && film != nil
      row(267,"Mirror   tris / calls","[film.reflected] / [film.mirror_calls]")
      row(290,"CPU   mirror / post","[ms(film.mirror_ms)] / [ms(film.post_ms)]")
    else
      row(267,"Rendering","Standard")
    atlas = @scene.local_shadows
    if @history
      @ui.text(@x+16,@y+313,"Shift U   History",16,@white,1)
      if @visible
        @ui.text(@x+172,@y+313,"New",16,0xff8054ff,1)
        @ui.text(@x+213,@y+313,"Low",16,0x86bafaff,1)
        @ui.text(@x+252,@y+313,"High",16,@aqua,1)
      else
        @ui.text(@x+177,@y+313,"Enable TAA",16,@muted,1)
    elsif @lamp
      channel = lamp_channel()
      row(313,"U    All lights",channel == 0 ? "No map" : "Lamp [channel-15]")
    else
      row(313,"U    Lamp px / n","[atlas.pixels] / [@scene.light_grid.count+@scene.lights.size]")
    row(336,"Faces / CPU ms","[atlas.faces] / [ms(atlas.ms)]")
    field = @scene.irradiance
    row(359,field.restored ? "Grid hit / CPU ms" : "Voxels / CPU ms",field.strength > 0 ? "[field.voxels] / [ms(field.ms)]" : "Off")
    # Hold the counts through stationary frames so a one-frame cut is
    # readable. The voxel count and timing above remain instantaneous.
    if field.strength == 0
      @grid_counts = "Off"
    elsif field.restored && field.voxels == 0
      @grid_counts = "Restored"
    elsif field.voxels > 0
      @grid_counts = "[field.material_binds] / [field.calls]"
    row(382,"Grid binds / draws",@grid_counts)
    if @coast.overview.active
      size = @coast.overview.bytes / 1024
      row(405,"Packed terrain","[@ui.grouped(size)] KiB")
    else
      reused = @scene.reused+@scene.shadow_reused
      reused += film.mirror_reused if @coast.graphics.enhanced && film != nil
      row(405,"State reuse",@scene.cell_culling && @scene.culling ? "[reused] draws" : "Off")
    if @extra > 0
      row(428,"Lists hit / sent",hits < 0 || writes < 0 ? "Reset" : "[hits] / [writes]")
      active = @coast.graphics.enhanced && film != nil && film.temporal && film.motion > 0
      row(451,"Motion in / draws",active ? "[film.moving] / [film.motion_calls]" : "Off")
      row(474,"Sun shared","[@ui.grouped(@scene.shared_corners)] corners")
      row(497,"Lamp draws / blits","[atlas.calls] / [atlas.copies]")
    @ui.box(@x+16,@y+436+@extra,275,1,0x42616cff)
    mode = @scene.lod_enabled ? "Auto detail" : "Full detail"
    @ui.text(@x+16,@y+446+@extra,"F4     [mode]",17,@gold,1)
    @ui.text(@x+16,@y+469+@extra,"F2   Grid   Shift K   4x",15,@aqua,1)
    pixels = (@scene.camera.height / @scene.camera.span).round
    @ui.text(@x+187,@y+446+@extra,"[pixels] px / tile",16,@aqua)
    label = @flow ? "K   Hide motion" : "K   Motion"
    label = "Enable TAA" if @flow && !@visible
    @ui.text(@x+188,@y+469+@extra,label,15,@flow ? @gold : @muted,1)

use observatory
use gallery
use rift
use orrery
use tour
use canticle
use ../lib/hud
use ../lib/frame_stats
in Meridian

+ Player
  ro :tour, :hall, :orrery

  -> new(@assets,@shaders,record_meshes = false)
    @gallery = nil
    @vault = nil
    @rift = nil
    @orrery = nil
    @live = false
    @hall = Observatory.new(@assets,@shaders,record_meshes)
    @scene = @hall.scene
    @film = @hall.film
    @tour = Tour.new(@hall.lens)
    @ui = Tureal:Hud.new
    @stats = Tureal:FrameStats.new
    @detail = false
    @drag = false
    @elapsed = ~0.0
    @mx = 0
    @my = 0
    @gold = 0xffcd81ff
    @ink = 0xfff6daff
    @blue = 0x88dbdeff

  -> axis(a,b)
    (ccall("w_tu_down",a) ? 1 : 0)-(ccall("w_tu_down",b) ? 1 : 0)

  -> room(gallery,vault = false,rift = false,orrery = false,eclipse = false)
    @rift.beacons(false) if @tour.beacon
    if @tour.constellation
      @orrery.satellites(false)
      @orrery.pages.colors = false
      @orrery.pages.pack_indices(false)
      @orrery.pages.multi_draw(true)
    @film.supersample(1)
    @orrery = Orrery.new(@assets,@shaders,@hall.lens) if orrery && @orrery == nil
    if orrery
      @orrery.pages.stream if @live && @orrery.pages.byte_limit == 0
      @orrery.scene.reflection.invalidate
      @orrery.film.velocity(1) if @orrery.film.motion == 3 && !eclipse
    if rift && @rift == nil
      @rift = Rift.new(@assets,@shaders,@hall.lens)
      @rift.alpenglow(true) if @live
    @rift.banners(false) if @tour.silk
    @vault = Gallery.new(@assets,@shaders,@hall.lens,true) if vault && @vault == nil
    @gallery = Gallery.new(@assets,@shaders,@hall.lens) if gallery && !vault && @gallery == nil
    wing = rift ? @rift : (vault ? @vault : (gallery ? @gallery : @hall))
    wing = @orrery if orrery
    @scene = wing.scene
    @film = wing.film
    @film.reset_history
    @tour.room(gallery,vault,rift,orrery,eclipse)
    @stats.clear

  -> constellation
    room(false,false,false,true,true)
    p = @orrery.pages
    p.index_cache(16777216) if p.index_bytes == 0
    p.pack_indices(true)
    p.multi_draw(true)
    @orrery.satellites(true)
    @orrery.pendants(true)
    @orrery.pages.per_instance = true
    @orrery.coarse = false
    @orrery.pages.colors = false
    @tour.satellites

  -> submission_mode
    p = @orrery.pages
    if @tour.constellation && p.packed
      p.pack_indices(false)
    elsif p.multidraw
      p.multi_draw(false)
    else
      p.multi_draw(true)
      p.pack_indices(true) if @tour.constellation
    @stats.clear

  -> silk
    room(false,false,true)
    @tour.standards
    @rift.alpenglow(true)
    @rift.banners(true)
    @rift.gust(true)
    @film.antialias(true)
    @film.velocity(1)

  -> beacon(valley = false)
    room(false,false,true)
    @tour.beacons
    @tour.valley = valley
    @rift.coarse = false
    @rift.colors = false
    @rift.beacons(true)
    @rift.sheer(~0.85)
    @rift.paced = true
    @silk_on = false
    @close_glass = false
    @planet = false
    @metal_scale = Tureal:TraceScale.new(100,false)
    @quick = false
    @inspect_live = false
    @record_live = false
    @record_reference = false
    @scene.hardware.heterogeneous = true
    @rift.prism.solid_lenses(true)
    @rift.mist_shift = ~0.0
    @scene.hardware.transport = true
    @scene.hardware.caustics = true
    @scene.hardware.refraction = true
    @rift.prism.flex(true)
    @return_mode = @scene.hardware.available?() ? 12 : 11
    set_filters(@return_mode)
    @map_air = false
    @gate_target = ~0.0
    @film.antialias(true)
    @film.velocity(1)
    @film.shadows = true
    @scene.channel_view = 0
    @beacon_title = @elapsed
    beacon_view(0)

  # Change the light reaching the camera without changing the surface
  # pass, time, shadow maps or the lamps themselves.
  -> set_filters(mode)
    @close_glass = false if mode == 0
    return if @rift.prism.mode == mode
    if mode != 0
      @silk_on = false
      @rift.signal(false,false)
    @rift.filters(mode)
    if @tour.filters != (mode != 0)
      @tour.filters = mode != 0
      @tour.cue(~0.0)
    beacon_view(0)

  -> inspection_camera
    if @planet
      Beacon.planet_camera(@tour.lens)
    elsif @rift.prism.mode >= 12
      Beacon.flute_camera(@tour.lens)
    else
      Beacon.detail_camera(@tour.lens)

  -> filter_label
    ["Off","Clear glass","Colored glass","Screen only","Room refraction","Caustics","Weighted glass","Receiver",
      "Twin beams","Sky only","Traced rays","Planetarium","Metal textures","Metal flat"][@rift.prism.mode]

  -> beacon_view(mode)
    @beacon_view = mode
    @film.air_split = mode == 4 ? ~1.0 : ~0.0
    @film.world_split = mode == 1 ? ~0.5 : (mode == 2 ? ~1.0 : ~0.0)
    @film.scatter_split = mode == 5 ? ~1.0 : ~0.0
    @film.scatter_only = mode == 3
    @film.reset_history
    @stats.clear

  -> input(dt)
    @ui.read
    @detail = !@detail if ccall("w_tu_key",290) || ccall("w_tu_key",72)
    if ccall("w_tu_key",32)
      @inspect_live = false
      @film.supersample(1)
      @tour.pause
      if @tour.beacon && @close_glass
        @close_glass = false
        @tour.cue(~0.0)
        set_filters(@return_mode)
    @tour.relight if ccall("w_tu_key",78)
    @tour.muted = !@tour.muted if ccall("w_tu_key",77)
    if ccall("w_tu_key",82)
      if @tour.beacon && @rift.prism.mode >= 12
        @scene.hardware.refraction = !@scene.hardware.refraction
      else
        @film.reflections = !@film.reflections
    @film.shadows = !@film.shadows if ccall("w_tu_key",75)
    if !@tour.rift
      @scene.irradiance.gain(@scene.irradiance.strength == 0 ? ~1.0 : ~0.0) if ccall("w_tu_key",73)
      if ccall("w_tu_key",89)
        field = @scene.irradiance
        field.iterations(field.bounces%4+1)
        @film.reset_history
    if ccall("w_tu_key",74)
      @film.supersample(1)
      @film.antialias(!@film.temporal)
    if ccall("w_tu_key",295)
      @film.supersample(1)
      @film.antialias(true)
      @film.velocity(1)
      @film.reconstruct(!@film.reconstruction)
      @stats.clear
    if @tour.beacon && @rift.prism.mode >= 12 && ccall("w_tu_key",299)
      @metal_scale.cycle
      @stats.clear
    elsif ccall("w_tu_key",299)
      @film.supersample(1)
      @film.antialias(true)
      choices = [100,83,75,67,50,0,-1]
      current = @film.scale_mode
      @film.render_scale(choices[(choices.index(current)+1)%choices.size])
      @stats.clear
    if ccall("w_tu_key",296)
      @tour.pause if !@tour.paused
      @film.supersample(@film.grid > 1 ? 1 : 5)
      @stats.clear
    @scene.local_shadows.resolution(@scene.local_shadows.quality == 0 ? 256 : 0) if ccall("w_tu_key",76)
    @film.bloom = !@film.bloom if ccall("w_tu_key",66)
    @film.shafts = !@film.shafts if ccall("w_tu_key",71)
    @scene.channel_view = (@scene.channel_view+1) % 3 if ccall("w_tu_key",84)
    ccall("w_tu_full") if ccall("w_tu_key",70)
    if ccall("w_tu_key",257)
      @tour.cue(@tour.time)
      if @tour.beacon && @close_glass
        inspection_camera()
    room(true) if ccall("w_tu_key",54)
    room(true,true) if ccall("w_tu_key",55)
    room(false,false,true) if ccall("w_tu_key",56)
    room(false,false,false,true) if ccall("w_tu_key",57)
    room(false,false,false,true,true) if ccall("w_tu_key",48)
    silk() if ccall("w_tu_key",297)
    constellation() if ccall("w_tu_key",300)
    beacon() if ccall("w_tu_key",301)
    @rift.reuse_sun = !@rift.reuse_sun if @tour.beacon && ccall("w_tu_key",291)
    if @tour.beacon && ccall("w_tu_key",258)
      set_filters(0) if @rift.prism.mode >= 12
      beacon_view((@beacon_view+1)%6)
    if @tour.beacon
      lamp = ccall("w_tu_key",292)
      shutter = ccall("w_tu_key",293)
      if ccall("w_tu_key",294)
        set_filters(11) if @rift.prism.mode >= 12
        @map_air = !@map_air
      if ccall("w_tu_key",91)
        set_filters(0) if @rift.prism.mode >= 12
        field = @film.world_air
        field.angular_samples(field.directions == 26 ? 6 : 26)
        @map_air = true
        beacon_view(0)
      if ccall("w_tu_key",47) && @scene.hardware.available?()
        if @close_glass
          @close_glass = false
          @tour.pause if @resume_glass
          @tour.cue(~0.0)
        @map_air = false
        set_filters(@rift.prism.mode >= 12 ? 11 : 12)
        @stats.clear
      planet = ccall("w_tu_key",44)
      if planet || ccall("w_tu_key",46)
        if @close_glass && @planet == planet
          @close_glass = false
          @tour.pause if @resume_glass
          @tour.cue(~0.0)
          set_filters(@return_mode)
        else
          @return_mode = @rift.prism.mode >= 12 ? 12 : 11 if !@close_glass
          @resume_glass = !@tour.paused if !@close_glass
          @close_glass = true
          @planet = planet
          @tour.pause if !@tour.paused
          set_filters(@return_mode == 12 ? 12 : (planet ? 10 : 4))
          @tour.cue(~0.0)
          inspection_camera()
        @map_air = false
        beacon_view(0)
      if ccall("w_tu_key",45)
        if @rift.prism.mode >= 12
          set_filters(@rift.prism.mode == 12 ? 13 : 12)
        elsif @close_glass
          high = @planet ? 10 : 4
          set_filters(@rift.prism.mode == high ? high-1 : high)
        else
          set_filters(@rift.prism.mode == 0 ? 11 : @rift.prism.mode%11+1)
      if ccall("w_tu_key",93)
        set_filters(0)
        @silk_on = !@silk_on
        @map_air = true
        beacon_view(0)
      if ccall("w_tu_key",61)
        if @tour.filters
          set_filters(0)
          @rift.sheer(~0.85)
        elsif @rift.pierced
          @rift.sheer(~0.85)
        elsif @rift.silk_opacity == ~0.85
          @rift.sheer(~0.35)
        else
          @rift.cutout(@rift.silk_opacity == nil)
        @silk_on = true
        @map_air = true
        beacon_view(0)
      if ccall("w_tu_key",298)
        field = @film.world_air
        field.follow(field.lead == nil ? ~14.0 : nil)
        @map_air = true
        beacon_view(0)
      if lamp || shutter
        if !@rift.signal_lit
          @silk_on = false
          set_filters(0)
          @tour.cue(~20.5)
          @tour.pause if !@tour.paused
          @rift.signal(true,false)
          @map_air = true
          beacon_view(0)
        elsif lamp
          @rift.signal(false,false)
        @gate_target = shutter && @gate_target == 0 ? ~1.0 : ~0.0
        @stats.clear
      if @rift.signal_lit && @rift.closure != @gate_target
        step = dt / ~1.25
        d = @gate_target-@rift.closure
        @rift.shutter(d.abs <= step ? @gate_target : @rift.closure+(d > 0 ? step : -step))
    if @tour.beacon && ccall("w_tu_key",89)
      if @rift.prism.mode >= 12
        @scene.hardware.heterogeneous = !@scene.hardware.heterogeneous
      else
        @film.scattering(@film.air_orders == 6 ? 2 : @film.air_orders+1)
        beacon_view(0) if @beacon_view == 5 || @beacon_view == 4
      @stats.clear
    if @tour.beacon && ccall("w_tu_key",79)
      if @rift.prism.mode >= 12
        @rift.prism.solid_lenses(!@rift.prism.solid)
      else
        @rift.fog_bank(!@rift.dense)
      @stats.clear
    @rift.gust(!@rift.wind) if @tour.silk && ccall("w_tu_key",79)
    if ccall("w_tu_key",88)
      @film.supersample(1)
      @film.antialias(true)
      @film.velocity((@film.motion+1)%(@tour.eclipse ? 4 : 3))
    if @tour.orrery
      p = @orrery.pages
      if @tour.constellation && ccall("w_tu_key",292)
        p.per_instance = !p.per_instance
        @film.reset_history
        @stats.clear
      if @tour.constellation && ccall("w_tu_key",293)
        @orrery.pendants(!@orrery.chimes)
        @stats.clear
      less = ccall("w_tu_key",91)
      if less || ccall("w_tu_key",93)
        limits = [63,191,p.capacity]
        step = less ? -1 : 1
        p.detail_limit(limits[(limits.index(p.limit)+3+step)%3])
        @orrery.coarse = false
        @film.reset_history
      submission_mode() if ccall("w_tu_key",298)
      @scene.irradiance.reuse_paths = !@scene.irradiance.reuse_paths if ccall("w_tu_key",80)
      @scene.irradiance.local_updates = !@scene.irradiance.local_updates if ccall("w_tu_key",291)
      if ccall("w_tu_key",294) && @scene.irradiance.extended
        @scene.irradiance.cell_visibility = !@scene.irradiance.cell_visibility
        @film.reset_history
      if @tour.eclipse && ccall("w_tu_key",85)
        @film.reactive = !@film.reactive
        @film.reset_history
      if ccall("w_tu_key",86)
        @orrery.pages.colors = !@orrery.pages.colors
        @film.reset_history
      if ccall("w_tu_key",67)
        @orrery.coarse = !@orrery.coarse
        @film.reset_history
      if ccall("w_tu_key",90)
        @scene.irradiance.extended = !@scene.irradiance.extended
        @film.reset_history
      @orrery.aperture(!@orrery.shutter.visible) if ccall("w_tu_key",79)
    elsif @tour.beacon && @rift.prism.mode >= 12
      rt = @scene.hardware
      if ccall("w_tu_key",90)
        rt.shadow_limit = rt.shadow_limit == 0 ? 1048576 : 0
        @stats.clear
      if ccall("w_tu_key",85) && !@close_glass
        @tour.valley = !@tour.valley
        @tour.cue(@tour.time)
        @stats.clear
      if ccall("w_tu_key",73)
        if @tour.paused
          @inspect_live = !@inspect_live
        else
          @quick = !@quick
        @stats.clear
      rt.transport = !rt.transport if ccall("w_tu_key",80)
      rt.caustics = !rt.caustics if ccall("w_tu_key",67)
      @rift.prism.flex(!@rift.prism.flexing) if ccall("w_tu_key",86)
    elsif @tour.rift
      if ccall("w_tu_key",90)
        @rift.pages.multi_draw(!@rift.pages.multidraw)
        @stats.clear
      @rift.alpenglow(!@rift.enhanced) if ccall("w_tu_key",85)
      @rift.atmosphere(!@rift.haze,@rift.contacts) if ccall("w_tu_key",80)
      @rift.atmosphere(@rift.haze,!@rift.contacts) if ccall("w_tu_key",73)
      if ccall("w_tu_key",86)
        @rift.colors = !@rift.colors
        @film.reset_history
      if ccall("w_tu_key",67)
        @rift.coarse = !@rift.coarse
        @film.reset_history
    elsif @tour.vault || !@tour.gallery
      @scene.reflection.enabled = !@scene.reflection.enabled if ccall("w_tu_key",80)
    if @tour.vault
      @vault.roughness = @vault.roughness < ~0.2 ? ~0.49 : ~0.082 if ccall("w_tu_key",85)
      @vault.mobile.visible = !@vault.mobile.visible if ccall("w_tu_key",79)
    5.times ->(i)
      if ccall("w_tu_key",49+i)
        room(false) if @tour.gallery || @tour.rift || @tour.orrery
        @film.reset_history
        @tour.cue(~6.0*i)
    speed = dt*(ccall("w_tu_down",340) ? 12 : 4)
    dx = axis(262,263)*dt
    dy = axis(265,264)*dt
    if @ui.held && @drag
      dx += (@ui.mx-@mx)*~0.0037
      dy += (@my-@ui.my)*~0.0037
    @mx = @ui.mx
    @my = @ui.my
    @drag = @ui.held
    @tour.fly(speed*axis(87,83),speed*axis(68,65),speed*axis(69,81),dx,dy,ccall("w_tu_wheel")*~2.0)

  -> enabled(flag)
    flag ? "on" : "off"

  -> row(y,title,value)
    @ui.text(49,y,title,17,0xb6c8c9ff)
    @ui.text(240,y,value,17,@ink,3)

  -> panel
    @ui.box(26,25,357,564,0x07151bf1)
    @ui.box(26,25,357,2,@gold)
    name = @tour.rift ? "RIFT" : (@tour.vault ? "SILVER" : (@tour.gallery ? "GALLERY" : "MERIDIAN"))
    name = @tour.eclipse ? "ECLIPSE" : "ORRERY" if @tour.orrery
    name = "BEACON" if @tour.beacon
    name = "SILK" if @tour.silk
    name = "CONSTELLATION" if @tour.constellation
    @ui.cap(49,46,"TUREAL    /    [name]",@gold)
    @ui.text(308,43,"H   x",18,@blue,1)
    if @tour.beacon && @rift.prism.mode >= 12
      rt = @scene.hardware
      s = rt.stats
      w = s[15]
      h = s[16]
      @ui.text(49,76,"[w] x [h]    /    METAL RT",17,@ink,3)
      @ui.line(49,109,359,109,1,0x42626dff)
      @ui.cap(49,127,"METAL FLIGHT",@blue)
      row(151,"Triangles",@ui.grouped(s[2]))
      row(173,"Z   Batched rays",s[20] > 0 ? @ui.grouped(s[21]) : "inline")
      host = (ccall("w_tu_interval_ms")*10).round / ~10.0
      swap = (ccall("w_tu_present_ms")*10).round / ~10.0
      row(195,"Host / swap ms","[host] / [swap]")
      row(217,"U   Camera",@tour.valley ? "valley" : "beacon")
      @ui.line(49,248,359,248,1,0x42626dff)
      @ui.cap(49,265,"FRAME TIMING",@blue)
      row(289,"GPU / wait ms","[(s[6]*10).round / ~10.0] / [(s[7]*10).round / ~10.0]")
      row(310,"Median / p95 ms","[(@stats.median*10).round / ~10.0] / [(@stats.p95*10).round / ~10.0]") if @stats.size > 0
      preset = s[17] == 1 ? "live" : "reference"
      row(331,"I   Shading","[preset]  [s[19]]x")
      row(352,@metal_scale.automatic ? "F10  Auto scale" : "F10  Render scale","[rt.percent]%")
      row(373,"P   Mist    Y   Density",!rt.transport ? "off" : (rt.heterogeneous ? "variable" : "uniform"))
      row(394,"C   Caustic samples",@ui.grouped(s[11]))
      row(415,"R   Refraction",enabled(rt.refraction))
      row(436,"V   Deformation",enabled(@rift.prism.flexing))
      row(457,".   Lens    ,   Planet","-   Textures")
      navigation()
      return
    @ui.text(49,76,"[@film.width] x [@film.height]     HDR   /   RGBA16F",17,@ink,3)
    @ui.line(49,109,359,109,1,0x42626dff)
    @ui.cap(49,127,"GEOMETRY",@blue)
    @ui.text(240,126,"triangles / draws",14,@blue,3)
    row(151,"Camera","[@scene.submitted] / [@scene.calls]")
    if @ui.w >= 840
      x = @ui.w-412
      y = @ui.h-138
      @ui.box(x,y,386,112,0x06131df2)
      mode = @film.reconstruction ? "reconstructed" : "previous"
      mode = "spatial" if !@film.temporal
      mode = "diagnostic" if @film.temporal && @film.motion >= 2
      mode = "paused" if @film.grid > 1
      @ui.text(x+18,y+13,"F6    Temporal AA",17,@ink,1)
      @ui.text(x+226,y+13,mode,17,@blue,1)
      @ui.text(x+18,y+43,"F7    Still reference",17,@ink,1)
      @ui.text(x+226,y+43,@film.grid > 1 ? "25 samples" : "off",17,@blue,1)
      scale = @film.grid > 1 ? 100 : @film.percent
      label = @film.automatic? && @film.grid == 1 ? "Auto" : "Render scale"
      label = "Fast" if @film.scale_mode == -1 && @film.grid == 1
      @ui.text(x+18,y+73,"F10   [label]    [scale]%",17,@ink,1)
      @ui.text(x+226,y+73,"[@film.raster_width] x [@film.raster_height]",17,@blue,1)
    if @tour.orrery
      p = @orrery.pages
      if @ui.w >= 840 && @scene.irradiance.using_paths
        @ui.path_panel(@scene.irradiance,@ui.w-412,25)
        @ui.box(@ui.w-412,211,386,62,0x06131df2)
        scope = @scene.irradiance.local_updates ? "affected paths" : "all paths"
        @ui.text(@ui.w-394,216,"F2   Next roof change      /      [scope]",17,@ink,1)
        mode = @scene.irradiance.cell_visibility ? "all cells" : "three samples"
        mode = "short rays" if !@scene.irradiance.extended
        @ui.text(@ui.w-394,241,"F5   Probe visibility         /      [mode]",17,@ink,1)
      if @ui.w >= 840 && @ui.h >= 580
        x = @ui.w-412
        mode = p.multidraw ? "Multi-draw" : "Individual"
        mode = "Packed" if @tour.constellation && p.packed
        @ui.box(x,287,386,246,0x06131df2)
        @ui.cap(x+18,300,"F9    /    MESH SUBMISSION",@gold)
        @ui.text(x+253,298,mode,17,@ink,1)
        calls = [@scene.shadow_calls,@film.mirror_calls,@scene.calls,@film.motion_calls]
        ["Sun","Mirror","Camera","Motion"].each_with_index ->(pass,i)
          @ui.text(x+18+90*i,331,pass,16,@blue,1)
          @ui.text(x+18+90*i,355,calls[i].to_s,18,@ink,3)
        usage = "[p.resident_bytes / 1024] of [p.buffer_bytes / 1024] KiB resident"
        if @tour.constellation
          usage = "[@orrery.index_ranges] of [@orrery.source_ranges] ranges    /    [@orrery.index_upload / 1024] KiB written"
        @ui.text(x+18,395,p.colors ? "Color labels use individual material draws" : usage,16,@ink)
        @ui.line(x+18,426,x+367,426,1,0x42626dff)
        if @tour.constellation
          cut = p.per_instance ? "Per copy" : "Shared"
          @ui.text(x+18,438,"F3   [cut]     F4   [p.active_placements] copies",17,@blue,1)
          shared = @ui.grouped(p.triangles*p.active_placements)
          actual = @ui.grouped(p.placed_triangles)
          @ui.text(x+18,467,"[actual] of [shared] triangles",17,@ink)
          @ui.text(x+18,497,"Brackets   [p.limit] pages    /    before culling",16,@gold,1)
        else
          @ui.text(x+18,438,"1 placement    /    [p.limit] page limit",17,@blue,1)
          @ui.text(x+18,467,"[p.restores] restored    /    [p.avoided_bytes / 1024] KiB saved",17,@ink)
          @ui.text(x+18,497,"Brackets   Detail     F11   Constellation",16,@gold,1)
      row(173,"Mesh pages","[p.resident] / [p.tree.count]")
      row(195,"Clusters / new","[p.placed_drawn] / [p.uploads]")
      row(217,"Queued / sent KiB","[p.queued_bytes / 1024] / [p.uploaded_bytes / 1024]")
      @ui.line(49,248,359,248,1,0x42626dff)
      @ui.cap(49,265,"RENDER PASSES",@blue)
      row(289,"V   Cluster colors",enabled(p.colors))
      row(310,"C   Geometry",@orrery.coarse ? "root only" : "streamed")
      row(331,"X   Vectors",@film.temporal && @film.grid == 1 ? ["camera","objects","velocity","mask"][@film.motion] : "off")
      if @tour.eclipse
        row(352,"U   Reactive AA",enabled(@film.reactive))
      else
        row(352,"J   Temporal AA",enabled(@film.temporal))
      row(373,"I   Light   Y   Bounces","[@scene.irradiance.passes]")
      row(394,"Z   Long rays + sky",enabled(@scene.irradiance.extended))
      row(415,"O   Roof",@orrery.shutter.visible ? "closed" : "open")
      row(436,"P   Light paths",@scene.irradiance.traces > 0 ? "tracing" : (@scene.irradiance.passes == 0 ? "off" : "reused"))
      row(457,"Median / p95 ms","[(@stats.median*10).round / ~10.0] / [(@stats.p95*10).round / ~10.0]") if @stats.size > 0
      navigation()
      return
    if @tour.rift
      row(173,"Resident / total","[@rift.pages.resident] / [@rift.pages.count]")
    elsif @tour.vault
      row(173,"Cube  [@scene.reflection.faces] faces","[@scene.reflection.triangles] / [@scene.reflection.calls]")
    else
      row(173,"Planar reflection","[@film.reflected] / [@film.mirror_calls]")
    if @tour.beacon
      row(195,"F2   Sun map",@rift.redisplayed ? "frame held" : (@scene.sun_cached ? "reused" : (@rift.reuse_sun ? "refreshed" : "always draw")))
    else
      row(195,"Sun  [@scene.shadow_size] px","[@scene.casters] / [@scene.shadow_calls]")
    if @stats.size > 0
      row(217,"Median / p95 ms","[(@stats.median*10).round / ~10.0] / [(@stats.p95*10).round / ~10.0]")
    @ui.line(49,248,359,248,1,0x42626dff)
    @ui.cap(49,265,"RENDER PASSES",@blue)
    if @tour.rift
      if @tour.beacon
        row(289,"O   Fog density",@rift.dense ? "heavy" : "light")
      else
        row(289,"U   Alpenglow",enabled(@rift.enhanced))
      row(310,"P   Valley mist",enabled(@rift.haze))
      row(331,"I   Contact shading",enabled(@rift.contacts))
      if @tour.beacon
        row(352,"Tab    Scattering",["world","split","camera","indirect","sun only","single"][@beacon_view])
        row(373,"L   Lamp shadows",enabled(@film.shadows && @scene.local_shadows.quality > 0))
      elsif @tour.silk
        row(352,"O   Wind",enabled(@rift.wind))
        row(373,"X   Motion",["camera","per vertex","vectors"][@film.motion])
      else
        row(352,"V   Page colors",enabled(@rift.colors))
        row(373,"C   Geometry",@rift.coarse ? "root only" : "streamed")
      if @tour.beacon
        active = @film.air_split == 0 && @film.scatter_split < 1 && @rift.haze && @scene.channel_view == 0
        grid = @film.world_split < 1 ? "64x32x64" : "[@film.scatter_width]x[@film.scatter_height]x32"
        row(394,"Y   Orders",active ? "[@film.air_orders] / [grid]" : "inactive")
        row(415,"F3  Lamp   F4  Gate",@rift.signal_lit ? "[(@rift.closure*100).round]% shut" : "off")
        material = @rift.cloth_time == nil ? "off" : silk_label()
        if @tour.filters
          row(436,"-  Glass    .  Detail",filter_label())
        else
          row(436,"\[ Rays   ] Silk   = Fabric","[@film.world_air.directions] / [material]")
      else
        row(394,"Drawn / new pages","[@rift.pages.drawn] / [@rift.pages.uploads]")
        row(415,"R   Reflection",enabled(@film.reflections))
        row(436,"Z   Terrain calls",@rift.pages.multidraw ? "multi-draw" : "per page")
      if @tour.beacon
        row(457,"F5   Map   F9   Grid",@film.world_air.lead == nil ? "fixed" : "moving")
      else
        row(457,"J   Temporal AA",enabled(@film.temporal))
      navigation()
      return
    if @tour.vault
      row(289,"P   Room reflections",enabled(@scene.reflection.enabled))
    else
      row(289,"R   Reflection",enabled(@film.reflections))
    row(310,"K   Shadows",enabled(@film.shadows))
    if @tour.vault
      row(331,"U   Finish",@vault.roughness < ~0.2 ? "polished" : "satin")
    else
      row(331,"G   Light shafts",@film.shadows ? enabled(@film.shafts) : "needs shadows")
    row(352,"B   Bloom",enabled(@film.bloom))
    row(373,"T   Material",["textured","plain","normals"][@scene.channel_view])
    row(394,"N   Light",["cycle","night","day"][@tour.lighting])
    if @tour.vault
      row(415,"O   Moving light",enabled(@vault.mobile.visible))
    else
      row(415,"L   Local shadows",@film.shadows ? enabled(@scene.local_shadows.quality > 0) : "needs shadows")
    available = @film.shadows && @scene.channel_view == 0
    row(436,"I   Light   Y   Bounces",available ? "[@scene.irradiance.passes]" : "inactive")
    row(457,"J   Temporal AA",enabled(@film.temporal))
    navigation()

  -> navigation
    @ui.line(49,480,359,480,1,0x42626dff)
    @ui.text(49,486,"WASD  Move     Q/E  Lift     Drag  Look",16,@ink)
    @ui.text(49,508,"1–5 Hall   6 Gallery   7 Silver   8 Rift   9 Orrery   0 Eclipse",12,@ink)
    @ui.text(49,530,"Space  Pause    M  Music     F  Fullscreen",16,@ink)
    extra = @tour.rift || @tour.orrery ? "Enter   Resume tour" : (!@tour.gallery ? "P  Room reflections  "+enabled(@scene.reflection.enabled) : "H  Hide controls")
    extra = "F8  Silk     Enter  Tour" if @tour.rift || @tour.orrery
    extra = "F8  Silk     P  Room "+enabled(@scene.reflection.enabled) if !@tour.rift && !@tour.orrery && !@tour.gallery
    @ui.text(49,552,extra+"       Esc  Exit",16,@ink)

  -> title(t,interactive)
    return if t >= ~5.3 || @tour.gallery || @tour.rift || @tour.orrery
    alpha = [~1.0,(~5.3-t) / ~1.2].min
    y = @ui.h-124
    @ui.box(0,y-19,423,105,0x06111800+(173*alpha).round)
    @ui.box(44,y,29,2,0xffcd8100+(255*alpha).round)
    @ui.text(89,y-7,"T U R E A L     /     0 1",16,0xffcd8100+(255*alpha).round,1,1)
    @ui.text(41,y+13,"MERIDIAN",49,0xfff5dd00+(255*alpha).round,2,6)
    if interactive
      @ui.box(@ui.w-248,y+37,248,49,0x06111800+(173*alpha).round)
      @ui.text(@ui.w-225,y+53,"H    Controls and metrics",17,0xfff5dd00+(255*alpha).round,1)

  -> draw(title_age = ~0.0)
    if @live && @tour.beacon && @rift.prism.mode >= 12 && !@tour.paused && title_age >= ~3.8 && !@detail && !@close_glass && !@rift.signal_lit && @metal_scale.percent == 100
      ccall("w_tu_begin_film")
    else
      ccall("w_tu_begin",0x020912ff)
    if @tour.orrery
      @orrery.draw(@tour.time,@tour.darkness,@tour.eclipse)
    elsif @tour.rift
      if @tour.beacon && @rift.prism.mode >= 12
        rt = @scene.hardware
        moving = @live && !@tour.paused
        rt.percent = moving ? @metal_scale.percent : 100
        rt.interactive = @live ? (moving ? @quick : @inspect_live) : @record_live
        rt.samples = moving || rt.interactive || @record_reference ? 1 : 4
        rt.pipeline = moving
      @rift.draw(@tour.time,@tour.darkness,@tour.paused)
      if @live && @tour.beacon && @rift.prism.mode >= 12 && !@tour.paused
        s = @scene.hardware.stats
        @metal_scale.sample(s[6],s[7])
    elsif @tour.vault
      @vault.draw(@tour.time,@tour.darkness)
    elsif @tour.gallery
      @gallery.draw(@tour.time,@tour.darkness)
    else
      @hall.draw(@tour.time,@tour.darkness)

  # Run the same streaming, lighting, native compositor and title as
  # playback. Drive absolute camera poses so runs see identical motion.
  -> beacon_benchmark(sectors,valley)
    raise "Beacon requires Metal ray tracing for this benchmark" if !@scene.hardware.available?()
    beacon(valley)
    @live = true
    @rift.stream(321)
    @scene.hardware.shadow_limit = 0 if Env.get("TUREAL_INLINE_SHADOWS") == "1"
    offset = sectors == 2 ? ~5.0 : ~0.0
    total_rays = 0
    peak_rays = 0
    spills = 0
    capacity = 0
    batched = 0
    direct = 0
    specialized = 0
    score = Canticle.new
    log_frames = Env.get("TUREAL_FRAME_LOG") == "1"
    quiet = Env.get("TUREAL_QUIET_PROFILE") == "1"
    raise "Cannot open the stereo output device" if !Tureal:Audio.connect(quiet)
    signal = 0
    played = 0
    starved = 0
    rows = []
    clock = Tureal:SwapClock.new
    (30+300*sectors).times ->(i)
      @tour.cue((i-30) / ~60.0-offset)
      @ui.read
      @rift.cloth(nil)
      if i == 30
        played = Tureal:Audio.played_frames
        starved = Tureal:Audio.underrun_frames
        signal = Tureal:Audio.signal_frames
      draw_start = ccall("w_tu_time")
      draw(i / ~60.0)
      direct += 1 if i >= 30 && ccall("w_tu_direct")
      mix_start = ccall("w_tu_time")
      score.live(false)
      mix_ms = (ccall("w_tu_time")-mix_start)*1000
      beacon_title(i / ~60.0,true)
      end_start = ccall("w_tu_time")
      ccall("w_tu_end")
      finished = ccall("w_tu_time")
      rt = @scene.hardware
      s = rt.stats
      raise "Expected native reference Metal at frame [i] [s]" if s[15] != 1920 || s[16] != 1080 || s[17] != 0 || s[19] != 1 || rt.percent != 100
      if i >= 30
        specialized += s[18]
        capacity = s[20] if s[20] > capacity
        batched += 1 if s[20] > 0
        total_rays += s[21]
        peak_rays = s[21] if s[21] > peak_rays
        spills += s[22]
      raise "Missing lighting or motion" if s[8] == 0 || s[10] == 0 || s[11] == 0 || s[12] == 2
      interval = ccall("w_tu_interval_ms")
      request = clock.step_ms(interval,ccall("w_tu_swap_tail_ms"),ccall("w_tu_backlog"))
      @stats.record(interval,0,0,0)
      if i >= 30
        # Preserve consecutive wall-clock samples. Defer printing until
        # after the device closes so logging cannot stall the measured loop.
        draw_ms = (mix_start-draw_start)*1000-s[7]
        before_ms = interval-(finished-draw_start)*1000
        rows.push([interval,s[6],request,ccall("w_tu_swap_interval_ms"),s[7],mix_ms,
          before_ms,draw_ms,ccall("w_tu_flush_ms"),ccall("w_tu_throttle_ms"),ccall("w_tu_present_ms"),
          (end_start-mix_start)*1000-mix_ms,s[21],s[22]])
    count = Tureal:Audio.played_frames-played
    lost = Tureal:Audio.underrun_frames-starved
    active = Tureal:Audio.signal_frames-signal
    Tureal:Audio.close
    route = valley ? "Valley" : "Beacon"
    << "[route] 1920 x 1080, reference, one primary sample, 30 warm-up frames, [specialized] specialized"
    << "Audio 48000 Hz stereo, [count] frames consumed, [lost] underrun frames"
    << "Batched shadows [batched] frames, [total_rays] rays, peak [peak_rays] of [capacity], [spills] inline spills"
    << "Score [active] nonzero stereo frames, quiet monitor [quiet]"
    raise "No score consumed" if count <= 0 || active <= 0
    << "Metal drawable [direct] frames"
    flight_report("Circuit",rows)
    sectors.times ->(k) flight_report("Sector [k+1]",rows.slice(k*300,300))
    raise "Audio underrun during profile" if lost > 0
    if log_frames
      << "Frame number host gpu request return wait mix prep draw flush pace present title queued overflow"
      rows.each_with_index ->(r,k)
        << "Frame [k] [r.map(->(v) (v*~1000.0).round / ~1000.0).join(" ")]"

  -> flight_report(label,rows)
    total = ~0.0
    late = 0
    over = 0
    stalls = 0
    within = 0
    # The mean can hide a stall followed by a short recovery frame.
    rolling = ~0.0
    slowest = ~0.0
    streak = 0
    longest = 0
    rows.each_with_index ->(r,i)
      total += r[0]
      rolling += r[0]
      rolling -= rows[i-60][0] if i >= 60
      slowest = rolling if i >= 59 && rolling > slowest
      streak = r[0] > ~18.5 ? streak+1 : 0
      longest = streak if streak > longest
      late += 1 if r[0] > ~18.5
      over += 1 if r[1] > ~1000.0 / 60
      within += 1 if r[0] > ~18.5 && r[1] <= ~1000.0 / 60
      stalls += 1 if r[0] > ~2000.0 / 60
    << "[label] [rows.size] frames, [(rows.size*100000 / total).round / ~100.0] fps, [late] over 18.5 ms, [over] GPU over budget"
    << "[label] slowest 60 frames [(~6000000.0 / slowest).round / ~100.0] fps, longest late streak [longest]"
    << "[label] [within] late with GPU in budget, [stalls] host intervals above 33.33 ms"
    ["host","GPU","request","return","wait","mix","prep","draw","flush","pace","present","title"].each_with_index ->(key,i)
      a = rows.map(->(r) (r[i]*1000).round / ~1000.0).sort
      n = a.size
      << "[label] [key] ms median [a[(n-1) / 2]] p95 [a[(n*95-1) / 100]] p99 [a[(n*99-1) / 100]] max [a.last]"

  -> run
    @live = true
    @orrery.pages.stream if @tour.orrery && @orrery.pages.byte_limit == 0
    @rift.alpenglow(true) if @tour.rift && !@tour.beacon
    score = Canticle.new
    audio = Tureal:Audio.connect
    clock = Tureal:SwapClock.new
    animation = Tureal:AnimationClock.new
    while !ccall("w_tu_quit") && !ccall("w_tu_key",256)
      interval = ccall("w_tu_interval_ms")
      queue = ccall("w_tu_backlog")
      step = clock.step_ms(interval,ccall("w_tu_swap_tail_ms"),queue)
      @film.frame_time(interval,queue) if !@tour.beacon || !@tour.paused
      @stats.record(interval,0,@scene.shadow_ms,@scene.color_ms)
      dt = queue >= 0 ? animation.advance(step,queue)*~0.001 : ccall("w_tu_dt")
      dt = ~0.1 if dt > ~0.1
      @elapsed += dt
      @tour.advance(dt)
      input(dt)
      @rift.cloth(@silk_on ? @tour.time : nil) if @tour.beacon
      draw(@tour.beacon ? @elapsed-@beacon_title : ~0.0)
      # Initial shader compilation can take longer than the PCM ring.
      # Start playback once the first image is ready.
      score.live(@tour.muted) if audio
      if @detail
        panel()
      elsif @tour.beacon
        beacon_title(@elapsed-@beacon_title,true)
      elsif @tour.constellation && @ui.w >= 1070
        p = @orrery.pages
        phase = p.packed ? "Packed ranges" : (p.multidraw ? "Page ranges" : "Single draws")
        phase = "Shared detail" if !p.per_instance
        phase = "Cluster view" if p.colors
        Constellation.legend(@ui,@orrery,phase,p.per_instance && !p.colors)
      else
        title(@elapsed,true)
      ccall("w_tu_end")

  -> snap(path,t,info = false)
    @tour.cue(t)
    draw()
    panel() if info
    ok = ccall("w_tu_capture",path+".png")
    ccall("w_tu_end")
    raise "Could not export [path]" if !ok

  -> silver(dir)
    File.mkdir_p(dir)
    room(true,true)
    snap(dir+"/silver",~0.0)
    raise "Expected six captured faces" if @scene.reflection.faces != 6
    @scene.reflection.enabled = false
    snap(dir+"/silver-sky",~0.0)
    @vault.mobile.visible = false
    snap(dir+"/silver-control",~0.0)
    @scene.reflection.enabled = true
    snap(dir+"/silver-dark",~0.0)
    @vault.mobile.visible = true
    @vault.roughness = ~0.49
    snap(dir+"/silver-satin",~0.0)
    @vault.roughness = ~0.082
    snap(dir+"/silver-side",~4.5)
    snap(dir+"/silver-restored",~0.0)
    @scene.reflection.cached = true
    snap(dir+"/silver-reused",~0.0)
    raise "Probe unexpectedly refreshed" if @scene.reflection.faces != 0
    @scene.reflection.cached = false
    @film.reflections = false
    snap(dir+"/silver-floor",~0.0)
    @film.reflections = true
    snap(dir+"/silver-controls",~0.0,true)

  -> capture(dir)
    File.mkdir_p(dir)
    [0,3,~5.95,~6.0,9,~11.95,12,15,~17.95,18,21,~23.95,24,27,~29.95].each_with_index ->(time,i)
      snap(dir+"/shot-[i]",time)
    snap(dir+"/controls",~26.0,true)
    snap(dir+"/local",~26.0)
    raise "Expected eleven local lights" if @scene.light_grid.count != 11
    atlas = @scene.local_shadows
    raise "No motion or cache" if atlas.faces < 6 || atlas.faces >= 66
    << "Local shadows [atlas.faces] of 66 faces refreshed, [atlas.triangles] triangles"
    @scene.local_shadows.resolution(0)
    snap(dir+"/without-local",~26.0)
    @scene.local_shadows.resolution(256)
    snap(dir+"/local-restored",~26.0)
    @scene.irradiance.gain(~0.0)
    snap(dir+"/direct-night",~26.0)
    snap(dir+"/direct",~3.8)
    @scene.irradiance.gain(~1.0)
    snap(dir+"/baseline",~3.8)
    @film.reflections = false
    snap(dir+"/matte",~3.8)
    @film.reflections = true
    @film.bloom = false
    snap(dir+"/unbloomed",~3.8)
    @film.bloom = true
    @film.shafts = false
    snap(dir+"/clear",~3.8)
    @film.shafts = true
    @film.shadows = false
    snap(dir+"/unshadowed",~3.8)
    @film.shadows = true
    @scene.channel_view = 1
    snap(dir+"/plain",~3.8)
    @scene.channel_view = 2
    snap(dir+"/normals",~3.8)
    @scene.channel_view = 0
    snap(dir+"/restored",~3.8)
    snap(dir+"/rings-sky",~13.5)
    @scene.reflection.enabled = true
    snap(dir+"/rings",~13.5)
    @scene.reflection.enabled = false
    room(true)
    snap(dir+"/gallery",~0.0)
    @scene.irradiance.gain(~0.0)
    snap(dir+"/gallery-direct",~0.0)
    @scene.irradiance.gain(~1.0)
    snap(dir+"/gallery-restored",~0.0)
    silver(dir)
    frontier(dir)
    silk_study(dir)
    orrery_study(dir)
    room(false)
    snap(dir+"/return",~3.8)

  # Compare the same camera sweep with identical stationary surroundings.
  # Reverse the mode order to reduce sensitivity to drift in system load.
  -> silver_benchmark
    room(true,true)
    @vault.mobile.visible = false
    r = @scene.reflection
    times = [[],[],[],[]]
    labels = ["Sky","Cached 512","Live 256","Live 512"]
    [0,1,2,3,3,2,1,0].each ->(k)
      r.room(r.origin,r.bounds,k == 2 ? 256 : 512)
      r.cached = k == 1
      r.enabled = k != 0
      r.invalidate
      66.times ->(i)
        t = (i-6)*~0.25
        start = ccall("w_tu_time")
        @tour.cue(t)
        draw()
        ccall("w_tu_end")
        ms = (ccall("w_tu_time")-start)*1000
        if i >= 6
          raise "Unexpected reflection work" if r.faces != (k < 2 ? 0 : 6)
          times[k].push(ms)
        if i == 6 && times[k].size == 1
          << "[labels[k]], [r.triangles] cube triangles, [r.calls] cube draws"
    times.each_with_index ->(sample,k)
      a = sample.sort
      late = a.select(->(t) t > ~16.6666667).size
      << "[labels[k]], 1920x1080, 120 frames, median [a[59]] ms, p95 [a[113]] ms, [late] over 16.67 ms"

  -> bench(label)
    intervals = []
    triangles = 0
    calls = 0
    elapsed = ~0.0
    late = 0
    312.times ->(i)
      t = (i < 12 ? i*~2.5 : (i-12)*~0.1)
      begin_at = ccall("w_tu_time")
      @tour.cue(t)
      draw()
      ccall("w_tu_end")
      ms = (ccall("w_tu_time")-begin_at)*1000
      if i >= 12
        intervals.push(ms)
        elapsed += ms
        late += 1 if ms > ~16.6666667
        triangles += @scene.submitted
        calls += @scene.calls
    a = intervals.sort
    << "[label] [@film.width]x[@film.height] 300 samples, [elapsed] ms total, [300000 / elapsed] fps"
    << "p50 [a[149]] ms, p95 [a[284]] ms, p99 [a[296]] ms, [late] > 16.67 ms"
    << "mean main pass [triangles / ~300.0] triangles, [calls / ~300.0] draws"

  -> benchmark
    bench("Full")
    @scene.irradiance.gain(~0.0)
    bench("Direct only")
    @scene.irradiance.gain(~1.0)
    @film.reflections = false
    bench("No mirror")

  -> compare(i)
    # Hold the viewpoint for both changes. Ease into and out of the hold
    # so the light is the only change the viewer sees on the cut.
    dt = i < 90 ? i-90 : (i >= 240 ? i-240 : 0)
    @tour.cue(dt*dt*dt / ~180000.0)
    @scene.irradiance.gain(i >= 111 && i < 204 ? ~0.0 : ~1.0)
    draw()
    @ui.box(54,@ui.h-138,365,90,0x09161ceb)
    @ui.box(54,@ui.h-138,4,90,@gold)
    @ui.cap(81,@ui.h-121,"TUREAL    /    GALLERY",@gold)
    @ui.text(79,@ui.h-98,@scene.irradiance.strength > 0 ? "Indirect light on" : "Indirect light off",32,@ink,2)

  -> silver_frame(i)
    # Hold the pose and light rig through the two comparisons.
    u = i < 90 ? (i-90) / ~90.0 : (i > 270 ? (i-270) / ~180.0 : ~0.0)
    @tour.cue((i < 90 ? ~2.25 : ~8.0)*u*u*(u < 0 ? -~1.0 : ~1.0))
    @scene.reflection.enabled = i < 90 || i >= 150
    @vault.roughness = i >= 210 && i < 270 ? ~0.49 : ~0.082
    draw()
    label = @scene.reflection.enabled ? "Polished silver" : "Sky only"
    label = "Satin silver" if @vault.roughness > ~0.2
    @ui.box(54,@ui.h-145,422,96,0x07131ced)
    @ui.box(54,@ui.h-145,4,96,@gold)
    @ui.cap(81,@ui.h-128,"TUREAL    /    ROOM REFLECTIONS",@gold)
    @ui.text(79,@ui.h-101,label,33,@ink,2)

  -> steady(dir,label,t)
    @tour.cue(t)
    @rift.stream(321)
    @film.reset_history
    if @film.temporal
      8.times ->(i)
        draw()
        ccall("w_tu_end")
    snap(dir+"/"+label,t)
    raise "Unsettled capture" if @rift.pages.pending != 0

  # Hold the camera fixed through each set of samples. All vectors
  # here come from the fabric moving inside an otherwise static scene.
  -> silk_snap(dir,label,t)
    @tour.cue(t)
    @rift.stream(321)
    @film.reset_history
    9.times ->(i)
      ccall("w_tu_begin",0x020912ff)
      @rift.draw(t+(i-8) / ~30.0,@tour.darkness)
      if i == 8
        panel() if label == "silk-controls"
        raise "Missing silk" if !ccall("w_tu_capture",dir+"/"+label+".png")
      ccall("w_tu_end")
    raise "Unsettled fabric" if @rift.pages.pending != 0

  -> silk_study(dir)
    File.mkdir_p(dir)
    silk()
    silk_snap(dir,"silk",~0.0)
    raise "Missing instances" if @film.moving != 2
    @film.velocity(2)
    silk_snap(dir,"silk-vectors",~0.0)
    @rift.gust(false)
    silk_snap(dir,"silk-still",~0.0)
    @film.velocity(1)
    silk_snap(dir,"silk-calm",~0.0)
    @rift.gust(true)
    silk_snap(dir,"silk-restored",~0.0)
    silk_snap(dir,"silk-detail",~22.5)
    silk_snap(dir,"silk-controls",~7.5)
    @rift.alpenglow(false)
    room(false)

  -> frontier(dir)
    File.mkdir_p(dir)
    room(false,false,true)
    steady(dir,"rift",~6.0)
    batched = @scene.calls+@scene.shadow_calls+@film.mirror_calls
    @rift.pages.multi_draw(false)
    steady(dir,"rift-individual",~6.0)
    separate = @scene.calls+@scene.shadow_calls+@film.mirror_calls
    raise "Terrain draw comparison" if separate <= batched
    << "Rift [@rift.pages.buffer_bytes] buffer bytes, [separate] calls drawing pages individually, [batched] with multi-draw"
    @rift.pages.multi_draw(true)
    @rift.colors = true
    steady(dir,"rift-pages",~6.0)
    @rift.colors = false
    @rift.coarse = true
    steady(dir,"rift-root",~6.0)
    @rift.coarse = false
    steady(dir,"rift-restored",~6.0)
    steady(dir,"temporal",~10.5)
    @film.antialias(false)
    steady(dir,"spatial",~10.5)
    @film.antialias(true)
    steady(dir,"temporal-restored",~10.5)
    @rift.alpenglow(true)
    steady(dir,"alpenglow",~6.0)
    @rift.atmosphere(false,true)
    steady(dir,"mist-off",~6.0)
    @rift.atmosphere(true,false)
    steady(dir,"no-contacts",~6.0)
    @rift.atmosphere(true,true)
    steady(dir,"alpenglow-restored",~6.0)
    snap(dir+"/rift-controls",~6.0,true)
    @rift.alpenglow(false)
    room(true)
    field = @scene.irradiance
    field.iterations(1)
    snap(dir+"/one",~0.0)
    field.iterations(2)
    snap(dir+"/two",~0.0)
    field.iterations(4)
    snap(dir+"/four",~0.0)
    field.gain(~0.0)
    snap(dir+"/none",~0.0)
    field.gain(~1.0)
    snap(dir+"/four-restored",~0.0)
    field.iterations(1)

  -> orbit_snap(dir,label,t,move = false)
    @film.reset_history
    9.times ->(i)
      @tour.cue(move ? t+(i-8) / ~30.0 : t)
      @orrery.pose(@tour.time,383) if i == 0 || i == 8
      draw()
      if i == 8
        panel() if label.include?("-controls") || label == "roof-update"
        raise "Capture failed" if !ccall("w_tu_capture",dir+"/"+label+".png")
      ccall("w_tu_end")
    p = @orrery.pages
    << "[label] [p.drawn] clusters, [p.triangles] triangles, [@film.motion_calls] moving draws"

  -> orrery_study(dir)
    File.mkdir_p(dir)
    room(false,false,false,true)
    orbit_snap(dir,"orrery",~0.0)
    field = @scene.irradiance
    field.cell_visibility = false
    orbit_snap(dir,"orrery-sampled",~0.0)
    field.cell_visibility = true
    @orrery.aperture(true)
    orbit_snap(dir,"closed",~0.0)
    raise "Expected a partial roof update" if field.last_update <= 0 || field.last_update >= field.path_count
    << "Roof refreshed [field.last_update] of [field.path_count] light paths"
    orbit_snap(dir,"roof-update",~0.0)
    @orrery.aperture(false)
    @scene.irradiance.extended = false
    orbit_snap(dir,"short",~0.0)
    @scene.irradiance.extended = true
    orbit_snap(dir,"orrery-restored",~0.0)
    orbit_snap(dir,"detail",~14.5)
    @orrery.pages.colors = true
    orbit_snap(dir,"clusters",~14.5)
    @orrery.pages.colors = false
    @orrery.coarse = true
    orbit_snap(dir,"root",~14.5)
    @orrery.coarse = false
    orbit_snap(dir,"detail-restored",~14.5)
    orbit_snap(dir,"objects",~2.0,true)
    @film.velocity(0)
    orbit_snap(dir,"camera-only",~2.0,true)
    @film.velocity(2)
    orbit_snap(dir,"vectors",~2.0,true)
    @film.velocity(1)
    orbit_snap(dir,"objects-restored",~2.0,true)
    orbit_snap(dir,"orrery-controls",~4.0,true)
    room(false,false,false,true,true)
    orbit_snap(dir,"eclipse",~1.0,true)
    @film.reconstruct(false)
    orbit_snap(dir,"eclipse-previous",~1.0,true)
    @film.reconstruct(true)
    @film.supersample(5)
    snap(dir+"/eclipse-reference",~1.0)
    @film.supersample(1)
    @film.reactive = false
    orbit_snap(dir,"unmasked",~1.0,true)
    @film.reactive = true
    @film.velocity(3)
    orbit_snap(dir,"reactive",~1.0,true)
    @film.velocity(1)
    @orrery.trails = false
    orbit_snap(dir,"bare",~1.0,true)
    @orrery.trails = true
    @scene.irradiance.reuse_paths = false
    orbit_snap(dir,"retrace",~1.0,true)
    @scene.irradiance.reuse_paths = true
    orbit_snap(dir,"eclipse-restored",~1.0,true)
    orbit_snap(dir,"eclipse-controls",~1.0,true)
    @orrery.pages.multi_draw(false)
    orbit_snap(dir,"individual-controls",~1.0,true)
    orbit_snap(dir,"eclipse-individual",~1.0,true)
    @orrery.pages.multi_draw(true)
    orbit_snap(dir,"sunrise",~7.5,true)
    @film.render_scale(67)
    @film.antialias(false)
    orbit_snap(dir,"scale-spatial",~1.0,true)
    @film.antialias(true)
    orbit_snap(dir,"scale-temporal",~1.0,true)
    orbit_snap(dir,"scale-controls",~1.0,true)
    @film.render_scale(100)
    orbit_snap(dir,"scale-restored",~1.0,true)

  -> frontier_benchmark
    room(false,false,true)
    pages = @rift.pages
    [false,true,true].each_with_index ->(taa,mode)
      @rift.alpenglow(mode == 2)
      label = mode == 2 ? "Alpenglow" : "Rift"
      @film.antialias(taa)
      @tour.cue(~0.0)
      @rift.stream(321)
      @film.reset_history
      times = []
      uploaded = 0
      peak = 0
      calls = 0
      192.times ->(i)
        start = ccall("w_tu_time")
        @tour.cue([0,i-12].max / ~6.0)
        draw()
        ccall("w_tu_end")
        if i >= 12
          times.push((ccall("w_tu_time")-start)*1000)
          peak = pages.uploads if pages.uploads > peak
          uploaded += pages.uploads
          calls += @scene.calls+@scene.shadow_calls+@film.mirror_calls
          raise "Residency" if pages.resident > pages.capacity || pages.uploads > 12
      a = times.sort
      late = a.select(->(x) x > ~16.66667).size
      << "[label] TAA [taa], 180 frames, median [a[89]] ms, p95 [a[170]] ms, [late] over 16.67 ms"
      << "[pages.resident] resident of [pages.count], [uploaded] uploads, peak [peak] pages/frame"
      << "[calls] geometry calls across all frames, terrain buffer [pages.buffer_bytes] bytes"
    room(true)
    [1,2,4].each ->(count)
      @scene.irradiance.iterations(count)
      times = []
      68.times ->(i)
        start = ccall("w_tu_time")
        @tour.cue(~0.0)
        draw()
        ccall("w_tu_end")
        times.push((ccall("w_tu_time")-start)*1000) if i >= 8
      a = times.sort
      << "Gallery [count] bounces, 60 frames, median [a[29]] ms, p95 [a[56]] ms"

  -> frontier_frame(i)
    if i < 330
      @tour.cue(~2.0+i / ~36.0)
      @rift.alpenglow(false) if i == 120
      @rift.alpenglow(true) if i == 210
      @rift.colors = i >= 120 && i < 210
      draw()
      badge = "01    /    RIFT     +     ALPENGLOW"
      label = @rift.colors ? "Terrain pages" : (i < 120 ? "The high crossing" : "Valley light")
      p = @rift.pages
      info = i < 120 ? "One instanced forest across [p.drawn] pages" : "Sunlight through the mountain mist"
      info = "[p.drawn] pages     /     [@scene.calls] camera draws     /     [(p.buffer_bytes / ~104857.6).round / ~10.0] MiB pool" if @rift.colors
    elsif i < 570
      # Repeat exactly the same push toward the fine metalwork.
      @rift.alpenglow(false) if i == 330
      @film.antialias(i >= 450)
      @tour.cue(~9.9+((i-330)%120) / ~68.0)
      draw()
      badge = "02    /    RIFT     +     EDGE DETAIL"
      label = @film.temporal ? "Temporal AA" : "Spatial AA"
      info = "Watch the fine rails below the ring"
    else
      room(true) if i == 570
      @tour.cue(~0.0)
      field = @scene.irradiance
      field.gain(i < 660 ? ~0.0 : ~1.0)
      field.iterations(i < 750 ? 1 : 4)
      draw()
      badge = "03    /    GALLERY     +     INDIRECT LIGHT"
      label = i < 660 ? "Direct light only" : (i < 750 ? "One bounce" : "Four bounces")
      info = "Look inside the knot and under the arches"
    @ui.box(52,@ui.h-187,503,139,0x06131df0)
    @ui.box(52,@ui.h-187,4,139,@gold)
    @ui.cap(80,@ui.h-167,badge,@gold)
    @ui.text(78,@ui.h-141,label,36,@ink,2)
    @ui.text(80,@ui.h-89,info,19,0xbddae0ff)

  -> orrery_benchmark
    room(false,false,false,true)
    p = @orrery.pages
    # Identical four-second path per setting. All upload and motion
    # work after warmup is included in elapsed wall time.
    ["Root mesh","Streamed","Long rays","Object vectors","Path cache","Async pages","Eclipse"].each_with_index ->(label,mode)
      room(false,false,false,true,true) if mode == 6
      @orrery.coarse = mode == 0
      @scene.irradiance.extended = mode >= 2
      @scene.irradiance.reuse_paths = mode >= 4
      @film.velocity(mode >= 3 ? 1 : 0)
      @film.reset_history
      @tour.cue(~0.0)
      @orrery.pose(~0.0,p.capacity)
      p.stream if mode == 5
      # Wait only before timing the initial camera. No IO waits
      # or forced refinements take place on the measured flight.
      deadline = ccall("w_tu_time")+10
      while p.pending > 0
        raise "Initial view stalled" if ccall("w_tu_time") > deadline
        @orrery.pose(~0.0,12)
      times = []
      changed = 0
      peak = 0
      bytes = 0
      pending = 0
      traces = 0
      moving = 0
      late = 0
      132.times ->(i)
        start = ccall("w_tu_time")
        @tour.cue([0,i-12].max / ~30.0)
        draw()
        ccall("w_tu_end")
        if i >= 12
          sample = (ccall("w_tu_time")-start)*1000
          times.push(sample)
          late += 1 if sample > ~16.66667
          changed += p.uploads
          peak = p.uploads if p.uploads > peak
          bytes = p.uploaded_bytes if p.uploaded_bytes > bytes
          pending += 1 if p.pending > 0
          traces += @scene.irradiance.traces
          moving = @film.motion_calls if @film.motion_calls > moving
          raise "Streaming bounds" if p.resident > p.capacity || p.uploads > 12 || p.covered != p.tree.triangles
          raise "Byte budget" if mode >= 5 && bytes > p.byte_limit
      sorted = times.sort
      << "[label], 1920x1080, 120 frames, median [sorted[59]] ms, p95 [sorted[113]] ms, [late] over 16.67 ms"
      << "[p.resident] resident of [p.tree.count], [p.drawn] selected, [p.triangles] triangles, [changed] uploads, peak [peak] uploads/frame, peak [moving] motion draws"
      << "[traces] ray traversals of the grid, peak [bytes] upload bytes, [pending] frames with pending pages"

  -> constellation_frame(i)
    p = @orrery.pages
    @tour.cue(i / ~30.0)
    p.detail_limit(p.capacity)
    p.per_instance = i >= 75
    p.pack_indices(i >= 357) if p.packed != (i >= 357)
    p.colors = i >= 195 && i < 282
    @film.reset_history if [75,195,282].include?(i)
    draw()
    phase = !p.per_instance ? "Shared detail" : (p.colors ? "Cluster view" : "Per-copy detail")
    phase = p.packed ? "Packed ranges" : "Page ranges" if i >= 282
    Constellation.legend(@ui,@orrery,phase,i >= 282)

  -> orrery_frame(i)
    p = @orrery.pages
    badge = "01   /   ECLIPSE     +     MESH STREAMING"
    if i < 120
      p.multi_draw(i >= 60)
      @tour.cue((i%60) / ~30.0)
      label = i < 60 ? "Individual draws" : "Multi-draw"
      info = ""
    elsif i < 345
      room(false,false,false,true) if i == 120
      @tour.cue(~14.5)
      @orrery.coarse = i < 195
      p.colors = i >= 195 && i < 270
      label = i < 195 ? "Coarse mesh" : (p.colors ? "Cluster boundaries" : "Streamed surface")
      info = ""
    elsif i < 615
      room(false,false,false,true,true) if i == 345
      @tour.cue(~7.5+(i-345) / ~30.0)
      @orrery.aperture(i >= 435 && i < 525)
      badge = "02   /   ECLIPSE     +     LIGHT TRANSPORT"
      label = i < 435 ? "Changing daylight" : (i < 525 ? "Shutter closed" : "Shutter open")
      info = ""
    else
      start = i < 690 ? 615 : (i < 750 ? 690 : (i < 825 ? 750 : 825))
      @tour.cue((i-start) / ~30.0)
      @film.velocity(i < 690 ? 2 : (i < 750 ? 3 : 1))
      @film.reconstruct(i < 750 || i >= 825)
      badge = "03   /   ECLIPSE     +     TEMPORAL AA"
      label = i < 690 ? "Motion vectors" : (i < 750 ? "Transparency mask" : "Previous temporal AA")
      info = i < 690 ? "Hue shows the direction of travel" : (i < 750 ? "Gold marks areas with reduced history" : "Follow the fine edges of the brass dial")
      if i >= 825
        label = "Reconstructed edges"
        info = "Same orbit with the new temporal filter"
    if [0,60,120,195,270,345,435,525,615,690,750,825].include?(i)
      @film.reset_history
    draw()
    if i < 120
      calls = @scene.shadow_calls+@film.mirror_calls+@scene.calls
      info = "[p.drawn] clusters   /   [calls] scene + [@film.motion_calls] motion calls"
    elsif i < 345
      info = "[p.drawn] clusters drawn   /   [p.triangles] triangles"
    elsif i < 615
      @ui.path_panel(@scene.irradiance,@ui.w-438,48)
      info = "Daylight  [((1-@tour.darkness)*100).round]%   /   64 paths per probe"
    @ui.box(52,@ui.h-187,525,139,0x06131df0)
    @ui.box(52,@ui.h-187,4,139,@gold)
    @ui.cap(80,@ui.h-167,badge,@gold)
    @ui.text(78,@ui.h-141,label,36,@ink,2)
    @ui.text(80,@ui.h-89,info,19,0xbddae0ff)

  -> beacon_study(dir)
    File.mkdir_p(dir)
    beacon()
    set_filters(0)
    @rift.paced = false
    @tour.cue(~20.5)
    @rift.stream(321)
    shots = ["beacon","camera","single","indirect","sun","controls","signal","split","partial","map","shutter","fixed",
      "six","six-map","fine-map","silk","fold","silk-map","lace","lace-map","lace-fold",
      "damask","damask-map","sheer","sheer-map","clear","filtered","prism","prism-map","crossing",
      "screen","outside","focus","receiver","orbit","weave","twins","trace-off","trace","rays","facets"]
    hardware = @scene.hardware.available?()
    optical = ["flutes","unbent","unfocused","rigid","drift","medium","clear-air","sheet","uniform","gust",
      "live","live-motion","reference","reference-motion","valley","approach","return","glint","crosslight"]
    shots += ["metal","albedo","bronze","arcade","canyon"]+optical if hardware
    shots.push("restored")
    modes = {"split" => 1,"camera" => 2,"indirect" => 3,"sun" => 4,"single" => 5}
    glasses = {"clear" => 1,"filtered" => 2,"prism" => 3,"prism-map" => 3,"crossing" => 3,
      "screen" => 3,"outside" => 4,"focus" => 5,"receiver" => 7,"orbit" => 6,"weave" => 6,
      "twins" => 8,"trace-off" => 9,"trace" => 10,"rays" => 11,"facets" => 11,
      "metal" => 12,"albedo" => 13,"bronze" => 12,"arcade" => 12,"canyon" => 12}
    shots.each ->(name)
      @record_live = name == "live" || name == "live-motion"
      close_shot = name == "approach" || name == "return" || name == "glint" || name == "crosslight"
      @record_reference = name == "reference" || name == "reference-motion" || name == "valley" || close_shot
      set_filters(optical.include?(name) ? 12 : (glasses[name] || 0))
      if hardware
        @rift.mist_shift = name == "gust" ? ~3.0 : ~0.0
        @scene.hardware.heterogeneous = name != "uniform"
        @rift.prism.solid_lenses(name != "sheet")
        @scene.hardware.transport = name != "clear-air"
        @scene.hardware.caustics = name != "unfocused"
        @scene.hardware.refraction = name != "unbent"
        @rift.prism.flex(name != "rigid")
      if @tour.filters || name == "restored"
        t = name == "crossing" ? ~2.3 : ((name == "weave" || name == "facets") ? ~2.4 : ~0.0)
        t = ~1.0 if name == "drift" || name == "live-motion" || name == "reference-motion" || name == "valley" || name == "approach"
        t = ~28.0 if name == "return"
        t = ~29.5 if name == "glint" || name == "crosslight"
        @tour.cue(@tour.filters ? t : ~20.5)
        if name == "crosslight"
          Beacon.crosslight(@tour.lens,t)
        elsif close_shot
          Beacon.glass_camera(@tour.lens,t)
        elsif name == "valley"
          Beacon.valley_camera(@tour.lens,t)
        elsif ["medium","clear-air","uniform","gust"].include?(name)
          Beacon.shaft_camera(@tour.lens)
        elsif optical.include?(name)
          Beacon.flute_camera(@tour.lens)
        Beacon.planet_camera(@tour.lens) if name == "trace" || name == "trace-off" || name == "bronze"
        Beacon.survey(@tour.lens,~1.0) if name == "arcade"
        Beacon.survey(@tour.lens,~0.0) if name == "canyon"
        Beacon.detail_camera(@tour.lens) if name == "screen" || name == "outside"
        @rift.stream(321)
      @rift.signal(["signal","split","shutter","partial","map","six","six-map","fine-map"].include?(name),name == "shutter")
      @rift.shutter(~0.6) if name == "partial" || name == "map"
      @rift.cloth(name == "silk" ? ~0.0 : (name == "fold" || name == "silk-map" ? ~1.19 : nil))
      @rift.cutout(name.starts_with?("lace"))
      @rift.cloth(name == "lace-fold" ? ~0.0 : ~1.19) if @rift.pierced
      if name.starts_with?("damask") || name.starts_with?("sheer")
        @rift.sheer(name.starts_with?("damask") ? ~0.85 : ~0.35)
        @rift.cloth(~1.19)
      @film.world_air.follow(name == "fixed" ? nil : ~14.0)
      @film.world_air.angular_samples(name == "six" || name == "six-map" ? 6 : 26)
      beacon_view(modes[name] || 0)
      passes = @rift.prism.mode >= 12 ? 1 : 9
      passes.times ->(i)
        draw()
        if i == passes-1
          if @record_live || @record_reference
            s = @scene.hardware.stats
            raise "Native capture" if s[15] != 1920 || s[16] != 1080 || s[17] != (@record_live ? 1 : 0) || s[19] != 1
            raise "No batched rays" if close_shot && (s[21] == 0 || s[22] > 0)
          panel() if name == "controls"
          air_map() if ["map","six-map","fine-map","silk-map","lace-map","damask-map","sheer-map","prism-map"].include?(name)
          beacon_title(~8.0,false) if name == "split" || name == "indirect"
          raise "No Beacon frame" if !ccall("w_tu_capture",dir+"/"+name+".png")
        ccall("w_tu_end")
    full = File.binread(dir+"/beacon.png")
    single = File.binread(dir+"/single.png")
    raise "Volume reset" if full != File.binread(dir+"/restored.png")
    raise "Missing multiple scattering" if single == full
    raise "Missing world transport" if File.binread(dir+"/camera.png") == full
    signal = File.binread(dir+"/signal.png")
    raise "Side lamp missing" if signal == full
    raise "Shutter missing" if File.binread(dir+"/shutter.png") == signal
    partial = File.binread(dir+"/partial.png")
    raise "No partial coverage" if partial == signal || partial == File.binread(dir+"/shutter.png")
    raise "No overhead map" if partial == File.binread(dir+"/map.png")
    raise "No angular difference" if signal == File.binread(dir+"/six.png")
    silk = File.binread(dir+"/silk.png")
    raise "Missing silk" if silk == full || silk == File.binread(dir+"/fold.png")
    lace = File.binread(dir+"/lace.png")
    raise "Missing cutouts" if lace == File.binread(dir+"/fold.png") || lace == File.binread(dir+"/lace-fold.png")
    raise "Missing GPU inspection" if lace == File.binread(dir+"/lace-map.png") || @film.world_air.gpu_draws == 0
    damask = File.binread(dir+"/damask.png")
    sheer = File.binread(dir+"/sheer.png")
    raise "Missing transmission" if damask == lace || damask == sheer || sheer == full
    raise "Missing opacity view" if sheer == File.binread(dir+"/sheer-map.png") || damask == File.binread(dir+"/damask-map.png")
    glass = File.binread(dir+"/prism.png")
    filtered = File.binread(dir+"/filtered.png")
    raise "No glass color" if filtered == File.binread(dir+"/clear.png")
    raise "Missing refraction" if glass == filtered
    raise "Glass inspection" if glass == File.binread(dir+"/prism-map.png") || glass == File.binread(dir+"/crossing.png")
    raise "Missing offscreen ray" if File.binread(dir+"/screen.png") == File.binread(dir+"/outside.png")
    focus = File.binread(dir+"/focus.png")
    orbit = File.binread(dir+"/orbit.png")
    raise "Missing caustics" if focus == File.binread(dir+"/receiver.png") || focus == glass
    raise "Missing second light" if focus == File.binread(dir+"/twins.png")
    if hardware
      raise "Missing Metal materials" if File.binread(dir+"/metal.png") == File.binread(dir+"/albedo.png")
      flutes = File.binread(dir+"/flutes.png")
      live = File.binread(dir+"/live.png")
      raise "Live shading" if live == flutes || live == File.binread(dir+"/live-motion.png")
      reference = File.binread(dir+"/reference.png")
      raise "Reference shading" if reference == live || reference == flutes || reference == File.binread(dir+"/reference-motion.png")
      ["unbent","unfocused","rigid","drift","sheet"].each ->(name)
        raise "Missing lens effect [name]" if flutes == File.binread(dir+"/"+name+".png")
      raise "Missing Metal scattering" if File.binread(dir+"/medium.png") == File.binread(dir+"/clear-air.png")
      ["uniform","gust"].each ->(name)
        raise "Missing fog variation [name]" if File.binread(dir+"/medium.png") == File.binread(dir+"/"+name+".png")
      << "PASS variable density, advection, displaced solid glass and refracted caustics"
      << "PASS hardware rays, textured hits, moving instances and streamed canyon"
    raise "Missing rays" if File.binread(dir+"/trace-off.png") == File.binread(dir+"/trace.png")
    raise "Missing orbit motion" if File.binread(dir+"/rays.png") == File.binread(dir+"/facets.png")
    raise "Missing orbits" if orbit == focus || orbit == File.binread(dir+"/weave.png")
    raise "Fixed volume unchanged" if full == File.binread(dir+"/fixed.png")
    raise "Missing local lights" if File.binread(dir+"/sun.png") == single
    << "PASS Beacon [@film.air_width] x [@film.air_height] x 64, [@scene.light_grid.count] fixed lamps, [@scene.lights.size] spots"
    << "PASS [@film.air_orders] orders, 6 and 26 directions, GPU silk, cutouts, RGB filters, offscreen refraction, twin caustics, traced rays, weighted glass, shutter and exact restoration"

  -> silk_label
    return "Damask [(@rift.silk_opacity*100).round]%" if @rift.silk_opacity != nil
    @rift.pierced ? "Lace" : "Solid"

  # Keep the XZ map anchored to the valley. Sample the actual GPU field
  # at lamp height and draw the camera bearing and gate at world scale.
  -> air_map
    world = @film.world_air
    size = @ui.h >= 950 ? 300 : 222
    x = @ui.w-size-55
    y = 81
    @ui.box(x-14,y-42,size+28,size+96,0x061324ed)
    @ui.box(x-14,y-42,size+28,2,@gold)
    if @tour.filters
      @ui.cap(x,y-28,"RGB   /   TRANSMITTED LIGHT",@gold)
      raise "Missing filter atlas" if !world.front(x,y,size,-26,~22.65,-~19.0,14,8)
      @ui.text(x,y+size+8,"[filter_label()]",15,@ink)
      @ui.text(x,y+size+27,"White passes all three channels",14,@blue,3)
      return
    if @rift.cloth_time != nil && !@rift.signal_lit
      @ui.cap(x,y-28,"GPU   /   FOG COVERAGE",@gold)
      raise "Missing coverage atlas" if !world.front(x,y,size,-25,~21.75,-~18.0,12,5)
      @ui.text(x,y+size+8,"[silk_label()]     /     Front view",15,@ink)
      @ui.text(x,y+size+27,"Brighter dots block more light",14,@blue,3)
      return
    mode = world.lead == nil ? "FIXED" : "FOLLOW"
    @ui.cap(x,y-28,"[world.directions] RAYS   /   [mode]",@gold)
    raise "Missing air slice" if !world.slice(x,y,size,-68,~15.3,-64,108)
    scale = size / ~108.0
    lens = @tour.lens
    px = x+(lens.x+68)*scale
    py = y+(lens.z+64)*scale
    if px >= x && px < x+size && py >= y && py < y+size
      dx = lens.tx-lens.x
      dz = lens.tz-lens.z
      n = ~16.0 / Math.hypot(dx,dz)
      @ui.line(px,py,px+n*dx,py+n*dz,2,@ink)
      @ui.disk(px,py,5,0x061324ff)
      @ui.disk(px,py,3,@ink)
    if @rift.signal_lit
      @ui.diamond(x+~59.9*scale,y+~59.55*scale,6,0x68ffd6ff)
      if @rift.closure > 0
        gate = y+(~59.55+(1-@rift.closure)*~8.8)*scale
        @ui.line(x+56*scale,gate-~3.7*scale,x+56*scale,gate+~3.7*scale,3,@gold)
    @ui.text(x,y+size+8,"72 m square    /    15.3 m elevation",15,@ink)
    @ui.text(x,y+size+27,"Origin   [world.region[0]]   [world.region[1]]   [world.region[2]]",14,@blue,3)

  -> beacon_title(t,live)
    w = @ui.w
    h = @ui.h
    split = @film.world_split
    enabled = @rift.prism.mode < 12 && @rift.haze && @scene.channel_view == 0
    if split > 0 && split < 1 && enabled
      x = (w*split).round
      @ui.box(x-1,0,2,h,0xffda99cf)
      @ui.diamond(x,h / 2,9,@gold)
      if x > 280
        @ui.box(41,41,220,46,0x060f1fe8)
        @ui.cap(61,56,"CAMERA VOLUME",@ink)
      if x < w-312
        @ui.box(w-289,41,248,46,0x060f1fe8)
        @ui.cap(w-269,56,"WORLD VOLUME",@gold)
    elsif @beacon_view == 3 && enabled
      @ui.box(41,41,362,72,0x060f1fee)
      @ui.box(41,41,3,72,@gold)
      scope = @film.air_orders == 2 ? "ORDER 2" : "ORDERS 2 TO [@film.air_orders]"
      @ui.cap(63,56,"INDIRECT LIGHT   /   [scope]",@gold)
      @ui.text(63,80,"Isolated in the mist at 6x exposure",18,@ink)
    elsif live && @beacon_view != 0 && enabled
      @ui.box(41,41,299,46,0x060f1fe8)
      label = @beacon_view == 4 ? "SUN ONLY" : (@beacon_view == 2 ? "CAMERA VOLUME" : "SINGLE SCATTERING")
      @ui.cap(63,56,"[label]    /    TAB",@ink)
    if live && @map_air && enabled && split == 0 && @beacon_view == 0
      air_map()
    if live && @rift.signal_lit
      @ui.box(46,h-115,345,74,0x061324e9)
      @ui.box(46,h-115,3,74,0x67edd2ff)
      @ui.cap(69,h-100,"F3    /    SIDE LAMP ON",0x67edd2ff)
      @ui.text(68,h-76,"F4    Shutter   [(@rift.closure*100).round]% closed",20,@ink)
    elsif live && @close_glass
      @ui.box(46,h-115,376,74,0x061324e9)
      @ui.box(46,h-115,3,74,@gold)
      tip = @planet ? "," : "."
      if @rift.prism.mode >= 12 && !@planet
        @ui.cap(69,h-100,"O   GLASS    /    Y   MIST    /    .   RETURN",@gold)
        rt = @scene.hardware
        @ui.text(68,h-76,(@rift.prism.solid ? "Solid" : "Sheet")+"     R   Bend "+enabled(rt.refraction)+"    C   Focus "+enabled(rt.caustics && rt.refraction),20,@ink)
      else
        @ui.cap(69,h-100,"-   COMPARE     /     [tip]   RETURN",@gold)
        @ui.text(68,h-76,filter_label(),21,@ink)
    elsif t < ~3.8
      y = h-155
      @ui.box(46,y,376,108,0x061324df)
      @ui.box(46,y,3,108,@gold)
      heading = @tour.filters ? "TRACED LIGHT" : "LIGHT TRANSMISSION"
      heading = @scene.hardware.interactive ? "LIVE METAL" : "REFERENCE METAL" if @rift.prism.mode >= 12
      @ui.cap(71,y+19,"TUREAL    /    [heading]",@gold)
      @ui.text(69,y+43,"BEACON",44,@ink,2,5)
      if live && w > 930
        @ui.box(w-482,h-95,432,48,0x061324df)
        tip = @rift.prism.mode >= 12 ? ".  Lens    ,  Planet    U  Camera    H  Controls" : ",  Rays    .  Lens    -  Compare    F5  Map"
        @ui.text(w-462,h-81,tip,17,@ink)

  # Hold the lens and lighting fixed as the fog advects. At the next
  # cut the sheet and the closed lens share exactly the same front.
  -> metal_frame(i)
    set_filters(12)
    @record_reference = i < 105 || i >= 440
    rt = @scene.hardware
    rt.heterogeneous = i < 105 || i >= 165
    @rift.mist_shift = i >= 225 && i < 300 ? (i-225) / ~25.0 : ~0.0
    @rift.prism.solid_lenses(i < 300 || i >= 370)
    # Enter through the final second and a half of the close flight. Use
    # the wrapped time for both the optics and their animated geometry.
    t = i < 105 ? i / ~30.0-~1.5 : [0,i-440].max / ~45.0
    @tour.cue(t)
    if i < 105
      Beacon.crosslight(@tour.lens,@tour.time)
    elsif i < 300
      Beacon.shaft_camera(@tour.lens)
    elsif i < 590
      Beacon.flute_camera(@tour.lens)
    else
      u = (i-590) / ~130.0
      Beacon.pullback(@tour.lens,u*u*(3-2*u))
    @rift.stream(321)
    draw()
    if i < 105
      beacon_title(i / ~30.0,false)
    elsif i < 540
      y = @ui.h-119
      head = "VALLEY    /    MATCHED CAMERA"
      body = i < 165 ? "Uniform density" : "Layers of ground fog"
      if i >= 225
        head = "VALLEY    /    FIXED LIGHTS"
        body = "Fog drifting under the arch"
      if i >= 300
        head = "GLASS    /    MATCHED CAMERA"
        body = i < 370 ? "Thin sheet" : "Solid lens with a curved back"
      if i >= 440
        head = "METAL    /    1920 x 1080"
        body = "Reflections through curved glass"
      @ui.box(45,y,490,84,0x061324e9)
      @ui.box(45,y,3,84,@gold)
      @ui.cap(68,y+15,head,@gold)
      @ui.text(67,y+38,body,25,@ink,2)

  -> beacon_frame(i)
    return metal_frame(i) if @scene.hardware.available?()
    mode = 11
    t = ~0.0
    if i < 120
      t = (i-120) / ~38.0
    elsif i < 195
      mode = 5
    elsif i < 270
      mode = 8
    elsif i < 345
      mode = 9
    elsif i < 540
      mode = 10
      t = [0,i-420].max / ~36.0
    else
      t = (i-420) / ~36.0
    set_filters(mode)
    @tour.cue(t)
    Beacon.planet_camera(@tour.lens) if i >= 270 && i < 540
    draw()
    beacon_title(i / ~30.0,false)
    if i >= 120 && i < 618
      y = @ui.h-119
      head = "CAUSTICS    /    ENAMEL DIAL"
      body = i < 195 ? "One white lamp" : "A second beam in blue"
      if i >= 270
        head = "MERCURY    /    REFLECTIONS"
        body = i < 345 ? "Sky and horizon" : "Windows behind the camera"
      if i >= 420
        head = "RAY TRACING    /    TWO BOUNCES"
        body = "Follow the reflected moons"
      if i >= 540
        head = "BEACON    /    LIVE SCENE"
        body = "Twin beams and twelve bands"
      @ui.box(45,y,471,84,0x061324e9)
      @ui.box(45,y,3,84,@gold)
      @ui.cap(68,y+15,head,@gold)
      @ui.text(67,y+38,body,25,@ink,2)

  -> silk_frame(i)
    if i < 210
      @tour.cue(i / ~30.0)
      draw()
    else
      # A locked camera isolates the moving fabric for the overlay.
      t = (i-210) / ~30.0
      @film.velocity(2) if i == 270
      @film.velocity(1) if i == 375
      if i < 375
        @tour.cue(~0.0)
        ccall("w_tu_begin",0x020912ff)
        @rift.draw(t,@tour.darkness)
      else
        @tour.cue(~21.2+(i-375) / ~32.0)
        draw()
    if i < 98 || (i >= 210 && i < 375)
      y = @ui.h-151
      @ui.box(52,y,435,107,0x06131dec)
      @ui.box(52,y,3,107,@gold)
      @ui.cap(76,y+19,"TUREAL     /     MERIDIAN",@gold)
      label = i < 98 ? "Silk at the crossing" : (i < 270 ? "Fixed camera" : "Per-vertex motion")
      @ui.text(74,y+45,label,34,@ink,2)

  # Compare identical camera paths and presentation dimensions. Warm
  # every shot from the same twelve preceding poses before recording.
  -> scale_frame(i)
    island = i >= 270
    variant = (i / 90)%3
    frame = i%90
    if frame == 0
      room(false,false,false,true,true) if i == 0
      if i == 270
        room(false,false,true)
        @rift.alpenglow(true)
      @film.render_scale(variant == 2 ? 100 : 67)
      @film.antialias(variant != 0)
      @film.reset_history
    start = island ? ~9.0 : ~0.65
    j = frame == 0 ? -12 : frame
    while j <= frame
      @tour.cue(start+j / ~30.0)
      if island
        @rift.stream(@rift.pages.capacity)
      else
        @orrery.pose(@tour.time,@orrery.pages.capacity)
      draw()
      ccall("w_tu_end") if j < frame
      j += 1
    y = @ui.h-185
    @ui.box(52,y,540,136,0x06131df0)
    @ui.box(52,y,4,136,@gold)
    title = island ? "RIFT" : "ECLIPSE"
    @ui.cap(77,y+18,"[title]    /    0[variant+1]    OF    03",@gold)
    label = ["Spatial scaling","Temporal upscaling","Native temporal AA"][variant]
    @ui.text(75,y+44,label,36,@ink,2)
    info = "[@film.raster_width] x [@film.raster_height] raster     /     [@film.width] x [@film.height] output"
    @ui.text(77,y+96,info,19,0xbddae0ff)

  -> record(video,sound,gallery = false,vault = false,rift = false,orrery = false,fabric = false,scale = false,stars = false,beams = false)
    if stars
      constellation()
      @orrery.pages.stream(262144)
    if orrery
      room(false,false,false,true,true)
      @tour.cue(~0.0)
      @orrery.pose(@tour.time,@orrery.pages.capacity)
      @orrery.pages.stream(262144)
    room(true,vault) if gallery || vault
    if rift
      room(false,false,true)
      @rift.alpenglow(true)
      @tour.cue(~2.0)
      @rift.stream(321)
    frames = vault ? 450 : (gallery ? 360 : 900)
    frames = 540 if scale || stars
    if beams
      beacon()
      @rift.paced = false
      @tour.cue(-~120.0 / 38)
      @rift.stream(321)
      frames = 720
    if fabric
      silk()
      @rift.stream(321)
      frames = 540
    score = Canticle.new
    buffer = u8[ccall("w_tu_width")*ccall("w_tu_height")*4]
    writer = Tureal:WaveWriter.new(sound)
    file = File.open(video,"wb")
    begin
      frames.times ->(i)
        t = i / ~30.0
        if beams
          beacon_frame(i)
        elsif stars
          constellation_frame(i)
        elsif scale
          scale_frame(i)
        elsif fabric
          silk_frame(i)
        elsif orrery
          orrery_frame(i)
        elsif rift
          frontier_frame(i)
        elsif vault
          silver_frame(i)
        elsif gallery
          compare(i)
        else
          @tour.cue(t)
          draw()
          title(t,false)
        if i > frames-40
          @ui.box(0,0,@ui.w,@ui.h,((i-frames+40)*255) / 39)
          score.mix.gain("master",(frames-1-i) / ~39.0)
        raise "Readback failed" if !ccall("w_tu_read_rgba",buffer)
        ccall("w_tu_end")
        raise "Frame [i] truncated" if file.write(buffer) != buffer.size
        writer.push(score.render(1600))
      raise "Voice limit" if score.mix.dropped != 0
    ensure
      file.close
      writer.close

  -> close
    @orrery.close if @orrery != nil
    @rift.close if @rift != nil
    @vault.close if @vault != nil
    @gallery.close if @gallery != nil
    @hall.close

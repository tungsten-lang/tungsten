use scene
use hud
use texture_report
use pattern_panel
in Tureal

# The preview has its own scene and resource IDs. Finish loading the new
# asset before releasing the last working one, including on a file drop.
+ Inspector
  ro :path, :scene, :kind, :effect, :source, :custom, :repeat, :retiled
  rw :notice
  ro :clip_index, :seconds, :running, :editing_model
  ro :textures, :cookable, :pattern

  -> new(@ui, @assets, path, @embedded = false, @target = "terrain", @output = nil)
    @scene = nil
    @output = (Env.get("TIDELIGHT_HOME") || (Env.get("HOME") || ".") + "/.tidelight") + "/cooked/" if @output == nil
    @pattern = nil
    @views = ["Lit","Base color","Metal","Normals","Roughness","Occlusion","Emission","UV grid"]
    @gold = 0xffcf70ff
    @white = 0xfff7dfff
    @muted = 0x99c4c6ff
    @drag = false
    open(path)

  -> preview_fragment(path,source)
    raise "Open a model or material first" if @scene == nil || @pattern != nil
    @scene.fragment_source(3,source)
    @effect = path
    @source = source
    @custom = true
    @scene.channel_view = 0
    @notice = ""

  -> open(path,compare = false,compressed = true)
    ext = File.extname(path).downcase
    generator = ext == ".glsl"
    if [".fs",".frag"].include?(ext) && File.file?(path)
      text = File.read(path)
      generator = text.include?("mainImage") && (@scene == nil || @pattern != nil)
      if !generator
        preview_fragment(path,text)
        return
    pattern = nil
    next_scene = Scene.new(@ui.w,@ui.h,@assets + "/shaders")
    begin
      next_scene.upload.compressed = compressed
      if generator && File.file?(path)
        kind = "PATTERN"
        previous = @path == path ? @pattern : nil
        map = next_scene.pattern(path,previous == nil ? 512 : previous.map.size)
        pattern = PatternPanel.new(@ui,map,previous)
        item = sample(next_scene)
        description = "mainImage"
      elsif File.directory?(path)
        kind = "MATERIAL"
        maps = MaterialSet.new(File.children(path))
        description = "[maps.sources.size] files    /    [6 - maps.paths.count("")] channels"
        next_scene.material(0,path)
        item = sample(next_scene)
      elsif [".glb",".gltf",".obj"].include?(ext)
        kind = "MODEL"
        item = next_scene.model(0,path)
        bounds = next_scene.model_bounds(0)
        dx = bounds[3] - bounds[0]
        dy = bounds[4] - bounds[1]
        dz = bounds[5] - bounds[2]
        extent = [dx,dy,dz].max
        raise "Empty model" if extent <= 0
        item.scale = ~4.6 / extent
        k = -~0.5 * item.scale
        item.place((bounds[0]+bounds[3])*k,(bounds[1]+bounds[4])*k,(bounds[2]+bounds[5])*k)
        description = "[measure(dx)] x [measure(dy)] x [measure(dz)]"
      else
        kind = "TEXTURE"
        next_scene.texture(0,path)
        description = "Base color"
        item = sample(next_scene)
      report = TextureReport.new(next_scene,kind == "MODEL")
      if compare
        next_scene.fragment_source(3,@source) if @source != nil
        next_scene.channel_view = @scene.channel_view
        report.select(@textures.mip)
    rescue error
      next_scene.close
      raise error
    close()
    @scene = next_scene
    @pattern = pattern
    @item = item
    @kind = kind
    @cookable = @embedded && kind == "MATERIAL" && maps.cookable?()
    @textures = report
    @description = description
    @size = kind == "MODEL" ? [dx*item.scale,dy*item.scale,dz*item.scale] : [~3.4,~3.4,~3.4]
    @notice = ""
    @path = path
    @name = File.basename(path)
    @name = @name.slice(0,19) + "..." if @name.size > 22
    if compare
      # Files may have changed between previews, including the animation set.
      if animated?()
        @clip_index = 0 if @clip_index >= @item.rig.clips.size
        @seconds = [@seconds,clip().duration].min
      @drag = false
      return
    @editing_model = false
    @seconds = ~0.0
    @clip_index = 0
    @scrub = false
    @running = animated?()
    @original = nil
    @cooked = nil
    @effect = nil
    @source = nil
    @custom = false
    reset()

  -> sample(scene)
    # World-projected UVs cover [0,1] before translating to the origin.
    scene.mesh.block(~1.7,0,~1.7,~3.4,~3.4,~3.4,0xffffffff)
    scene.mesh.upload(0)
    node = scene.add(0)
    node.place(-~1.7,-~1.7,-~1.7)
    node.texture = 0
    node.tiling = ~1.0 / ~3.4
    node

  -> measure(v)
    (v * 1000).round.to_f / ~1000.0

  -> reset
    @orbit = @kind == "MODEL" ? ~0.32 : ~0.7853981634
    @tilt = @kind == "MODEL" ? ~0.2 : ~0.54
    @light = -~1.05
    co = Math.cos(@orbit).abs
    si = Math.sin(@orbit).abs
    width = co*@size[0] + si*@size[2]
    height = @size[1]*Math.cos(@tilt) + (@size[0]*si + @size[2]*co)*Math.sin(@tilt)
    reserved = animated?() ? 322 : 240
    @span = [height*@ui.h/(@ui.h-reserved),width*@ui.h/(@ui.w-380),~5.6].max
    @repeat = 1
    @retiled = false
    @scene.channel_view = 0
    @textures.select(-1) if @textures.mip >= 0

  -> cycle_repeat
    @repeat = @repeat == 8 ? 1 : @repeat * 2
    @retiled = true

  -> orbit(yaw,pitch = ~0.0)
    @orbit += yaw
    @tilt += pitch
    @tilt = ~0.0001 if @tilt < ~0.0001
    @tilt = ~1.5706 if @tilt > ~1.5706

  -> close
    @scene.close if @scene != nil
    @scene = nil

  -> try_open(file,compare = false,compressed = true)
    begin
      open(file,compare,compressed)
    rescue error
      @notice = "Could not load this asset"
      << error

  -> compare_storage
    try_open(@path,true,!@scene.upload.compressed) if @scene.upload.blocks

  -> preview_export(folder)
    original = @path
    open(folder,true)
    @original = original
    @cooked = folder
    @notice = "Saved  cooked/" + File.basename(File.dirname(folder))

  -> compare_export
    try_open(@path == @original ? @cooked : @original,true) if @cooked != nil

  -> animated?
    @item.rig != nil && @item.rig.clips.size > 0

  -> edit_model(index,held)
    @editing_model = true
    if animated?()
      @clip_index = index if index < @item.rig.clips.size
      seek(held / ~1000.0) if held >= 0

  -> hold
    animated?() && !@running ? (@seconds*1000).round : -1

  -> clip
    @item.rig.clips[@clip_index]

  -> cycle_clip(delta)
    count = @item.rig.clips.size
    @clip_index = (@clip_index+delta+count)%count
    @seconds = ~0.0

  -> seek(time)
    @running = false
    @seconds = [[time,~0.0].max,clip().duration].min

  -> playback
    y = @ui.h-150
    w = @ui.w-368
    if @ui.click
      @drag = false if @ui.inside(30,y,w,86)
      @scrub = @ui.inside(40,y+48,w-20,36)
    cycle_clip(-1) if ccall("w_tu_key",263)
    cycle_clip(1) if ccall("w_tu_key",262)
    @running = !@running if ccall("w_tu_key",80)
    @scrub = false if !@ui.held && !@ui.click
    seek(clip().duration*(@ui.mx-48) / (w-36)) if @scrub
    @seconds = clip().time(@seconds+ccall("w_tu_dt"),true) if @running

  -> timeline
    y = @ui.h-150
    w = @ui.w-368
    @ui.panel(30,y,w,86)
    prev = @ui.button(46,y+12,36,34,"<")
    play = @ui.button(88,y+12,86,34,@running ? "Pause" : "Play",@running)
    following = @ui.button(180,y+12,36,34,">")
    name = clip().name
    name = name.slice(0,15) + "..." if name.size > 18
    @ui.text(232,y+21,"[@clip_index+1] / [@item.rig.clips.size]    [name]",17,@white,1)
    duration = clip().duration
    @ui.text(w-173,y+21,"[measure(@seconds)]  /  [measure(duration)] s",17,@muted) if w > 630
    x = 48 + (duration > 0 ? ((w-36)*@seconds / duration).round : 0)
    @ui.box(48,y+64,w-36,3,0x32606aff)
    @ui.box(48,y+64,x-48,3,@gold)
    @ui.disk(x,y+65,7,@gold)
    cycle_clip(-1) if prev
    cycle_clip(1) if following
    @running = !@running if play

  -> input
    file = ccall("w_tu_drop")
    try_open(file) if file != nil
    reload() if ccall("w_tu_key",82)
    try_open(@effect) if @effect != nil && ccall("w_tu_key",295)
    if @pattern != nil
      reload() if ccall("w_tu_key",295)
      @pattern.layout
      @pattern.input
      return if @pattern.flat
    reset() if ccall("w_tu_key",70)
    compare_storage() if ccall("w_tu_key",66)
    @textures.move(-1) if @pattern == nil && ccall("w_tu_key",91)
    @textures.move(1) if @pattern == nil && ccall("w_tu_key",93)
    if @pattern == nil && ccall("w_tu_key",32)
      @scene.channel_view = (@scene.channel_view + 1) % @views.size
    @drag = @ui.mx < @ui.w-306 && (@pattern == nil || @ui.my < @ui.h-80) if @ui.click
    playback() if animated?()
    if @drag && @ui.held && !@ui.click
      orbit((@last_x-@ui.mx)*~0.008,(@ui.my-@last_y)*~0.008)
    @last_x = @ui.mx
    @last_y = @ui.my
    wheel = ccall("w_tu_wheel")
    @span *= ~0.9 if wheel > 0 && @span > ~0.6
    @span *= ~1.1 if wheel < 0 && @span < 28
    @light -= ~2.2 * ccall("w_tu_dt") if ccall("w_tu_down",81)
    @light += ~2.2 * ccall("w_tu_dt") if ccall("w_tu_down",69)

  -> panel
    x = @ui.w - 282
    @ui.panel(x-18,14,286,@ui.h-28)
    @ui.cap(x,36,"T U R E A L    /    [@kind]",@gold)
    @ui.text(x,68,@name,21,@white,1)
    @ui.text(x,97,@description,17,@muted)
    @ui.text(x,119,"[@scene.submitted] triangles",17,@muted)
    roomy = @ui.h >= 768
    step = roomy ? 41 : 36
    y = roomy ? 165 : 147
    @ui.cap(x,y,"SURFACE")
    @views.each_with_index ->(name,i)
      if @ui.button(x + i%2*128,y+23 + i/2*step,122,step-5,name,@scene.channel_view == i)
        @scene.channel_view = i
    y += 4*step + (roomy ? 46 : 32)
    if @textures.count > 0
      @ui.cap(x,y,"MIPS    [@textures.levels]")
      @ui.text(x+128,y-1,@textures.storage + " total",16,@muted)
      @ui.text(x,y+22,@textures.summary(@scene.channel_view),16,@white)
      pin = @textures.mip
      @textures.move(-1) if @ui.button(x,y+46,40,33,"<")
      title = pin < 0 ? "Automatic" : "Mip [pin]    /    Auto"
      @textures.select(-1) if @ui.button(x+46,y+46,158,33,title,pin < 0)
      @textures.move(1) if @ui.button(x+210,y+46,40,33,">")
      y += roomy ? 105 : 91
    if roomy || @textures.count == 0
      @ui.cap(x,y,"VIEW")
      y += 23
    if @ui.button(x,y,122,step-5,"Front")
      @orbit = ~0.0
      @tilt = ~0.0001
    reset() if @ui.button(x+128,y,122,step-5,"Reset    F")
    y += step
    if @kind != "MODEL"
      cycle_repeat() if @ui.button(x,y,122,step-5,"Tile    [@repeat] x")
    if @ui.button(x+128,y,122,step-5,"Reload   R")
      return "reload"
    if @effect != nil
      if @ui.button(x,y+step,250,step-5,"Custom shader",@custom)
        @custom = !@custom
        @scene.channel_view = 0
    y = @ui.h - 147
    @ui.text(x,y,@notice,17,@gold) if @effect == nil || @ui.h >= 700
    if @embedded && @kind != "MODEL"
      return "apply" if @ui.button(x,y+26,250,38,"Use on [@target]",true)
    if @embedded && @kind == "MODEL" && (!@editing_model || animated?())
      apply = @editing_model ? "Apply" : "Add to library"
      if animated?()
        apply += @running ? "  /  Loop clip" : "  /  Hold pose"
      return "place" if @ui.button(x,y+26,250,38,apply,true)
    label = @embedded ? "Back to chart" : "Close"
    return "close" if @ui.button(x,y+72,250,38,"[label]     Esc")
    @ui.cap(30,36,"ASSET INSPECTOR",@gold)
    @ui.text(30,64,"Drop a model, texture, material folder or GLSL fragment",19,@white)
    left = 30
    if @cooked != nil
      label = @path == @original ? "View DDS" : "View source"
      return "switch" if @ui.button(left,92,142,33,label)
      left += 148
    elsif @cookable
      return "cook" if @ui.button(left,92,142,33,"Export DDS")
      left += 148
    if @scene.upload.blocks
      auto = @scene.upload.compressed
      gpu = @ui.button(left,92,108,33,"GPU auto",auto)
      decoded = @ui.button(left+114,92,108,33,"Decoded",!auto)
      @ui.text(left+234,100,"B  /  compare",17,@muted)
      return "compare" if (gpu && !auto) || (decoded && auto)
      left += 360
    if @effect != nil
      label = File.basename(@effect)
      label = label.slice(0,30) + "..." if label.size > 33
      top = left == 30 ? 100 : 135
      @ui.text(30,top,"[label]     /     F6 reload",17,@gold)
      @ui.text(30,top+25,@notice,17,@gold) if @ui.h < 700
    @ui.text(30,@ui.h-50,"Drag to orbit     /     Wheel to zoom     /     Q E turn light     /     Space cycles views",17,@muted)
    ""

  -> reload
    editing = @editing_model
    index = @clip_index
    held = hold()
    try_open(@path)
    edit_model(index,held) if editing

  -> bake
    raise "No pattern selected" if @pattern == nil || @output == nil
    folder = @output+Random.uuid.to_s.slice(0,8)
    File.mkdir_p(folder)
    path = folder+"/"+File.basename(@path).slice(0,File.basename(@path).size-File.extname(@path).size)+".png"
    @pattern.map.bake(path)
    @notice = "Saved  cooked/"+File.basename(folder)
    path

  -> pattern_action(action)
    begin
      if action == "bake"
        bake()
      elsif action.starts_with?("size")
        @pattern.map.resize(action.slice(4,action.size-4).to_i)
        @textures = TextureReport.new(@scene,false)
        @notice = ""
    rescue error
      @notice = "Pattern export failed"
      << error

  -> frame(capture = "",controller = nil)
    @ui.read if controller == nil
    input() if capture == ""
    cam = @scene.camera
    cam.width = @ui.w
    cam.height = @ui.h
    cam.reset(0,0,@span)
    cam.turn(@orbit-cam.yaw)
    cam.tilt(@tilt)
    cam.pan(150,animated?() ? 28 : 0)
    @scene.sun = [Math.sin(@light),~0.85,Math.cos(@light)]
    @item.tiling = @repeat / ~3.4 if @kind != "MODEL"
    @item.shader = @custom && @scene.channel_view == 0 ? 3 : 1
    @item.animate(@clip_index,@seconds,false) if animated?()
    ccall("w_tu_begin",0x122531ff)
    if @pattern == nil || !@pattern.flat
      @scene.render(capture == "" ? ccall("w_tu_time") : ~0.0,0,0,~12.0)
    if @pattern != nil
      @pattern.layout
      action = @pattern.panel(@name,@embedded,@notice,@target)
    else
      action = panel()
    timeline() if animated?()
    controller.draw if controller != nil
    ok = capture == "" || ccall("w_tu_capture",capture)
    ccall("w_tu_end")
    raise "Could not export preview" if !ok
    return "close" if ccall("w_tu_key",256)
    pattern_action(action) if @pattern != nil
    reload() if action == "reload"
    compare_storage() if action == "compare"
    compare_export() if action == "switch"
    action

  -> run
    while !ccall("w_tu_quit")
      break if frame() == "close"

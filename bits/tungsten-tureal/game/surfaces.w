in Tidelight

# A material package owns one texture set and optionally a fragment shader
# in the same slot. The chart can share it across terrain and many batches.
+ Surfaces
  ro :missing, :slots, :programs

  -> new(@scene,@library)
    @slots = {}
    @programs = {}
    # Session choices survive chart switches and undo. They never enter
    # saved files or travel with a chart, a material name or a slot ID.
    @approved = {}
    @used = Array.new(64,false)
    @missing = 0

  -> load(key)
    return if @slots[key] != nil
    i = 3
    while i < 64 && @used[i]
      i += 1
    raise "No free material slots" if i == 64
    path = @library.folder(key)
    files = @library.checked(key)
    fragment = files.files["surface.fs"]
    begin
      @scene.material(i,path)
    rescue error
      @scene.release_surface(i)
      raise error
    @slots[key] = i
    @used[i] = true
    if fragment != nil
      @programs[key] = Crypto:SHA256.hexdigest(fragment)
      if enabled?(key)
        begin
          @scene.fragment_source(i,source(key))
        rescue error
          @approved.delete(key)
          << error

  -> enabled?(key)
    @programs[key] != nil && @approved[key] == @programs[key]

  -> source(key)
    raise "Unknown shader" if @programs[key] == nil
    path = @library.folder(key) + "/surface.fs"
    raise "Missing fragment" if File.symlink?(path) || !File.file?(path)
    text = File.read(path)
    raise "Shader changed" if Crypto:SHA256.hexdigest(text) != @programs[key]
    raise "Invalid shader text" if text.include?("\0")
    text

  -> enable(key,text)
    raise "Shader changed" if @programs[key] == nil || text != source(key)
    return if enabled?(key)
    @scene.fragment_source(@slots[key],text)
    @approved[key] = @programs[key]

  -> disable(key)
    @approved.delete(key)
    @scene.release_shader(@slots[key]) if @programs[key] != nil

  -> sync(level,preview)
    active = level.materials
    if preview != nil && preview.surface != nil && !active.include?(preview.surface.key)
      active.push(preview.surface.key)
    @slots.keys.each ->(key)
      if !active.include?(key)
        i = @slots.delete(key)
        @programs.delete(key)
        @scene.release_surface(i)
        @used[i] = false
    @missing = 0
    active.each ->(key)
      begin
        load(key)
      rescue error
        @missing += 1
        << error

  -> bind(node,style,ground = false)
    id = style == nil ? nil : @slots[style.key]
    if id == nil
      node.coverage("auto")
      node.opacity = ~1.0
      node.shader = 1
      node.texture = ground ? 1 : -1
      node.tiling = ground ? ~0.275 : ~1.0
      node.strength = ground ? ~0.28 : ~1.0
      node.triplanar = false
      node.replace_material = false
    else
      node.coverage(style.mode,style.amount*~0.01,style.two_sided)
      node.opacity = style.mode == "blend" ? style.amount*~0.01 : ~1.0
      node.texture = id
      node.shader = enabled?(style.key) ? id : 1
      node.tiling = style.tile * ~0.01
      node.strength = style.strength * ~0.01
      node.triplanar = style.projection == "box"
      node.replace_material = !ground

in Tureal

# One texture can be referenced by several glTF materials. Count its GPU
# storage once. Cache the driver queries only for this inspector session.
+ TextureReport
  ro :bytes, :count, :levels, :mip, :formats

  -> new(@scene,@model)
    @maps = @scene.texture_maps(0,@model)
    @levels = 0
    @bytes = 0
    @mip = -1
    seen = {}
    @formats = []
    @maps.each ->(pair)
      info = pair[1]
      if !seen[info.id]
        @bytes += info.bytes
        @levels = info.count if info.count > @levels
        @formats.push(info.format) if !@formats.include?(info.format)
        seen[info.id] = true
    @count = seen.size

  -> select(level)
    @mip = [[level,-1].max,@levels-1].min
    @scene.preview_mip(0,@mip,@model)

  -> move(delta)
    select((@mip+1+delta+@levels+1)%(@levels+1)-1)

  -> storage
    TextureReport.size_text(@bytes)

  -> .size_text(bytes)
    if bytes < 1024
      return "[bytes] B"
    if bytes < 1048576
      return "[(bytes / ~1024.0).round] KiB"
    tenths = (bytes*~10.0 / 1048576).round
    "[tenths / 10].[tenths%10] MiB"

  -> summary(view)
    dims = []
    formats = []
    @maps.each ->(pair)
      if view == 0 || view == 7 || view == pair[0]+1
        t = pair[1]
        shift = [[@mip,0].max,t.count-1].min
        w = [1,t.width >> shift].max
        h = [1,t.height >> shift].max
        size = "[w] x [h]"
        dims.push(size) if !dims.include?(size)
        formats.push(t.format) if !formats.include?(t.format)
    return "No texture in this channel" if dims.size == 0
    size = dims.size > 1 ? "[dims.size] sizes" : dims.first
    list = formats.join(" / ")
    list = "[formats.size] formats" if size.size + list.size > 25
    "[size]    [list]"

# Count each GL object once per slot for the unshared estimate and
# once across the entire detail set for actual resident texture bytes.
+ ModelStorage
  ro :bytes, :saved, :count, :bindings

  -> new(scene,slots)
    seen = {}
    @bytes = 0
    @saved = 0
    @bindings = 0
    slots.each ->(slot)
      local = {}
      scene.texture_maps(slot,true).each ->(row)
        t = row[1]
        if !local[t.id]
          @bindings += 1
          local[t.id] = true
          if seen[t.id]
            @saved += t.bytes
          else
            @bytes += t.bytes
            seen[t.id] = true
    @count = seen.size

  -> storage
    TextureReport.size_text(@bytes)

  -> savings
    TextureReport.size_text(@saved)

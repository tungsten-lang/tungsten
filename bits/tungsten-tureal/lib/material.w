in Tureal

# Resolve the folder before allocating any GPU resources. A single file can
# supply several channels. Each upload carries its winning channel bitmask.
+ MaterialSet
  ro :paths, :modes, :sources

  -> new(names)
    @paths = Array.new(6, "")
    @modes = Array.new(6, 0)
    @priority = Array.new(6, 0)
    @conflicts = Array.new(6, "")
    names.sort.each ->(name) identify(name)
    @sources = []
    @paths.each_with_index ->(name, i)
      raise "Ambiguous material maps [name] and [@conflicts[i]]" if @conflicts[i] != ""
      @sources.push(name) if name != "" && !@sources.include?(name)
    raise "No supported material maps" if @sources.size == 0

  -> mask(name)
    bits = 0
    @paths.each_with_index ->(path, i)
      bits += 1 << i if path == name
    bits

  -> mode(name)
    @modes[@paths.index(name)]

  -> cookable?
    @sources.each ->(name)
      return false if [".dds",".ktx2"].include?(File.extname(name).downcase)
    true

  -> offer(name, i, mode = 0, rank = 2)
    if rank > @priority[i]
      @paths[i] = name
      @priority[i] = rank
      @modes[i] = mode
      @conflicts[i] = ""
    elsif rank == @priority[i]
      @conflicts[i] = name

  -> identify(name)
    return if name.starts_with?(".")
    ext = File.extname(name)
    return if ![".png",".jpg",".jpeg",".webp",".tga",".bmp",".dds",".ktx2"].include?(ext.downcase)
    stem = name.slice(0,name.size - ext.size).downcase.replace("-", "_").replace(" ", "_")
    parts = stem.split("_")
    parts.pop if parts.size > 0 && ["1k","2k","4k","8k","16k"].include?(parts.last)
    return if parts.size == 0
    kind = parts.last
    if parts.size > 1
      pair = parts[parts.size-2] + kind
      kind = pair if ["basecolor","ambientocclusion","norogl","norgl","nordx","normalgl","normaldx","metallicroughness"].include?(pair)
    case kind
    when "diff", "albedo", "diffuse", "color", "basecolor"
      offer(name,0)
    when "metal", "metalness", "metallic"
      offer(name,1)
    when "nor", "normal", "normalgl", "norgl", "normalopengl", "norogl"
      offer(name,2)
    when "normaldx", "nordx", "normaldirectx"
      offer(name,2,2,1)
    when "rough", "roughness"
      offer(name,3)
    when "ao", "ambientocclusion", "occlusion"
      offer(name,4)
    when "emission", "emissive"
      offer(name,5)
    when "arm", "orm", "occlusionroughnessmetallic", "metallicroughness"
      offer(name,1,1,1)
      offer(name,3,1,1)
      offer(name,4,1,1) if kind != "metallicroughness"

use survey
use prop
use emitter
use lamp
use sea_state
use weather

in Tidelight

# Printable two-layer levels. Decode into a fresh grid before replacing
# anything in memory, including when opening unfinished editor drafts.
+ Island
  ro :grid, :props, :sounds, :lamps, :flora, :tides, :details
  rw :days, :ground, :moonlit, :sea, :weather

  # Allow a placement with material and animation on every cell.
  -> .byte_limit
    3145728

  -> .plants
    ["Poppies","Lupines","Sea oats"]

  -> .densities
    [3,6,10]

  -> new(width, depth, @days)
    @grid = Tureal:Grid.new(width, depth)
    @props = {}
    @details = {}
    @sounds = {}
    @lamps = {}
    @flora = {}
    @moonlit = false
    @tides = "LH"
    @sea = nil
    @weather = nil
    @ground = nil

  # The first character describes day one. A high stretch may span
  # multiple dawns, including the boundary between two repeats.
  -> schedule(pattern)
    raise "Expected a tide cycle of two to eight days" if type(pattern) != "String" || pattern.size < 2 || pattern.size > 8
    raise "A tide cycle needs low and high water" if !pattern.include?("L") || !pattern.include?("H") || pattern.replace("L","").replace("H","") != ""
    @tides = pattern

  -> high_on?(day)
    @tides[(day-1)%@tides.size] == "H"

  -> next_change(day)
    next_day = day+1
    while high_on?(day) == high_on?(next_day)
      next_day += 1
    next_day

  -> .load_text(text)
    raise "Level exceeds 3 MiB" if text.size > Island.byte_limit
    lines = text.replace("\r", "").strip.split("\n")
    raise "Missing Tidelight header" if lines.size < 3
    header = lines[0].split(" ")
    legacy = header.size == 3 && header[1] == "1"
    meshes = header.size == 4 && header[1] == "14"
    finishes = meshes || (header.size == 4 && header[1] == "13")
    clouds = finishes || (header.size == 4 && header[1] == "12")
    water = clouds || (header.size == 4 && header[1] == "11")
    calendar = water || (header.size == 4 && header[1] == "10")
    optics = calendar || (header.size == 4 && header[1] == "9")
    fields = optics || (header.size == 4 && header[1] == "8")
    lighting = fields || (header.size == 4 && header[1] == "7")
    audio = lighting || (header.size == 4 && header[1] == "6")
    animation = audio || (header.size == 4 && header[1] == "5")
    coverage = animation || (header.size == 4 && header[1] == "4")
    surfaces = coverage || (header.size == 4 && header[1] == "3")
    raise "Unknown level format" if header[0] != "TIDELIGHT" || (!legacy && !surfaces && (header.size != 4 || header[1] != "2"))
    days = header[2].to_i
    raise "Invalid storm deadline" if days < 1 || days > 30 || days.to_s != header[2]
    depth = legacy ? (lines.size - 1) / 2 : header[3].to_i
    width = lines[1].size
    raise "Invalid layer depth" if !legacy && depth.to_s != header[3]
    raise "Expected terrain and heights" if depth * 2 + 1 > lines.size || (legacy && depth * 2 + 1 != lines.size)
    island = Island.new(width, depth, days)
    i = 0
    while i < island.grid.count
      row = 1 + i / width
      terrain = lines[row]
      elevations = lines[row + depth]
      raise "Unequal row widths" if terrain.size != width || elevations.size != width
      kind = terrain[i % width]
      digit = elevations[i % width]
      raise "Unknown terrain at [i]" if !".~sgf^HPBRM".include?(kind)
      raise "Invalid elevation at [i]" if !"0123".include?(digit) || (".~s".include?(kind) && digit != "0")
      island.grid.tiles[i] = kind
      island.grid.heights[i] = digit.to_i
      i += 1
    row = 1 + 2*depth
    poses = 0
    keys = []
    levels = {}
    while row < lines.size
      words = lines[row].split(" ")
      if meshes && words.size == 4 && words[0] == "Q"
        source = words[1]
        levels[source] = [] if levels[source] == nil
        raise "Too many detail records" if levels.size > 59 || levels[source].size >= 7
        raise "Expected a whole pixel size" if words[2].to_i.to_s != words[2]
        levels[source].push([words[2].to_i,words[3]])
      elsif clouds && words[0] == "C"
        raise "Duplicate cloud layer" if island.weather != nil
        island.weather = Weather.decode(words.drop(1))
      elsif water && words[0] == "W"
        raise "Duplicate sea state" if island.sea != nil
        island.sea = SeaState.decode(words.drop(1),finishes)
      elsif calendar && words.size == 2 && words[0] == "D"
        raise "Duplicate tide cycle" if island.tides != "LH"
        raise "Use the default tide format" if words[1] == "LH"
        island.schedule(words[1])
      elsif fields && words.size == 4 && words[0] == "F"
        index = words[1].to_i
        species = words[2].to_i
        count = words[3].to_i
        raise "Invalid planting" if [index,species,count].join(" ") != words.drop(1).join(" ")
        raise "Expected one planting per meadow" if index < 0 || index >= island.grid.count || island.grid.tiles[index] != "g" || island.flora.has_key?(index)
        raise "Unknown foliage" if species < 0 || species >= Island.plants.size || !Island.densities.include?(count)
        island.flora[index] = [species,count]
      elsif lighting && words == ["N"]
        raise "Duplicate night setting" if island.moonlit
        island.moonlit = true
      elsif lighting && (words.size == 9 || (optics && words.size == 10)) && words[0] == "L"
        index = words[1].to_i
        raise "Invalid lamp cell" if index < 0 || index >= island.grid.count || island.lamps[index] != nil
        raise "Too many lights" if island.lamps.size >= Tureal:LightGrid.limit
        island.lamps[index] = Lamp.decode(words)
      elsif audio && words.size == 6 && words[0] == "S"
        index = words[1].to_i
        raise "Invalid sound placement" if index < 0 || index >= island.grid.count || island.sounds[index] != nil
        island.sounds[index] = Emitter.decode(words)
      elsif animation && words.size == 4 && words[0] == "A"
        [1,2,3].each ->(n)
          raise "Invalid animation number" if words[n].to_i.to_s != words[n]
        index = words[1].to_i
        p = island.props[index]
        raise "Missing object or duplicate animation" if p == nil || p.playback?
        prop = p.with_animation(words[2].to_i,words[3].to_i)
        raise "Redundant animation record" if !prop.playback?
        island.props[index] = prop
        poses += 1
      elsif surfaces && words.size == 2 && words[0] == "M"
        key = words[1]
        raise "Invalid material table" if keys.size >= 60 || keys.include?(key) || !Tureal:Library.portable?(key,true)
        keys.push(key)
      elsif surfaces && (words.size == 5 || (coverage && words.size == 8)) && words[0] == "T"
        raise "Duplicate terrain material" if island.ground != nil
        island.ground = Surface.decode(words.slice(1,words.size-1),keys)
      else
        valid = words.size == 8 || (surfaces && words.size == 12) || (coverage && words.size == 15)
        raise "Expected object record" if !valid || words[0] != "P"
        [1,3,4,5,6,7].each ->(n)
          raise "Invalid object number" if words[n].to_i.to_s != words[n]
        index = words[1].to_i
        raise "Invalid object cell" if index < 0 || index >= island.grid.count || island.props[index] != nil
        style = words.size > 8 ? Surface.decode(words.slice(8,words.size-8),keys) : nil
        island.props[index] = Prop.new(words[2],words[3].to_i,words[4].to_i,words[5].to_i,words[6].to_i,words[7].to_i,style)
      row += 1
    raise "Missing mesh detail" if meshes && levels.size == 0
    island.set_details(levels) if meshes
    raise "Missing water finish" if finishes && !meshes && (island.sea == nil || island.sea.finish == 0)
    raise "Missing cloud layer" if clouds && !finishes && island.weather == nil
    raise "Missing sea state" if water && !clouds && island.sea == nil
    raise "Missing tide cycle" if calendar && !water && island.tides == "LH"
    raise "Missing lamp size" if optics && !calendar && !island.lamps.values.any?(->(lamp) lamp.size != 2)
    raise "Missing foliage" if fields && !optics && island.flora.size == 0
    raise "Missing lighting" if lighting && !fields && island.lamps.size == 0 && !island.moonlit
    raise "Missing sound layer" if audio && !lighting && island.sounds.size == 0
    raise "Too many sounds" if !island.sound_capacity?
    raise "Missing animation" if !audio && animation && poses == 0
    raise "Unused material" if surfaces && ((!animation && keys.size == 0) || keys.size != island.materials.size)
    raise "Too many model types" if !meshes && island.imports.size > 59
    island

  # A chart owns a flat list of alternates per source. Using an alternate
  # as a primary elsewhere never recursively expands its own levels.
  -> set_details(table)
    copy = {}
    table.keys.each ->(key)
      rows = table[key]
      raise "Expected an imported model" if type(key) != "String" || !Tureal:Library.portable?(key)
      raise "Choose one to seven alternates" if rows.size < 1 || rows.size > 7
      used = [key]
      prior = 4097
      copy[key] = []
      rows.each ->(row)
        raise "Invalid mesh level" if row.size != 2 || type(row[0]) != "Int" || type(row[1]) != "String" || !Tureal:Library.portable?(row[1])
        raise "Use descending sizes from 4096 to 1 px" if row[0] < 1 || row[0] >= prior
        raise "Choose distinct models" if used.include?(row[1])
        prior = row[0]
        used.push(row[1])
        copy[key].push([prior,row[1]])
    raise "59 imported models per chart" if imports(copy).size > 59
    raise "Use static models for detail" if !static_placements?(copy)
    @details = copy

  -> detail_keys(table = @details)
    keys = {}
    table.keys.each ->(source)
      keys[source] = true
      table[source].each ->(row) keys[row[1]] = true
    keys

  -> static_placements?(table = @details)
    return true if table.size == 0
    keys = detail_keys(table)
    !@props.values.any?(->(p) p.playback? && keys.has_key?(p.key))

  -> imports(table = @details)
    keys = detail_keys(table)
    @props.values.each ->(prop)
      keys[prop.key] = true if prop.key.size > 64
    keys.keys.sort

  -> materials
    keys = {}
    keys[@ground.key] = true if @ground != nil
    @props.values.each ->(p)
      keys[p.surface.key] = true if p.surface != nil
    keys.keys.sort

  -> dependencies
    imports() + materials() + waves()

  -> waves
    keys = {}
    @sounds.values.each ->(point)
      keys[point.key] = true if point.key.size > 64
    keys.keys.sort

  -> sound_capacity?
    @sounds.size <= 128 && waves().size <= 8

  -> terrain_rows
    rows = []
    [@grid.tiles, @grid.heights].each ->(layer)
      i = 0
      while i < layer.size
        rows.push(layer.slice(i, @grid.width).join(""))
        i += @grid.width
    rows.join("\n")

  -> .placement_row(i,p,ids)
    row = "P [i] [p.encode]"
    row += " " + p.surface.encode(ids) if p.surface != nil
    row += "\nA [i] [p.clip] [p.hold]" if p.playback?
    row

  -> encode(scenery = true,audio = true,cache = nil)
    objects = scenery && @props.size > 0
    header = objects ? "TIDELIGHT 2 [@days] [@grid.depth]" : "TIDELIGHT 1 [@days]"
    keys = scenery ? materials() : []
    header = "TIDELIGHT 3 [@days] [@grid.depth]" if keys.size > 0
    rows = [header,cache == nil ? terrain_rows() : cache.terrain(self)]
    ids = {}
    keys.each_with_index ->(key,i)
      ids[key] = i
      rows.push("M [key]")
    rows.push("T " + @ground.encode(ids)) if scenery && @ground != nil
    advanced = scenery && @ground != nil && @ground.extended?
    animation = false
    if objects
      cells = cache == nil ? @props.keys.sort : cache.order(@props.keys,keys)
      cells.each_with_index ->(i,j)
        p = @props[i]
        advanced = true if p.surface != nil && p.surface.extended?
        animation = true if p.playback?
        rows.push(cache == nil ? Island.placement_row(i,p,ids) : cache.placement(j,i,p,ids))
    rows[0] = "TIDELIGHT 4 [@days] [@grid.depth]" if advanced
    rows[0] = "TIDELIGHT 5 [@days] [@grid.depth]" if animation
    if scenery && audio && @sounds.size > 0
      rows[0] = "TIDELIGHT 6 [@days] [@grid.depth]"
      @sounds.keys.sort.each ->(i)
        rows.push("S [i] [@sounds[i].encode]")
    if scenery && (@moonlit || @lamps.size > 0)
      rows[0] = "TIDELIGHT 7 [@days] [@grid.depth]"
      rows.push("N") if @moonlit
      @lamps.keys.sort.each ->(i)
        rows.push("L [i] [@lamps[i].encode]")
    if scenery && @flora.size > 0
      rows[0] = "TIDELIGHT 8 [@days] [@grid.depth]"
      @flora.keys.sort.each ->(i)
        rows.push("F [i] [@flora[i][0]] [@flora[i][1]]")
    if scenery && @lamps.values.any?(->(lamp) lamp.size != 2)
      rows[0] = "TIDELIGHT 9 [@days] [@grid.depth]"
    if @tides != "LH"
      rows[0] = "TIDELIGHT 10 [@days] [@grid.depth]"
      rows.push("D [@tides]")
    if scenery && @sea != nil
      rows[0] = "TIDELIGHT 11 [@days] [@grid.depth]"
      rows.push("W [@sea.encode]")
    if scenery && @weather != nil
      rows[0] = "TIDELIGHT 12 [@days] [@grid.depth]"
      rows.push("C [@weather.encode]")
    if scenery && @sea != nil && @sea.finish != 0
      rows[0] = "TIDELIGHT 13 [@days] [@grid.depth]"
    if scenery && @details.size > 0
      rows[0] = "TIDELIGHT 14 [@days] [@grid.depth]"
      @details.keys.sort.each ->(key)
        @details[key].each ->(row)
          rows.push("Q [key] [row[0]] [row[1]]")
    rows.join("\n") + "\n"

  -> survey
    Survey.new(@grid,@days)

  -> problems
    survey().issues

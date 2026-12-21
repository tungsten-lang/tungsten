use island
in Tidelight

# Each command is deterministic and atomic. Saves replay validated commands
# against the exact starting chart, so a later edit cannot change a voyage.
+ Voyage
  ro :changes
  ro :level, :pos, :wood, :prisms, :lit, :total, :day, :ap, :seen, :used, :routes, :status, :note, :log, :home, :trail
  ro :rescued, :crews, :escort, :tidal, :chart, :custom, :convoy, :arrivals

  -> new(source, @custom = false)
    errors = source.problems
    raise errors[0] if errors.size > 0
    @chart = source.encode
    @level = Island.load_text(@chart)
    @grid = @level.grid
    @home = @grid.tiles.index("H")
    @pos = @home
    @day = 1
    @ap = 8
    @wood = 1
    @prisms = 1
    @lit = 0
    @total = @grid.tiles.count ->(t) t == "B"
    @crews = @grid.tiles.count ->(t) t == "R"
    @rescued = 0
    @escort = false
    @bars = []
    @grid.tiles.each_with_index ->(k,i) @bars.push(i) if k == "s"
    @tidal = @bars.size > 0
    @seen = Array.new(@grid.count, false)
    @used = Array.new(@grid.count, false)
    @status = "sailing"
    @log = []
    @trail = []
    @convoy = []
    @arrivals = []
    @note = "Light the beacons, then return to port."
    @note = "Survey to find crews. Escort one home at a time." if @crews > 0
    @note = "Trade beside a stall for a prism. Save wood for bridges." if @grid.tiles.include?("M")
    @changes = []
    reveal(@pos, 4)
    refresh()

  -> reveal(center, range)
    @grid.around(center, range).each ->(n) discover(n)

  -> discover(i)
    return if @seen[i]
    @seen[i] = true
    @changes.push(i)

  -> consume(i)
    @used[i] = true
    @changes.push(i)

  -> cost(i)
    return 0 if !@seen[i]
    Rules.step(@grid.tiles[i],@grid.heights[i],@used[i],high?)

  -> high?
    @tidal && @level.high_on?(@day)

  -> elapsed
    @day * 8 - @ap

  # Use the same discovery rule for route planning, saves and replays.
  # A signal charts one camp, without revealing the route to reach it.
  -> survey
    reveal(@pos, 5)
    @note = "Surveyed the surrounding coast."
    return if @crews == 0
    nearest = -1
    distance = @grid.count
    w = @grid.width
    i = 0
    while i < @grid.count
      if @grid.tiles[i] == "R" && !@seen[i]
        d = (i % w - @pos % w).abs + (i / w - @pos / w).abs
        if d < distance
          nearest = i
          distance = d
      i += 1
    if nearest >= 0
      discover(nearest)
      @note = "Signal located. Look for a rescue ring."

  -> refresh
    # Every step costs at least one action. Only the diamond within the
    # current budget can enter this turn's route search.
    costs = Array.new(@grid.count,0)
    w = @grid.width
    cx = @pos%w
    cz = @pos / w
    dz = -@ap
    while dz <= @ap
      reach = @ap-dz.abs
      z = cz+dz
      if z >= 0 && z < @grid.depth
        x = [0,cx-reach].max
        while x < w && x <= cx+reach
          i = z*w+x
          costs[i] = cost(i)
          x += 1
      dz += 1
    @routes = Tureal:Routes.new(@grid, @pos, costs, @ap)

  -> collect(i)
    return nil if @used[i]
    k = @grid.tiles[i]
    cue = nil
    if k == "H" && @escort
      cue = "home"
      @escort = false
      @rescued += 1
      @note = "Crew ashore. [@rescued] of [@crews] safe."
    if k == "R"
      if @escort
        @note = "Bring the first crew home, then return."
      else
        @escort = true
        cue = "crew"
        consume(i)
        @note = "Crew following. Return to the harbor."
    if k == "f"
      cue = "timber"
      @wood += 2
      consume(i)
      @note = "Salvaged two timbers from the grove."
    if k == "P"
      cue = "prism"
      @prisms += 1
      consume(i)
      @note = "Recovered a prism from the ruins."
    if k == "B" && @prisms > 0
      cue = "beacon"
      @prisms -= 1
      @lit += 1
      consume(i)
      reveal(i, 5)
      @note = @lit == @total && @rescued == @crews ? "All lights burning. Return to the harbor!" : "Beacon lit. The mist lifts."
    cue

  -> trade?(i)
    i >= 0 && i < @grid.count && @grid.tiles[i] == "M" && !@used[i] && @grid.neighbors(@pos).include?(i)

  -> bridge?(i)
    return false if i < 0 || i >= @grid.count
    k = @grid.tiles[i]
    (k == "~" || (high? && k == "s")) && @grid.neighbors(@pos).include?(i)

  -> command(i)
    return false if @status != "sailing"
    @changes = []
    @trail = []
    @convoy = []
    @arrivals = []
    if i == -1
      if @day == @level.days
        @status = "lost"
        @note = "The storm took the coast."
      else
        previous_high = high?()
        @day += 1
        @ap = 8
        @note = "Dawn breaks. Eight actions restored."
        if @tidal
          if previous_high != high?()
            @bars.each ->(bar) @changes.push(bar) if @grid.tiles[bar] == "s"
          @note = high? ? "High tide. Bridge flooded bars or wait." : "Low tide. Sandbars are open."
          @note = "On a post. Step ashore, build or wait." if high? && @grid.tiles[@pos] == "s"
    elsif i == -2
      return false if @ap < 2
      @ap -= 2
      survey()
    elsif trade?(i)
      return false if @wood < 1 || @ap < 1
      @wood -= 1
      @ap -= 1
      @prisms += 1
      consume(i)
      @note = "Traded a timber for a prism. This stall is sold out."
    elsif bridge?(i)
      return false if @wood < 1 || @ap < 2
      @ap -= 2
      @wood -= 1
      @grid.tiles[i] = "="
      @changes.push(i)
      @note = "Crossing built. Click the planks to cross."
    elsif i >= 0 && i < @grid.count && @routes.distance[i] > 0
      @ap -= @routes.distance[i]
      @trail = @routes.path(i)
      @convoy = [@escort]
      @note = "Expedition advanced."
      @trail.each ->(n)
        @pos = n
        reveal(n, 3)
        @arrivals.push(collect(n))
        @convoy.push(@escort)
      @note = "Find a prism and return here." if @grid.tiles[i] == "B" && !@used[i]
      if @pos == @home && @lit == @total && @rescued == @crews
        @status = "won"
        @note = @crews > 0 ? "Everyone is safe." : "The fleet is home."
    else
      return false
    @log.push(i)
    refresh()
    true

  -> restart
    Voyage.new(Island.load_text(@chart),@custom)

  # Only upgrade a stock voyage when the full old chart differs solely
  # by an added sound layer. Revalidate each command before swapping it in.
  -> rescore(text)
    source = Island.load_text(text)
    raise "Different chart" if @custom || source.encode(true,false) != @chart
    next_run = Voyage.new(source)
    @log.each ->(i)
      raise "Invalid old command" if !next_run.command(i)
    next_run

  -> save(path)
    header = @custom ? "VOYAGE 2 custom" : "VOYAGE 1"
    File.atomic_write(path, @chart + header + "\n" + @log.join(" ") + "\n")

  -> .load(path)
    raise "Save too large" if File.size(path) > Island.byte_limit+65536
    data = File.read(path)
    raise "Save too large" if data.size > Island.byte_limit+65536
    custom = data.include?("VOYAGE 2 custom\n")
    parts = data.split(custom ? "VOYAGE 2 custom\n" : "VOYAGE 1\n")
    raise "Invalid save" if parts.size != 2
    voyage = Voyage.new(Island.load_text(parts[0]),custom)
    parts[1].strip.split(" ").each ->(word)
      if word != ""
        value = word.to_i
        raise "Invalid order" if value.to_s != word || !voyage.command(value)
    voyage

use editor
use replay
in Tidelight

# A playtest owns a separate simulation. The campaign and unsaved chart
# remain untouched when a player switches modes, even after a defeat.
+ Session
  ro :voyage, :editor, :mode, :index, :names, :notice, :slot, :custom
  ro :library, :models, :materials, :last_export, :records, :proof, :replay, :atlas
  ro :sounds

  -> new(@assets, @storage)
    @library = Tureal:Library.new(@storage + "/library")
    @models = Prop.builtins + @library.keys
    @materials = @library.keys(true)
    @sounds = Emitter.builtins + @library.waves
    @labels = {}
    @names = ["Lantern Bay", "The Narrows", "Gull's Reach", "Driftwood Key", "Splitwater", "Last Lantern", "Glass Strait", "Night Market", "Bell Shoal", "Saltglass", "Breakers", "Sunbreak", "Stillwater", "Crown Inlet"]
    @maps = ["haven", "sound", "reach", "drift", "split", "last", "strait","market","bell","saltglass","breakers","sunbreak","stillwater","crown"]
    @stock = Tureal:Library.new(@assets + "/levels/library")
    @atlas = []
    @records = []
    @maps.each_with_index ->(name,i)
      source = chart(i)
      @atlas.push(source)
      prior = source.sounds.size > 0 ? source.encode(true,false) : nil
      @records.push(Replay.win(record_path(i),source.encode,prior))
    @proof = nil
    @replay = nil
    @slot = 1
    @notice = ""
    @custom = false
    @editor = nil
    @mode = "play"
    embark(0)

  -> chart(index)
    Island.load_text(File.read(@assets + "/levels/" + @maps[index] + ".isle"))

  -> embark(index)
    candidate = Voyage.new(chart(index))
    stock_models(candidate.level)
    @index = index
    @voyage = candidate
    @custom = false
    @mode = "play"
    @notice = ""

  -> level
    @mode == "edit" ? @editor.level : @voyage.level

  -> title
    return @replay.title if @mode == "replay"
    return "Chart [@slot]" if @mode != "play"
    @custom ? "Custom chart" : @names[@index]

  -> edit
    if @mode == "play"
      @campaign = @voyage
      @editor = Editor.new(@voyage.restart.level) if @editor == nil
    @editor.finish
    @mode = "edit"
    @notice = ""

  -> leave
    @editor.finish
    @voyage = @campaign
    @mode = "play"
    @notice = ""

  -> test
    @editor.finish
    @editor.inspect_chart
    errors = @editor.report.issues
    if errors.size > 0
      @notice = errors[0]
      return false
    @editor.dismiss
    @voyage = Voyage.new(@editor.level,true)
    @mode = "test"
    @notice = ""
    true

  -> restart
    @voyage = @voyage.restart
    @notice = ""

  -> order(i)
    return false if @mode != "play" && @mode != "test"
    @notice = ""
    return false if !@voyage.command(i)
    if @voyage.status == "won"
      if @mode == "test"
        keep_proof(@voyage)
      elsif !@custom && @voyage.chart == @atlas[@index].encode
        previous = @records[@index]
        if previous == nil || previous.elapsed > @voyage.elapsed
          @records[@index] = @voyage
          archive(@voyage,record_path(@index))
    true

  -> record_path(i)
    @storage + "/records/" + @maps[i] + ".sav"

  -> proof_path(text)
    @storage + "/proofs/" + Crypto:SHA256.hexdigest(text) + ".sav"

  -> archive(win,path)
    begin
      File.mkdir_p(File.dirname(path))
      win.save(path)
    rescue error
      @notice = "Replay could not be saved."
      << error

  -> keep_proof(win)
    @proof = win
    archive(win,proof_path(win.chart))

  -> check_proof
    text = @editor.level.encode
    if @proof == nil || @proof.chart != text
      @proof = Replay.win(proof_path(text),text)
    @proof

  -> watch(index)
    return if @mode == "replay"
    if index < 0
      win = check_proof()
      name = "Chart [@slot]"
    else
      win = @records[index]
      name = @names[index]
    return if win == nil
    stock_models(win.level) if index >= 0
    @previous = @voyage
    @resume = @mode
    @replay = Replay.new(win,name)
    @mode = "replay"
    @notice = ""
    @voyage = @replay.voyage

  -> seek(cursor)
    @replay.seek(cursor)
    @voyage = @replay.voyage

  -> stop_replay
    @voyage = @previous
    @mode = @resume
    @replay = nil

  -> cycle
    @slot = @slot % 3 + 1
    @notice = "Selected chart [@slot]"

  -> model_name(key)
    if key.size > 64
      @labels[key] = @library.label(key) if @labels[key] == nil
      return @labels[key]
    ["Windmill","Boathouse","Camp","Buoy","Cutter","Pennant"][Prop.builtins.index(key)]

  -> cycle_model(direction)
    i = @models.index(@editor.object.key) || 0
    @editor.choose(@models[(i + direction + @models.size) % @models.size])

  -> sound_name(key)
    if key.size > 64
      @labels[key] = @library.label(key) if @labels[key] == nil
      return @labels[key]
    ["Buoy bell","Gulls","Breakers","Wind","Chimes"][Emitter.builtins.index(key)]

  -> import_sound(path)
    key = @library.add_wave(path)
    @sounds.push(key) if !@sounds.include?(key)
    @editor.choose_sound(key)
    @notice = "Click a tile to place sound"

  -> cycle_sound(direction)
    i = @sounds.index(@editor.emitter.key) || 0
    @editor.choose_sound(@sounds[(i+direction+@sounds.size)%@sounds.size])

  -> apply_surface(key,repeat = 1)
    ground = @editor.tool == "terrain"
    projection = ground || @editor.object.key.size > 64 ? "uv" : "box"
    tile = ground ? 25 * repeat : 100 * repeat
    @editor.set_surface(Surface.new(key,tile,ground ? 30 : 100,projection))
    @materials.push(key) if !@materials.include?(key)
    @notice = ground ? "Terrain material applied" : (@editor.selected < 0 ? "Material set on brush" : "Object material applied")

  -> next_surface(direction)
    return if @materials.size == 0
    style = @editor.surface
    i = style == nil ? (direction < 0 ? 0 : -1) : (@materials.index(style.key) || 0)
    @materials[(i + direction + @materials.size) % @materials.size]

  -> add_model(file)
    register_model(@library.add(file))

  -> register_model(key)
    @models.push(key) if !@models.include?(key)
    key

  -> import_model(file)
    key = add_model(file)
    @editor.choose(key)
    @notice = "Click a tile to place"

  -> assign_detail(key,rows)
    if rows.size > 0
      @library.checked(key,true)
      rows.each ->(row) @library.checked(row[1],true)
    @editor.assign_detail(key,rows)

  # Only install bundled meshes when opening a chart that uses them.
  # A save or best route can travel without the player's local library.
  -> stock_models(chart)
    missing = []
    chart.imports.each ->(key)
      missing.push(key) if !File.file?(@library.path(key)) && File.file?(@stock.path(key))
    @stock.transfer(missing,@library.root,chart.detail_keys) if missing.size > 0
    missing.each ->(key) register_model(key)

  -> check_dependencies(chart)
    stock_models(chart)
    models = chart.detail_keys
    chart.dependencies.each ->(key) @library.checked(key,models.has_key?(key))

  # An export is a snapshot. Publish its chart only once every referenced
  # file has been copied and verified. Never replace a previous export.
  -> export_chart
    @editor.finish
    id = "chart-[@slot]-" + Random.uuid.to_s.slice(0,8)
    parent = @storage + "/exports/"
    temp = parent + "." + id
    File.mkdir_p(temp)
    @library.transfer(@editor.level.dependencies,temp + "/library",@editor.level.detail_keys)
    @proof.save(temp + "/solution.sav") if check_proof() != nil
    File.atomic_write(temp + "/chart.isle",@editor.level.encode)
    File.rename(temp,parent + id)
    @last_export = parent + id
    @notice = "Exported [id]"
    @last_export

  -> import_chart(path)
    candidate = Island.load_text(File.read(path))
    import_dependencies(candidate,path)
    @editor.replace(candidate)
    @notice = "Imported chart. Save to keep."
    path = File.dirname(path) + "/solution.sav"
    if File.file?(path)
      win = Replay.win(path,candidate.encode)
      if win != nil
        keep_proof(win)
      else
        @notice = "Chart loaded. Invalid replay."

  -> play_chart(path)
    candidate = Voyage.new(Island.load_text(File.read(path)),true)
    import_dependencies(candidate.level,path)
    @voyage = candidate
    @mode = "play"
    @custom = true
    @notice = ""

  -> import_dependencies(candidate,path)
    source = Tureal:Library.new(File.dirname(path) + "/library")
    source.transfer(candidate.dependencies,@storage + "/library",candidate.detail_keys)
    @models = Prop.builtins + @library.keys
    @materials = @library.keys(true)
    @sounds = Emitter.builtins + @library.waves

  -> store
    File.mkdir_p(@storage)
    if @mode == "edit"
      @editor.save(@storage + "/chart-[@slot].isle")
      @notice = "Chart [@slot] saved"
    elsif @mode == "play"
      @voyage.save(@storage + "/expedition.sav")
      @notice = "Expedition saved"

  -> restore
    if @mode == "edit"
      path = @storage + "/chart-[@slot].isle"
      if File.file?(path)
        candidate = Island.load_text(File.read(path))
        check_dependencies(candidate)
        @editor.replace(candidate)
        @notice = "Opened chart [@slot]"
      else
        @notice = "Chart [@slot] is empty"
    elsif @mode == "play"
      path = @storage + "/expedition.sav"
      if File.file?(path)
        candidate = Voyage.load(path)
        check_dependencies(candidate.level)
        @voyage = candidate
        @custom = true
        original = @voyage.restart.level
        @names.each_with_index ->(name, i)
          if !candidate.custom && @atlas[i].grid.width == original.grid.width
            if original.sounds.size == 0 && @atlas[i].sounds.size > 0 && @atlas[i].encode(true,false) == candidate.chart
              @voyage = candidate.rescore(@atlas[i].encode)
              @index = i
              @custom = false
            elsif @atlas[i].encode(original.props.size > 0 || original.details.size > 0 || original.sounds.size > 0 || original.lamps.size > 0 || original.moonlit || original.sea != nil || original.weather != nil || original.flora.size > 0) == original.encode
              @index = i
              @custom = false
        @notice = "Expedition restored"
      else
        @notice = "No expedition saved"

  -> notify(message)
    @notice = message

  # Keep the last unsaved workspace separate from the three named slots.
  # Recovery is explicit and undoable, so even a stale draft is harmless.
  -> backup
    return if @editor == nil
    @editor.finish
    text = @editor.unsaved_chart
    if text != nil
      File.mkdir_p(@storage)
      File.atomic_write(@storage + "/recovery.isle",text)

  -> recover
    path = @storage + "/recovery.isle"
    if File.file?(path)
      candidate = Island.load_text(File.read(path))
      check_dependencies(candidate)
      @editor.replace(candidate)
      @notice = "Recovered last unsaved chart"
    else
      @notice = "No recovery chart found"

  -> copy_campaign
    @editor.replace(@campaign.restart.level)
    @notice = "Copied the expedition chart"

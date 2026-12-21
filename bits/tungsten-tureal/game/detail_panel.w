use ../lib/reduced_model
in Tidelight

# Changes stay in the panel until Apply. Reopening or changing the
# selected source discards the draft without touching chart history.
+ DetailPanel
  ro :active, :candidate, :pixels, :job, :report

  -> new(@session,@ui,@hud,@scenery)
    @gold = 0xffcf70ff
    @aqua = 0x79e6d2ff
    @white = 0xfff7dfff
    @percent = 25
    @job = nil
    close()

  -> close
    @active = false
    @source = nil
    @accept = false

  -> toggle
    if @active
      close()
    else
      @active = true
      sync()

  -> sync
    return if !@active
    e = @session.editor
    if @session.mode != "edit" || !e.objects?() || e.object.key.size <= 64 || e.report != nil
      close()
      return
    key = e.object.key
    rows = e.level.details[key] || []
    if @source != key || @rows != rows
      @source = key
      @rows = rows
      select(0)

  -> available?(key)
    return false if key.size <= 64 || key == @source
    @rows.each_with_index ->(row,i)
      return false if i != @index && row[1] == key
    true

  -> select(index)
    return if index < 0 || index > @rows.size || index >= 7
    @report = ""
    @accept = false
    @index = index
    if index == @rows.size
      @candidate = nil
      @pixels = index == 0 ? 48 : [1,@rows.last[0] / 2].max
      cycle(1)
    else
      @pixels = @rows[index][0]
      @candidate = @rows[index][1]

  -> cycle(direction)
    @accept = false
    @report = ""
    keys = @session.models
    i = @candidate == nil ? -1 : keys.index(@candidate)
    i = -1 if i == nil
    keys.size.times ->
      i = (i+direction+keys.size)%keys.size
      if available?(keys[i])
        @candidate = keys[i]
        return

  -> drop(path)
    key = @session.add_model(path)
    if available?(key)
      @accept = false
      @report = ""
      @candidate = key
      @session.notify("Apply to update this chart")
    else
      @session.notify("Choose a different mesh")

  -> generate
    return if @job != nil
    begin
      @job = Tureal:ReductionJob.new(@session.library,@source,@percent)
      @accept = true
      @candidate = nil
      @report = ""
    rescue error
      @session.notify("Cannot start mesh reduction")
      << error

  -> poll(wait = false)
    return if @job == nil
    begin
      result = @job.result(wait)
      return if result == nil
      @job = nil
      key = result[0]
      @session.register_model(key) if key != "unchanged"
      return if !@accept || !@active
      if key == "unchanged"
        @report = "No safe reduction at this target"
      elsif available?(key)
        @candidate = key
        @report = "[result[1]] to [result[2]] triangles"
        @session.notify("Apply to update this chart")
      else
        @report = "This mesh is already in use"
    rescue error
      @job = nil
      @report = "Check for a static triangle mesh" if @accept
      << error

  -> act(action)
    return false if !@active
    case action
    when "lod_generate"
      generate()
    when "lod_target"
      targets = [12,25,50,75]
      @percent = targets[(targets.index(@percent)+1)%targets.size] if @job == nil
    when "lod_prev","lod_next"
      cycle(action == "lod_next" ? 1 : -1)
    when "lod_down","lod_up","lod_less","lod_more"
      delta = {"lod_down": -8,"lod_up": 8,"lod_less": -1,"lod_more": 1}
      @pixels = [[@pixels+delta[action],1].max,4096].min
    when "lod_apply","lod_remove"
      return false if @job != nil && @accept
      return apply(action == "lod_remove")
    else
      select(action.slice(7,1).to_i) if action.starts_with?("lod_row")
    false

  -> apply(remove)
    return false if remove && @index >= @rows.size
    if !remove && @candidate == nil
      @session.notify("Drop an alternate mesh")
      return false
    rows = []
    added = remove
    @rows.each_with_index ->(row,i)
      if i != @index
        if !remove && row[0] == @pixels
          @session.notify("Size already in use")
          return false
        if !added && row[0] < @pixels
          rows.push([@pixels,@candidate])
          added = true
        rows.push(row)
    rows.push([@pixels,@candidate]) if !added
    return false if rows == @rows
    begin
      @session.assign_detail(@source,rows)
    rescue error
      @session.notify("Check static files and limits")
      << error
      return false
    @rows = rows
    index = 0
    if !remove
      @rows.each_with_index ->(row,i) index = i if row[0] == @pixels
    select(index)
    @session.notify(remove ? "Detail removed" : "Detail applied to this chart")
    true

  -> label(key,limit)
    name = @session.model_name(key)
    name.size > limit ? name.slice(0,limit-3)+"..." : name

  -> inside?
    @active && @ui.inside(@ui.w-351,74,329,512)

  -> draw(pixels,enabled)
    x = @ui.w-351
    counts = @scenery.detail_counts(@source)
    @ui.panel(x,74,329,512)
    @ui.cap(x+18,92,"MODEL DETAIL",@gold)
    @hud.button(x+259,84,52,30,"X","lod_panel")
    @ui.text(x+18,126,label(@source,17),18,@white,1)
    @ui.text(x+218,127,"Full   [counts[0]]",16,@aqua,1)
    @ui.text(x+18,154,"Brush   [pixels] px",16,@aqua)
    @hud.button(x+154,147,157,30,enabled ? "Automatic    F4" : "Full mesh    F4","detail",enabled,16)
    @ui.cap(x+18,192,"BELOW      /      ALTERNATE",@gold)
    @ui.cap(x+245,192,"IN USE",@gold)
    @rows.each_with_index ->(row,i)
      @hud.button(x+18,211+24*i,217,22,"[row[0]] px   /   "+label(row[1],14),"lod_row[i]",i == @index,15)
      @ui.text(x+252,215+24*i,"[counts[i+1]]",16,@aqua,1)
    if @rows.size < 7
      @hud.button(x+18,211+24*@rows.size,293,22,"+   Add level","lod_row[@rows.size]",@index == @rows.size,15)
      if @rows.size < 5
        memory = @scenery.model_storage(@source)
        if memory.saved > 0
          @ui.text(x+18,335,"GPU maps    [memory.storage]    /    [memory.count] unique",16,@white)
          @ui.text(x+18,357,"Sharing saves [memory.savings]",16,@aqua)
        else
          @ui.text(x+18,335,"Drop a static OBJ, glTF or GLB.",16,@white)
          @ui.text(x+18,357,"Use the same origin and scale.",16,@aqua)
    @hud.button(x+18,384,117,31,"Keep   [@percent]%","lod_target",false,16)
    @hud.button(x+142,384,169,31,@job == nil ? "Generate mesh" : "Generating...","lod_generate",false,16)
    hint = @report
    if hint == ""
      full = @scenery.assets[@source]
      alt = @candidate == nil ? nil : @scenery.assets[@candidate]
      hint = "Target triangles from the full model"
      if full != nil && full.triangles > 0
        hint = "[full.triangles] triangles in the full model"
        hint = "[full.triangles] to [alt.triangles] triangles" if alt != nil && alt.triangles > 0
    @ui.text(x+18,420,hint,15,@aqua)
    @hud.button(x+18,445,36,32,"<","lod_prev")
    @ui.text(x+63,453,@candidate == nil ? "Drop a mesh" : label(@candidate,19),16,@white,1)
    @hud.button(x+275,445,36,32,">","lod_next")
    @hud.button(x+18,485,43,31,"-8","lod_down",false,16)
    @hud.button(x+66,485,43,31,"-1","lod_less",false,16)
    @ui.text(x+133,493,"[@pixels] px",16,@aqua,1)
    @hud.button(x+220,485,43,31,"+1","lod_more",false,16)
    @hud.button(x+268,485,43,31,"+8","lod_up",false,16)
    @hud.button(x+18,529,140,37,"Apply","lod_apply",true)
    @hud.button(x+170,529,141,37,"Remove","lod_remove") if @index < @rows.size

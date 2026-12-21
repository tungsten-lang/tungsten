use district
GC.enable

# Keep the same cells, placement values and disk operations as a real
# transform and recovery. Time the three parts without drawing a frame.
raise "Window" if !ccall("w_tu_open","History",1440,900,true)
begin
  [false,true].each ->(dense)
    root = "build/history-"+Random.uuid.to_s
    app = district(dense,root)
    level = app.session.level
    e = app.session.editor
    i = level.grid.index(38,44)
    level.props[i] = Tidelight:Prop.new("mill") if level.props[i] == nil
    e.use_tool("select")
    e.target(i)
    File.mkdir_p(root)
    path = root+"/recovery.isle"
    previous = level.encode
    110.times ->(n)
      start = ccall("w_tu_time")
      e.transform(1,0,0,0,0)
      history = ccall("w_tu_time")
      text = e.unsaved_chart
      encoded = ccall("w_tu_time")
      File.atomic_write(path,text)
      written = ccall("w_tu_time")
      raise "Undo snapshot" if e.past.last != previous || e.past.size != [n+1,100].min
      raise "Recovery snapshot" if File.read(path) != text
      raise "Round trip" if n%20 == 0 && Tidelight:Island.load_text(text).encode != text
      previous = text
      << "History [level.props.size] [n] [(history-start)*1000] [(encoded-history)*1000] [(written-encoded)*1000] [(written-start)*1000]" if n >= 10
    app.coast.scene.close
ensure
  ccall("w_tu_close")

use voyage
in Tidelight

# A winning route is only evidence for the exact starting chart. Replay each
# order through the simulation before accepting a local or shared solution.
+ Replay
  ro :voyage, :title, :length, :cursor
  rw :running

  -> .win(path,text,prior = nil)
    return nil if !File.file?(path) || File.symlink?(path)
    begin
      result = Voyage.load(path)
      if prior != nil && result.chart == prior && !result.custom
        result = result.rescore(text)
      return result if result.status == "won" && result.chart == text
    rescue error
      return nil
    nil

  -> new(win,@title)
    @orders = win.log
    @length = @orders.size
    raise "A replay needs a winning route" if win.status != "won" || @length == 0
    @voyage = win.restart
    @cursor = 0
    @running = true

  -> position(width)
    width * @cursor / @length

  -> target(offset,width)
    return 0 if offset <= 0
    return @length if offset >= width
    (offset * @length + width / 2) / width

  -> seek(index)
    index = 0 if index < 0
    index = @length if index > @length
    if index < @cursor
      @voyage = @voyage.restart
      @cursor = 0
    while @cursor < index
      raise "Invalid replay" if !@voyage.command(@orders[@cursor])
      @cursor += 1
    @running = false if @cursor == @length

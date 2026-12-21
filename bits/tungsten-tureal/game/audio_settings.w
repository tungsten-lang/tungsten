in Tidelight

+ AudioSettings
  ro :levels, :muted, :error

  -> new(storage)
    @path = storage + "/audio.cfg"
    @error = ""
    reset()
    begin
      if File.file?(@path)
        raise "Unexpected file size" if File.size(@path) > 128
        fields = File.read(@path).strip.split(" ")
        raise "Invalid settings" if fields.size != 7 || fields[0] != "MIX1" || !["0","1"].include?(fields[1])
        values = []
        5.times ->(i)
          word = fields[i+2]
          n = word.to_i
          raise "Invalid volume" if n.to_s != word || n < 0 || n > 100
          values.push(n)
        @muted = fields[1] == "1"
        @levels = values
    rescue error
      @error = "Using default levels"
      << error

  -> reset
    @muted = false
    @levels = [90,82,72,88,70]

  -> adjust(row,amount)
    raise "Invalid mixer row" if row < 0 || row >= @levels.size
    @levels[row] = [[@levels[row]+amount,0].max,100].min

  -> toggle
    @muted = !@muted

  -> save
    begin
      File.mkdir_p(File.dirname(@path))
      flag = @muted ? "1" : "0"
      File.atomic_write(@path,"MIX1 " + flag + " " + @levels.join(" ") + "\n")
      @error = ""
    rescue error
      @error = "Could not save audio settings"
      << error

  -> apply(mix,background)
    mix.gain("master",@muted ? ~0.0 : @levels[0] / ~100.0)
    mix.gain("music",@levels[1] / ~100.0 * (background ? ~0.52 : ~1.0))
    mix.gain("sea",@levels[2] / ~100.0 * (background ? ~0.53 : ~1.0))
    mix.gain("effects",@levels[3] / ~100.0 * (background ? ~0.4 : ~1.0))
    mix.gain("ui",@levels[4] / ~100.0)

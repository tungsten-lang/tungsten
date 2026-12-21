in Tidelight

# Local to the player. No graphics preferences travel in a chart or replay.
+ GraphicsSettings
  ro :error, :shadow, :enhanced, :reflections, :contact, :bloom, :local, :indirect
  ro :bounces, :temporal, :skylight, :percent, :soft_sun, :soft_lamps
  ro :mirror_divisor

  -> new(@storage = nil)
    @error = ""
    reset()
    return if @storage == nil
    @path = @storage+"/graphics.cfg"
    begin
      if File.file?(@path)
        raise "Unexpected graphics settings size" if File.size(@path) > 128
        words = File.read(@path).strip.split(" ")
        legacy = words.size == 6 && words[0] == "VIDEO1"
        second = words.size == 7 && words[0] == "VIDEO2"
        third = words.size == 8 && words[0] == "VIDEO3"
        mirror = words.size == 15 && words[0] == "VIDEO10"
        fast = mirror || (words.size == 14 && words[0] == "VIDEO9")
        lamps = fast || (words.size == 14 && words[0] == "VIDEO8")
        sunlight = lamps || (words.size == 13 && words[0] == "VIDEO7")
        scaled = sunlight || (words.size == 12 && words[0] == "VIDEO6")
        sky = scaled || (words.size == 11 && words[0] == "VIDEO5")
        current = sky || (words.size == 10 && words[0] == "VIDEO4")
        raise "Invalid graphics preferences" if !legacy && !second && !third && !current
        4.times ->(i)
          raise "Invalid graphics toggle" if !["0","1"].include?(words[i+1])
        raise "Invalid shadow map" if !["512","1024","2048","4096"].include?(words[5])
        raise "Invalid local shadows" if !legacy && !["0","64","128","256"].include?(words[6])
        raise "Invalid indirect light" if (third || current) && !["0","1"].include?(words[7])
        if current
          raise "Invalid bounce count" if !["1","2","3","4"].include?(words[8])
          raise "Invalid temporal AA" if !["0","1"].include?(words[9])
          raise "Invalid skylight" if sky && !["0","1"].include?(words[10])
          raise "Invalid render scale" if scaled && !["0","50","67","75","83","100"].include?(words[11]) && !(fast && words[11] == "-1")
          raise "Invalid sun filter" if sunlight && !["0","1"].include?(words[12])
          raise "Invalid lamp filter" if lamps && !["0","1"].include?(words[13])
          raise "Invalid reflection size" if mirror && !["1","2","4"].include?(words[14])
          @mirror_divisor = words[14].to_i if mirror
          @soft_lamps = lamps && words[13] == "1"
          @soft_sun = sunlight && words[12] == "1"
          @percent = words[11].to_i if scaled
          @skylight = sky && words[10] == "1"
          @bounces = words[8].to_i
          @temporal = words[9] == "1"
        @enhanced = words[1] == "1"
        @reflections = words[2] == "1"
        @contact = words[3] == "1"
        @bloom = words[4] == "1"
        @shadow = words[5].to_i
        @local = words[6].to_i if !legacy
        @indirect = words[7] == "1" if third || current
    rescue error
      @error = "Using default graphics settings"
      << error

  -> reset
    @enhanced = true
    @reflections = true
    @mirror_divisor = 2
    @contact = true
    @bloom = true
    @shadow = 2048
    @local = 128
    @indirect = true
    @bounces = 1
    @temporal = false
    @skylight = false
    @percent = 100
    @soft_sun = false
    @soft_lamps = false

  -> change(row,direction = 1)
    case row
    when 0
      @enhanced = !@enhanced
    when 1
      @reflections = !@reflections
    when 2
      @contact = !@contact
    when 3
      @bloom = !@bloom
    when 4
      if direction > 0
        @shadow = @shadow == 4096 ? 512 : @shadow*2
      else
        @shadow = @shadow == 512 ? 4096 : @shadow / 2
    when 5
      sizes = [0,64,128,256]
      @local = sizes[(sizes.index(@local)+direction+4)%4]
    when 6
      @indirect = !@indirect
    when 7
      @bounces = 1+(@bounces+3+direction)%4
    when 8
      @temporal = !@temporal
    when 9
      @skylight = !@skylight
    when 10
      choices = [0,-1,50,67,75,83,100]
      @percent = choices[(choices.index(@percent)+direction+choices.size)%choices.size]
    when 11
      @soft_sun = !@soft_sun
    when 12
      @soft_lamps = !@soft_lamps
    when 13
      sizes = [4,2,1]
      @mirror_divisor = sizes[(sizes.index(@mirror_divisor)+direction+3)%3]
    else
      raise "Unknown graphics setting"

  -> save
    return if @storage == nil
    begin
      File.mkdir_p(@storage)
      bits = []
      [@enhanced,@reflections,@contact,@bloom].each ->(v) bits.push(v ? "1" : "0")
      version = @percent == -1 ? "VIDEO9 " : "VIDEO8 "
      version = "VIDEO10 " if @mirror_divisor != 2
      line = version+bits.join(" ")+" [@shadow] [@local] [@indirect ? 1 : 0] [@bounces] [@temporal ? 1 : 0] [@skylight ? 1 : 0] [@percent] [@soft_sun ? 1 : 0] [@soft_lamps ? 1 : 0]"
      line += " [@mirror_divisor]" if @mirror_divisor != 2
      File.atomic_write(@path,line+"\n")
      @error = ""
    rescue error
      @error = "Could not save graphics settings"
      << error

use ../lib/library
in Tidelight

+ Surface
  ro :key, :tile, :strength, :projection, :signature
  ro :mode, :amount, :two_sided

  -> new(@key, @tile = 100, @strength = 100, @projection = "uv", @mode = "mask", @amount = 20, @two_sided = false)
    raise "Invalid material ID" if !Tureal:Library.portable?(@key,true)
    raise "Invalid material scale" if @tile < 25 || @tile > 800
    raise "Invalid material strength" if @strength < 0 || @strength > 100
    raise "Invalid projection" if !["uv","box"].include?(@projection)
    raise "Invalid alpha mode" if !["opaque","mask","blend"].include?(@mode)
    raise "Invalid alpha setting" if @amount < 0 || @amount > 100 || (@mode == "opaque" && @amount != 100)
    @options = "[@tile] [@strength] [@projection]"
    if extended?()
      sides = @two_sided ? 2 : 1
      @options += " [@mode] [@amount] [sides]"
    @signature = "[@key] [@options]"

  -> extended?
    @mode != "mask" || @amount != 20 || @two_sided

  -> encode(ids)
    "[ids[@key]] [@options]"

  -> .decode(words,keys)
    [0,1,2].each ->(j)
      raise "Invalid surface number" if words[j].to_i.to_s != words[j]
    index = words[0].to_i
    raise "Missing material ID" if index < 0 || index >= keys.size
    if words.size == 7
      raise "Invalid alpha amount" if words[5].to_i.to_s != words[5]
      raise "Invalid material sides" if !["1","2"].include?(words[6])
      return Surface.new(keys[index],words[1].to_i,words[2].to_i,words[3],words[4],words[5].to_i,words[6] == "2")
    Surface.new(keys[index],words[1].to_i,words[2].to_i,words[3])

  -> adjust(tile, strength, toggle)
    scale = [[@tile + tile,25].max,800].min
    blend = [[@strength + strength,0].max,100].min
    mode = @projection
    mode = @projection == "box" ? "uv" : "box" if toggle
    Surface.new(@key,scale,blend,mode,@mode,@amount,@two_sided)

  -> coverage(mode,delta,toggle)
    value = @amount
    if mode != @mode
      value = mode == "blend" ? 60 : (mode == "mask" ? 50 : 100)
    value = [[value+delta,0].max,100].min if mode != "opaque"
    Surface.new(@key,@tile,@strength,@projection,mode,value,toggle ? !@two_sided : @two_sided)

# Immutable so history, live placement and the clipboard can share a value.
# Units are hundredths of a tile. Rotation counts clockwise 15 degree steps
# viewed from above. The origin is the bottom center of the object's bounds.
+ Prop
  ro :key, :turn, :size, :dx, :dz, :lift, :surface, :batch, :clip, :hold

  -> .builtins
    ["mill","jetty","camp","buoy","cutter","pennant"]

  -> .valid_key?(key)
    Prop.builtins.include?(key) || Tureal:Library.portable?(key)

  -> new(@key, @turn = 0, @size = 100, @dx = 0, @dz = 0, @lift = 0, @surface = nil, @clip = 0, @hold = -1)
    raise "Unknown model ID" if !Prop.valid_key?(@key)
    raise "Invalid object turn" if @turn < 0 || @turn >= 24
    raise "Invalid object size" if @size < 25 || @size > 200
    raise "Invalid object position" if @dx.abs > 45 || @dz.abs > 45 || @lift < -50 || @lift > 100
    @batch = @surface == nil ? @key : @key + " " + @surface.signature
    if playback?()
      raise "Animation requires glTF" if ![".glb",".gltf"].include?(File.extname(@key))
      raise "Invalid animation" if @clip < 0 || @clip > 2147483647 || @hold < -1 || @hold > 2147483647
      @batch += " A [@clip] [@hold]"

  -> playback?
    @clip != 0 || @hold != -1

  -> same_placement?(other)
    @batch == other.batch && @turn == other.turn && @size == other.size && @dx == other.dx && @dz == other.dz && @lift == other.lift

  -> with_animation(clip,hold)
    Prop.new(@key,@turn,@size,@dx,@dz,@lift,@surface,clip,hold)

  -> encode
    "[@key] [@turn] [@size] [@dx] [@dz] [@lift]"

  -> rotate
    Prop.new(@key,(@turn+6)%24,@size,-@dz,@dx,@lift,@surface,@clip,@hold)

  -> with_surface(surface)
    Prop.new(@key,@turn,@size,@dx,@dz,@lift,surface,@clip,@hold)

  -> adjust(turn, size, dx, dz, lift)
    Prop.new(@key,(@turn+turn+24)%24,clamp(@size+size,25,200),clamp(@dx+dx,-45,45),clamp(@dz+dz,-45,45),clamp(@lift+lift,-50,100),@surface,@clip,@hold)

  -> clamp(n, bottom, top)
    return bottom if n < bottom
    return top if n > top
    n

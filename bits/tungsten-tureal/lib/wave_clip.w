in Tureal

# The editor stores short, directly playable PCM loops. Validate the exact
# bytes to be published before the renderer or mixer can use the asset.
+ WaveClip
  ro :rate, :channels, :offset, :frames, :bytes

  -> .limit
    4194304

  -> new(@bytes)
    raise "WAV exceeds 4 MiB" if @bytes.size > WaveClip.limit
    # File.read_bytes may supply a binary string or a packed array.
    @bytes = @bytes.bytes() if type(@bytes) == "String"
    if @bytes.size < 44 || word(0) != 0x46464952 || word(8) != 0x45564157 || word(4)+8 != @bytes.size
      raise "Expected RIFF WAVE"
    @offset = nil
    @channels = nil
    i = 12
    while i < @bytes.size
      raise "Incomplete WAV chunk" if i+8 > @bytes.size
      id = word(i)
      size = word(i+4)
      i += 8
      raise "Truncated WAV" if size+size%2 > @bytes.size-i
      if id == 0x20746d66
        raise "Expected PCM16 WAV" if @channels != nil || size < 16 || half(i) != 1 || half(i+14) != 16
        @channels = half(i+2)
        @rate = word(i+4)
        raise "Expected mono or stereo" if @channels < 1 || @channels > 2
        raise "WAV needs 8-96 kHz" if @rate < 8000 || @rate > 96000
        raise "Invalid WAV stride" if half(i+12) != @channels*2 || word(i+8) != @rate*@channels*2
      elsif id == 0x61746164
        raise "Invalid WAV data" if @offset != nil || @channels == nil || size == 0 || size%(@channels*2) != 0
        @offset = i
        @frames = size / (@channels*2)
        raise "WAV exceeds 30 seconds" if @frames > @rate*30
      i += size+size%2
    raise "Missing WAV data" if @offset == nil

  -> half(i)
    @bytes[i]+256*@bytes[i+1]

  -> word(i)
    half(i)+65536*half(i+2)

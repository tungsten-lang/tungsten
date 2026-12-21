use pcm
in Tureal

+ Audio
  -> .connect(quiet = false)
    ccall("w_tu_audio_open",quiet)

  -> .signal_frames
    ccall("w_tu_audio_signal")

  -> .needed
    ccall("w_tu_audio_need")

  -> .push(pcm)
    raise "Audio queue rejected PCM" if !ccall("w_tu_audio_push",pcm)

  -> .underrun_frames
    ccall("w_tu_audio_starved")

  -> .played_frames
    ccall("w_tu_audio_played")

  -> .close
    ccall("w_tu_audio_close")

# Stream stereo PCM16 to disk. Only the current block and header are
# resident, even when the recorder follows a long replay.
+ WaveWriter
  ro :frames

  -> new(path)
    @file = File.open(path,"wb")
    @frames = 0
    header()

  -> put(n)
    b = u8[4]
    4.times ->(i) b[i] = (n >> (8*i)) & 255
    @file.write(b)

  -> header
    @file.write("RIFF")
    put(36+@frames*4)
    @file.write("WAVEfmt ")
    put(16)
    put(0x00020001)
    put(48000)
    put(192000)
    put(0x00100004)
    @file.write("data")
    put(@frames*4)

  -> push(pcm)
    n = pcm.size
    raise "Expected stereo samples" if n%2 != 0
    raise "WAV length exceeded" if @frames+n / 2 > 1073741814
    b = u8[n*2]
    tu_encode_s16(pcm,b,n)
    raise "Cannot write PCM" if @file.write(b) != n*2
    @frames += n / 2

  -> close
    return if @file == nil
    begin
      @file.seek(0)
      header()
    ensure
      @file.close
      @file = nil

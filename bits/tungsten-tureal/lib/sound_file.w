# Optional asset decoders. Pure synthesizers need only the mixer.
use pcm
use core/codec/container/demux_ogg
use core/codec/container/demux_aiff
use core/codec/audio/pcm
use core/codec/audio/mp3
use core/codec/audio/flac
use core/codec/audio/opus
use core/codec/audio/vorbis

in Tureal

+ SoundFile
  -> .read(path)
    bytes = File.read_bytes(path)
    kind = demux_sniff(bytes)
    raise "Unknown sound format" if ![:wav,:aiff,:mp3,:flac,:ogg].include?(kind)
    d = demux_new(kind)
    d.append(bytes)
    d.parse
    d.finish
    raise d.error if d.error != nil
    raise "Expected one audio track" if d.tracks.size != 1 || d.tracks.first.kind != :audio
    track = d.tracks.first
    decoder = Codec.audio(track.cfg)
    blocks = []
    d.take.each ->(pair)
      if pair[0] == track.id
        block = decoder.decode(pair[1])
        blocks.push(block) if block != nil
    tail = decoder.flush
    blocks.push(tail) if tail != nil
    raise "Empty audio" if blocks.size == 0
    channels = blocks.first.channels
    rate = blocks.first.sample_rate
    raise "Expected a mono or stereo sound" if channels < 1 || channels > 2
    n = 0
    blocks.each ->(b)
      raise "Format change within clip" if b.channels != channels || b.sample_rate != rate
      n += b.frames*channels
    samples = f64[n]
    offset = 0
    blocks.each ->(b)
      offset = tu_audio_copy(b.samples,samples,offset,b.frames*channels)
    Sound.new(samples,channels,rate)

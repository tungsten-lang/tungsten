# Use the native Tungsten AV package worker for mastering checks and exports.
require "json"
Dir.chdir(__dir__)

def av(command, name, request)
  path = "work/#{name}.json"
  report = "capture/#{name}.json"
  File.write(path, JSON.generate(request))
  unless system("work/av-media", command, path, out: report)
    abort "#{command} failed on #{name}\n#{File.read(report)}"
  end
  puts File.read(report)
end

def sting
  # Fade the last half second of the 24-bit stereo mix under the outgoing logo.
  data = File.binread("out/Temper.wav")
  raise "expected 24-bit stereo, 48 kHz" unless data[22, 6].unpack("vV") == [2, 48_000] && data[34, 2].unpack1("v") == 24
  offset = data.index("data") + 8
  bytes = 8 * 48_000 * 6
  data = data[0, offset + bytes]
  data[4, 4] = [data.bytesize - 8].pack("V")
  data[offset - 4, 4] = [bytes].pack("V")
  24_000.times do |i|
    gain = 0.5 - 0.5 * Math.cos(i * Math::PI / 24_000)
    2.times do |c|
      pos = data.size - 6 * (i + 1) + 3 * c
      val = (data[pos, 3] + "\0").unpack1("V")
      val -= 1 << 24 if val >= 1 << 23
      data[pos, 3] = [(val * gain).round].pack("V")[0, 3]
    end
  end
  File.binwrite("work/sting.wav", data)
  File.expand_path("work/sting.wav")
end

main = File.expand_path("out/Tungsten.mp4")
spec = {width: 1920, height: 1080, rate: [60, 1], tc_start: nil, codec: "hevc10", frames: 7200}
av("verify", "full-check", source: main, options: spec)
intro = File.expand_path("out/Tungsten-intro.mp4")
spec = spec.merge(codec: "h264", frames: 480)
av("transcode", "intro", source: main, destination: intro,
   options: spec.merge(bitrate: 14_000_000, audio: "aac", audio_src: sting, audio_kbps: 192))
av("verify", "intro-check", source: intro, options: spec)

chapters = {
  0 => "The filament", 8 => "Equations and units", 20 => "Two opinions", 28 => "Tungsten and Blood",
  40 => "BigInt", 46 => "41 million digits", 54 => "Satori", 62 => "UnstableMaths",
  68 => "MetaFlip", 74 => "Hammer and Forge", 82 => "Three Unix tools", 88 => "GPU simulations",
  104 => "Arranger and Tungsten AV", 112 => "Tungsten"
}.map { |second, title| [title, second * 60] }
share = File.expand_path("out/Tungsten-share.mp4")
spec = spec.merge(width: 1280, height: 720, frames: 7200, chapters: chapters)
# Master each AAC track from PCM. TODO: investigate lost trailing samples
# in Transcode's compressed AAC passthrough (capture/aac-copy-diagnostic.json).
av("transcode", "share", source: main, destination: share,
   options: spec.merge(bitrate: 4_500_000, audio: "aac", audio_kbps: 192,
                       audio_src: File.expand_path("out/Temper.wav"), gop_seconds: 1))
av("verify", "share-check", source: share, options: spec)

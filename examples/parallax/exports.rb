# Author the 30 fps H.264 editions through the native Tungsten AV worker.
require "json"
require "digest"
Dir.chdir(__dir__)
def invoke(op, id, input, recipe, output = nil)
  cfg = {source: input, options: recipe, destination: output}
  path = ".build/#{id}.json"
  log = "research/#{id}.json"
  File.write(path, JSON.generate(cfg))
  ok = system(".build/av", op, path, out: log)
  abort File.read(log) unless ok
  data = JSON.parse(File.read(log))
  if op == "verify"
    abort data.to_s unless data.fetch("ok") && data["checks"].all? { |row| row.fetch("ok") }
    puts "#{id} passed #{data["checks"].length} checks"
  else
    raise "frame count mismatch" unless data.values_at("frames", "dropped", "duplicated") == [recipe.fetch(:frames), 0, 0]
    puts "#{id} wrote #{data["file_bytes"]} bytes"
  end
  $stdout.flush
end

chapter_list = {
    0 => "How far?", 10 => "Light in a second", 15 => "An exact second", 20 => "Satori",
   25 => "UnstableMaths", 30 => "MetaFlip", 35 => "Atomic number 74",
   45 => "The Blood trials", 50 => "BigInt", 55 => "Two opinions",
   63 => "Hammer and Forge", 70 => "Three Unix ports", 75 => "Escape Velocity",
   85 => "Tungsten AV", 90 => "The compiler"
}.map { |s,name| [name, s == 63 ? 1900 : s * 30] }
master = File.expand_path("release/Parallax.mp4")
format = {width: 1920, height: 1080, rate: [30, 1], frames: 3000, codec: "hevc10", tc_start: nil}
invoke("verify", "negative", master, format)
invoke("verify", "quench-qc", File.expand_path("release/Quench.mp4"), format.merge(frames: 350, codec: "h264"))

[
  ["Intro", 300, "sting", 11_000_000, []],
  ["Trailer", 3000, "final", 9_000_000, chapter_list]
].each do |name, n, wav, rate, index|
  destination = File.expand_path("release/#{name}.mp4")
  desc = format.merge(frames: n, codec: "h264", chapters: index)
  recipe = desc.merge(audio: "aac", audio_src: File.expand_path(".build/#{wav}.wav"),
                      audio_kbps: 256, bitrate: rate, gop: 30, faststart: true)
  invoke("transcode", name.downcase, master, recipe, destination)
  invoke("verify", "#{name.downcase}-qc", destination, desc)
end
files = %w[release/Intro.mp4 release/Parallax.mp4 release/Quench.mp4 release/Trailer.mp4 music/out/escape.wav
           release/Boiling-Sound.wav release/Quench-Sound.wav release/Real-Time.wav release/Return-Sound.wav]
File.write("research/checksums.txt",files.map { |f| "#{Digest::SHA256.file(f).hexdigest}  #{f}\n" }.join)

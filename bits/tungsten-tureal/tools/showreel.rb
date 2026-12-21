#!/usr/bin/env ruby
# Join native recordings without cropping gameplay or changing time.
require "json"
require "tmpdir"

Dir.chdir(File.expand_path("..", __dir__))
orrery = ARGV.first == "--orrery"
rift = orrery || ARGV.first == "--rift"
showcase = rift || ARGV.first == "--showcase"
extended = showcase || ARGV.first == "--extended"
ARGV.shift if extended
clips = [
  [ARGV.shift || "build/Meridian.mp4", 30, :hall],
  [ARGV.shift || "build/Tidelight.mp4", 40, :bay]
]
cuts = {
  0 => "Meridian / Solar observatory",
  18_000 => "Meridian / Dusk and reflections",
  30_000 => "Tidelight / Lantern Bay",
  36_600 => "Exploration",
  41_500 => "Terrain editor",
  46_500 => "Lighthouse at dusk",
  53_000 => "Night Market",
  57_900 => "Trade and harvest",
  61_667 => "Light editor",
  65_500 => "Night harbor"
}
if extended
  clips << [ARGV.shift || "build/Gallery.mp4", 12, :hall]
  clips << [ARGV.shift || "build/Edits.mp4", 18, :bay]
  cuts.merge!(
    70_000 => "Porcelain / Diffuse light",
    82_000 => "Night Market / Lighting updates",
    87_500 => "Windmill placement and movement",
    92_500 => "Grove, pond and undo"
  )
end
if showcase
  clips.unshift([ARGV.shift || "build/Silver.mp4", 15, :hall])
  cuts = {
    0 => "Silver / Room reflections",
    3_000 => "Silver / Sky only",
    5_000 => "Silver / Polished",
    7_000 => "Silver / Satin",
    9_000 => "Silver / Moving light"
  }.merge(cuts.transform_keys { |ms| ms + 15_000 })
end
default = showcase ? "Tureal-showcase" : (extended ? "Tureal-extended" : "Tureal")
if rift
  default = "Tureal-rift"
  clips.unshift([ARGV.shift || "build/Rift.mp4", 30, :hall])
  cuts = {
    0 => "Rift / Alpenglow",
    4_000 => "Rift / Mesh pages",
    7_000 => "Rift / Valley light",
    11_000 => "Rift / Spatial AA",
    15_000 => "Rift / Temporal AA",
    19_000 => "Gallery / Direct light",
    22_000 => "Gallery / One bounce",
    25_000 => "Gallery / Four bounces"
  }.merge(cuts.transform_keys { |ms| ms + 30_000 })
end
if orrery
  default = "Tureal-orrery"
  clips.unshift([ARGV.shift || "build/Orrery.mp4", 30, :hall])
  cuts = {
    0 => "Eclipse / Individual and grouped mesh draws",
    4_000 => "Orrery / Root mesh",
    6_500 => "Orrery / Cluster boundaries",
    9_000 => "Orrery / Streamed mesh",
    11_500 => "Eclipse / Changing daylight",
    14_500 => "Eclipse / Shutter closed",
    17_500 => "Eclipse / Shutter open",
    20_500 => "Eclipse / Motion vectors",
    23_000 => "Eclipse / Transparency mask",
    25_000 => "Eclipse / Previous and reconstructed temporal AA"
  }.merge(cuts.transform_keys { |ms| ms + 30_000 })
end
output = ARGV.shift || "build/#{default}.mp4"
abort "Too many paths" unless ARGV.empty?
seconds = clips.sum { |_, duration, _| duration }
Dir.mktmpdir("reel-", "build") do |dir|
  metadata = File.join(dir, "chapters.txt")
  movie = File.join(dir, "reel.mp4")
  File.open(metadata, "w") do |io|
    io.puts ";FFMETADATA1", "title=Tureal / Meridian and Tidelight"
    (cuts.keys + [seconds * 1000]).each_cons(2) do |start, stop|
      io.puts "[CHAPTER]", "TIMEBASE=1/1000", "START=#{start}", "END=#{stop}", "title=#{cuts.fetch(start)}"
    end
  end
  # Match the perceived levels of the two scores and trim AAC padding.
  inputs = clips.flat_map { |path, _, _| ["-i", path] }
  filters = []
  pairs = clips.each_with_index.map do |(_, duration, scene), i|
    fit = scene == :bay ? "scale=1728:1080:flags=lanczos,pad=1920:1080:96:0:0x051620," : ""
    gain = scene == :bay ? 3 : -4
    filters << "[#{i}:v]#{fit}setsar=1,setpts=PTS-STARTPTS[v#{i}]"
    filters << "[#{i}:a]atrim=end_sample=#{duration * 48_000},volume=#{gain}dB,asetpts=PTS-STARTPTS[a#{i}]"
    "[v#{i}][a#{i}]"
  end
  filters << "#{pairs.join}concat=n=#{clips.size}:v=1:a=1[video][sound]"
  system("ffmpeg", "-v", "error", "-xerror", *inputs, "-i", metadata,
    "-filter_complex", filters.join(";"), "-map", "[video]", "-map", "[sound]", "-map_metadata", clips.size.to_s,
    "-map_chapters", clips.size.to_s, "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", "-threads", "6",
    "-preset", "fast", "-c:a", "aac", "-b:a", "256k", "-movflags", "+faststart", movie, exception: true)
  system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-f", "null", "-", exception: true)
  data = JSON.parse(IO.popen(["ffprobe", "-v", "error", "-show_chapters", "-show_streams",
    "-of", "json", movie], &:read))
  video, audio = data.fetch("streams")
  abort "Missing frames" unless video["nb_frames"].to_i == seconds * 30 && video["duration"].to_f == seconds
  abort "Audio duration" unless audio["duration"].to_f == seconds && audio["channels"] == 2
  chapters = data.fetch("chapters").map { |c| [(c.fetch("start_time").to_f * 1000).round, c.dig("tags", "title")] }
  abort "Missing chapters" unless chapters == cuts.to_a
  File.rename(movie, output)
  puts "Verified #{seconds * 30} frames, #{seconds} seconds of stereo audio and #{cuts.size} chapters in #{output}"
end

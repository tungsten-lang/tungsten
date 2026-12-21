#!/usr/bin/env ruby
require "cgi"
require_relative "study"
require_relative "backdrop"

abort "Pass the backdrop log prefix and tour log" unless ARGV.size == 2
prefix, tour = ARGV
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Breakers-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
raw = ["Breakers / Tureal #{version}", machine, "Saltglass at 1440 x 900, times in ms",
       "Each row contains test frame side metrics calls submitted solid_triangles shadow_faces moving",
       "stages / lamps / sun / swell metrics = camera mirror setup_and_depth remaining",
       "bench / present metrics = wall thread submit wait (window wait is -1)",
       "pixels metric = samples passing depth",
       "Sea side 0 water first, 1 water last. Lamps and Sun side 0 fixed, 1 soft, water first.",
       "Swell side 0 original, 1 Squall, water last."]
def samples(pairs)
  all, visible = pairs.transpose.map { |rows| rows.sum { |row| row[2].to_i } }
  [all, visible, format("%.1f%%", 100.0*(all-visible)/all)]
end

stages, offscreen, window = %w[stages bench present].map do |mode|
  [1,2].flat_map { |run| pairs(prefix, "#{mode}-#{run}", raw) }
end
pixels = pairs(prefix, "pixels", raw)
all, visible, share = samples(pixels)
abort "Coverage" unless all == 120*1440*900 && visible.between?(1,all-1) &&
  raw.include?("PASS Sun, mirror, HDR, motion and final color. #{all-visible} water samples rejected")
effects = %w[Lamps Sun Swell].map { |tag| clocks(tag, pairs(prefix, tag.downcase, raw, tag)) }
record = File.readlines(tour, chomp: true).grep(/^(Frame |PASS )/)
frames = record.grep(/^Frame /)
abort "Incomplete film" unless frames.size == 12 && record.grep(/^PASS Breakers/).size == 2
proof = File.read("tests/breakers.route").split.map { |s| Integer(s) }
abort "Incomplete crossing" unless proof.size == 24 && proof.count(-1) == 5
File.write("#{out}-benchmark.txt", raw.join("\n")+"\n")
File.write("#{out}-frames.txt", record.join("\n")+"\n")

coverage = pixels.each_slice(24).map do |clip|
  total, seen, percent = samples(clip)
  [clip.first.first[0].to_i, total-seen, seen, percent]
end
coverage << ["All", all-visible, visible, share]
camera = %w[Camera Mirror Setup Finish].each_with_index.map { |name,i| clocks(name, stages, 2+i) }
wins = stages.count { |a,b| b[2] < a[2] }
timings = [["Offscreen",offscreen],["Window",window]].flat_map do |name, pairs|
  [clocks("#{name} p50", pairs), clocks("#{name} p95", pairs, 2, 0.95),
   clocks("Thread p50", pairs, 3)]
end
rounds = [["Camera",stages],["Offscreen",offscreen],["Window",window]].flat_map do |name, pairs|
  pairs.each_slice(120).with_index.map { |round,i| clocks("#{name} #{i+1}",round) }
end

panels = [
  ["Squall","build/breakers-628","The lighthouse beam, windmill and harbor windows break into separate reflections as the squall approaches."],
  ["Lagoon","build/breakers-93","Low waves travel southwest between the harbor and the two sandbars. The foam follows the shallows."],
  ["Trade winds","build/breakers-266","Look below the tower to see the eastbound swell bending the reflected light."],
  ["Split","build/breakers-388","The left half uses the original material. The right half shows Glacier with the same sun, camera and tide."],
  ["Expedition","build/breakers-atlas","Cross north on day one. Light both towers and escort the stranded crew back through the southern channel."],
  ["Editor","build/breakers-editor","Press T and choose Waves. Set the direction, swell, speed, foam and color. Z and Y step through your edits."]
]
header = ["ms", "First", "Last", "Paired Δ"]
measurements = <<~HTML
  <section><article><small>01 &nbsp; OPAQUE WATER</small><h2>#{share} hidden by the islands</h2>
  <p>In the Breakers tour, press D to draw the water before or after the islands. Watch the counter change while the coastline stays in place.</p>
  <p>The tables follow Saltglass, a separate voyage with a fixed route. Five clips of 24 frames begin at the frame numbers shown. The totals count depth samples, not shader invocations. Both orders produced identical color, motion, mirror, sun and HDR buffers, with equal geometry counts and stereo audio.</p></article>
  #{table(["Start", "Hidden", "Visible", "Share"], coverage)}</section>
  <section><article><small>02 &nbsp; CAMERA</small><h2>Water last won #{wins} of #{stages.size} pairs</h2>
  <p>Release build at 1440 × 900 on #{CGI.escapeHTML(machine)}. Each clip has six warm-up frames. Each pair alternates which player runs first. A second pass reverses that order.</p>
  <p>Median milliseconds with GPU fences between passes. Setup includes simulation, lighting and shadow maps. Finish includes motion, temporal resolve, display and HUD. Timing runs disable pixel reads and depth queries.</p></article>
  #{table(header,camera)}</section>
  <section><article><small>03 &nbsp; FRAME TIME</small><h2>What reaches the screen</h2>
  <p>Offscreen frames wait for GPU completion. Window frames include pacing and the buffer swap. Thread time counts CPU work on the main thread. These runs omit the intermediate fences.</p>
  <p>First and Last refer to water draw order. Paired Δ is the indicated percentile of each frame’s change in milliseconds. Negative values favor drawing water last. The p95 change describes the slow end of those differences.</p></article>
  #{table(header,timings)}</section>
  <section><article><small>04 &nbsp; TWO RUNS</small><h2>Variation between runs</h2>
  <p>Each row covers 120 matched pairs. The order in which the two players ran is reversed between rounds 1 and 2. Scheduling, other applications and the display can affect both timings. The film plays at a fixed 30 fps.</p></article>
  #{table(header,rounds)}</section>
  <section><article><small>05 &nbsp; SHADOWS AND WAVES</small><h2>Cost of each effect</h2>
  <p>Each row changes one setting over 120 pairs. Lamps and Sun compare fixed shadows to soft shadows with the original water drawn first. Swell compares original water to Squall with water drawn last. Both shadow filters stay on for that comparison.</p>
  <p>Values are median fenced camera times in milliseconds. Each comparison ran separately, so use the paired differences within a row.</p></article>
  #{table(["ms", "Base", "Effect", "Paired Δ"],effects)}</section>
  <footer>Breakers &nbsp; / &nbsp; Tureal #{version} &nbsp; · &nbsp; Raw measurements, film frames and checks are in the Reference folder.</footer>
HTML
write_study(out, version, "Breakers &nbsp; / &nbsp; Four seas", panels, measurements, zoom: true)
puts [coverage, camera, timings, rounds, effects].flatten(1).map { |row|
  row.map { |n| n.is_a?(Float) ? format("%.3f", n) : n }.join(" ")
}


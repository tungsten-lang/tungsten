#!/usr/bin/env ruby
require "cgi"
require_relative "study"
require_relative "backdrop"

dir = ARGV.fetch(0)
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Sunbreak-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
raw = ["Sunbreak / Tureal #{version}", machine, "Saltglass at 1440 x 900. Times in ms.",
       "Disk frame side metrics calls submitted solid_triangles shadow_faces moving",
       "stages, single, search metrics = camera mirror setup_and_depth remaining",
       "bench, present metrics = wall thread submit wait (window wait is -1)",
       "pixels metric = -1 (no depth query). Readback includes all six warm-ups.",
       "Side 0 checks each cell and 1 checks the footprint. Water last throughout.",
       "single compares one sample to search. search compares search to the reference filter.",
       "clouds compares clear skies and Front with the optimized filter. Same metrics as stages."]
pairs(dir, "pixels", raw, "Disk", warmups: true)
abort "Missing buffer comparison" unless raw.include?("PASS Sun, mirror, HDR, motion and final color")
stages, bench, present, single, search, clouds = %w[stages bench present single search clouds].map do |name|
  [1,2].flat_map { |n| pairs(dir, "#{name}#{n}", raw, "Disk") }
end
record = File.readlines("#{dir}/tour.log", chomp: true).grep(/^(Frame |PASS )/)
abort "Incomplete film" unless record.grep(/^Frame /).size == 12 && record.grep(/^PASS Sunbreak/).size == 2
abort "Missing route" unless File.read("tests/sunbreak.route").split.size == 31
File.write("#{out}-benchmark.txt",raw.join("\n")+"\n")
File.write("#{out}-frames.txt",record.join("\n")+"\n")

effects = [clocks("Search",single),clocks("Soft edge",search),clocks("Clouds",clouds)]
header = ["ms","Per cell","Footprint","Paired Δ"]
camera = %w[Camera Mirror Setup Finish].each_with_index.map { |name,i| clocks(name,stages,i+2) }
wins = stages.count { |a,b| b[2]<a[2] }
full = [["Offscreen",bench],["Window",present]].flat_map do |name, group|
  [clocks("#{name} p50",group),clocks("#{name} p95",group,2,0.95),clocks("Thread p50",group,3)]
end
rounds = [["Camera",stages],["Offscreen",bench],["Window",present]].flat_map do |name, group|
  group.each_slice(120).with_index.map { |round,i| clocks("#{name} #{i+1}",round) }
end
late = [["Offscreen",bench],["Window",present]].flat_map do |name, group|
  group.transpose.each_with_index.map do |side,i|
    slow = side.select { |row| row[2] > 1000.0/30 }
    draw = slow.count { |row| row[4] > row[2]-row[4] }
    ["#{name} #{i.zero? ? 'old' : 'new'}",slow.size,draw,slow.size-draw]
  end
end
clips = stages.group_by { |a,b| [841,630,343,229,156].find { |f| a[0]>=f } }.map do |first, group|
  clocks("#{first}–#{first+23}",group)
end
panels = [
  ["Front","build/sunbreak-455","Clouds travel west over the high pass. Compare the light on the tower, the meadow and the channel with Clear."],
  ["Clear","build/sunbreak-clear","The same camera with no cloud cover. The shadows of the trees and the mill still fall across the pass."],
  ["Mask","build/sunbreak-mask","White areas receive direct sun through the cloud layer. Dark areas lie under denser cloud. This view isolates the cloud contribution."],
  ["Windmill","build/sunbreak-268","The left side uses a fixed shadow filter. The right side softens shadows as the distance to the object casting them increases."],
  ["Harbor","build/sunbreak-627","At dusk the harbor lights come on. Clouds affect sunlight and its bounces, leaving the lamps and beacons independent."],
  ["Editor","build/sunbreak-editor","Press T and select Clouds. Choose a sky, then tune travel direction, speed, size, cover and opacity. Speed zero holds the pattern still."]
]
measurements = <<~HTML
  <section><article><small>01 &nbsp; LIGHTING</small><h2>From the sky to the ground</h2>
  <p>The pictures show Sunbreak. All timing tables use Saltglass, a separate expedition. Two players cover five clips in alternate order, repeated in reverse order for 240 pairs per test.</p>
  <p>Search adds 16 samples to a center test to estimate blocker depth. Soft edge adds up to 16 filtered taps at four texels each. Each diagnostic outputs its intermediate result. These differences include the cost of displaying that result.</p>
  <p>Clouds compares a clear sky with the moving Front preset, using the optimized filter. All three rows time the main camera only. The remaining tables use a clear sky.</p></article>
  #{table(["ms","Before","After","Paired Δ"],effects)}</section>
  <section><article><small>02 &nbsp; SOFT SHADOWS</small><h2>Faster in #{wins} of 240 camera pairs</h2>
  <p>For each four-texel footprint, the fast path checks the shadow map boundary once. At the map edge it checks each cell. Depth bias, contact hardening and filter weights are unchanged.</p>
  <p>Both paths matched on sun depth, mirror, HDR, motion when present and final color for all 150 frames including warm-ups. Geometry, mission results and stereo audio matched too. Timed runs omit readbacks.</p></article>
  #{table(header,camera)}</section>
  <section><article><small>03 &nbsp; CAMERA PATH</small><h2>Five views of Saltglass</h2>
  <p>Each row covers 48 pairs from two runs, after six warm-ups per clip. The first column gives the positions in the Saltglass film. The camera clock uses GPU fences and includes submission. Setup in the preceding table includes simulation, indirect light and shadow maps. Finish includes motion, temporal resolve, display and HUD.</p></article>
  #{table(["Frames","Per cell","Footprint","Paired Δ"],clips)}</section>
  <section><article><small>04 &nbsp; FRAME TIME</small><h2>Through presentation</h2>
  <p>Release build at 1440 × 900 on #{CGI.escapeHTML(machine)}. Offscreen frames wait for completion. Window frames include pacing and the swap. Thread rows count main-thread CPU work. Both tests omit intermediate GPU fences.</p>
  <p>All times are medians in milliseconds unless marked p95. Paired Δ gives the indicated percentile of the individual differences. Negative values favor the new filter.</p></article>
  #{table(header,full)}</section>
  <section><article><small>05 &nbsp; REPEATABILITY</small><h2>Both orders of execution</h2>
  <p>Each row covers one round of 120 pairs. The starting player alternates every frame and swaps between rounds. Other applications and display scheduling can affect results. Sunbreak.mp4 plays at a fixed 30 fps.</p></article>
  #{table(header,rounds)}</section>
  <section><article><small>06 &nbsp; LONG FRAMES</small><h2>Where the wait occurs</h2>
  <p>Counts out of 240 frames per row. Late frames exceeded 33.33 ms. Draw counts those that spent more than half their time advancing the game and submitting graphics. End counts the rest.</p>
  <p>End includes the final GPU wait offscreen and the swap and limiter in the window. The driver can also stall during drawing. These clocks identify the point where the player waited, without attributing a specific cause.</p></article>
  #{table(["Path","Late","Draw","End"],late)}</section>
  <footer>Sunbreak &nbsp; / &nbsp; Tureal #{version} &nbsp; · &nbsp; Find the raw timings and checks in the Reference folder.</footer>
HTML
write_study(out,version,"Sunbreak &nbsp; / &nbsp; The high pass",panels,measurements,zoom: true)
[effects,camera,clips,full,rounds,late].flatten(1).each do |row|
  puts row.map { |n| n.is_a?(Float) ? format("%.3f", n) : n }.join(" ")
end

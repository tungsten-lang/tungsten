#!/usr/bin/env ruby
# Check camera pairs and work counts before comparing frame times.
require_relative "study"
require_relative "jump-profile"
require_relative "cut-profile"
require_relative "arrival-profile"
require "fileutils"
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Landfall-#{version}"
chip = ERB::Util.html_escape(ARGV.fetch(0))
checks = File.read("#{prefix}-checks.txt")
["PASS ties", "PASS fractional", "PASS four regions", "Arrival 450 restored true traced 0", "Arrival 180 restored false traced 884736",
 "PASS two laps", "PASS west-return", "PASS removed", "PASS undo", "PASS pressure",
 "PASS cold", "PASS two-budget eviction", "PASS byte-limited detail reuse"].each do |test|
  abort "Missing #{test}" unless checks.include?(test)
end
[0, 38, 58, 90, 128, 148, 180, 218, 238].each do |i|
  same = FileUtils.compare_file("build/landfall-#{i}.png", "build/landfall-#{i + 270}.png")
  abort "Camera pair #{i}" unless same == (i != 180)
end

def tr(*values)
  "<tr>" + values.map { |v| "<td>#{v}</td>" }.join + "</tr>"
end

def median(runs, group)
  runs.map { |run| run.metrics(group) }.transpose.map { |column| column.sort[1] }
end

data = File.read("#{prefix}-benchmark.txt")
runs = {}
data.split(/^Trial /).drop(1).each do |block|
  heading, samples = block.split("\n", 2)
  mode, n = heading.split
  abort "Invalid trial" unless %w[cold terrain separate cached].include?(mode) && %w[1 2 3].include?(n)
  trials = runs[mode] ||= {}
  abort "Duplicate trial" if trials.key?(n)
  trials[n] = JumpProfile.new(samples)
end
modes = {"cold" => "Off", "terrain" => "Terrain", "separate" => "Per layer", "cached" => "Grouped"}
abort "Missing modes or trials" unless modes.keys.all? { |mode| runs[mode]&.size == 3 }
# Grouping may only change the driver work. Check the whole route.
%w[separate cached].map { |mode| runs.fetch(mode).values.first.rows }.transpose.each do |a, b|
  abort "Route changed" unless a.drop(7) == b.drop(7)
end
# Enabling the region cache must preserve the exact terrain work.
%w[terrain cached].map { |mode| runs.fetch(mode).values.first.rows }.transpose.each do |a, b|
  abort "Terrain work changed" unless a.drop(8) == b.drop(8)
end
runs.fetch("cold").values.first.rows.zip(runs.fetch("cached").values.first.rows).each do |a,b|
  abort "Settled triangle counts differ" if a[10].zero? && b[10].zero? && a[11] != b[11]
end
timings = []
detail = []
landings = []
modes.each do |mode, label|
  trials = runs.fetch(mode).values
  abort "Inconsistent streaming work" unless trials.map { |t| t.rows.map { |r| r.drop(7) } }.uniq.size == 1
  trials.each do |trial|
    abort "Wrong policy" if trial.rows.any? { |r| r[12].to_i.positive? } != (mode != "cold")
  end
  arrival = median(trials, "Landing")
  landings << tr(label, *arrival.values_at(0, 1, 2).map { |v| "%.2f" % v }, arrival[8])
  stats = median(trials, "All")
  timings << tr(label, *stats.first(4).map { |v| "%.2f" % v })
  detail << tr(label, stats[9], stats[10], "%.2f" % stats[5], "%.2f" % median(trials, "Repeat")[5])
end
cuts = []
profiles = CutProfile.load("#{prefix}-cuts.txt")
{"separate" => "Per layer", "terrain" => "Grouped", "cached" => "Restored"}.each do |mode, label|
  trials = profiles.fetch(mode)
  %w[Day Sky].each do |style|
    values = median(trials.values, style)
    cuts << tr("#{style} · #{label}", *values.values_at(0, 1, 2, 6).map { |v| "%.2f" % v })
  end
end
bindings = []
[["West", 0], ["East", 90]].each do |label, i|
  old, grouped = [i, i+270].map do |frame|
    checks.match(/^Arrival #{frame} restored false traced 884736 binds (\d+) draws (\d+)$/).captures.map(&:to_i)
  end
  abort "Unexpected submission count" unless old[0] == old[1] && grouped[1] == old[1] && grouped[0].between?(1, old[0]-1)
  bindings << tr(label, old[1], old[0], grouped[0])
end
# Use the middle of each stop's three independent first frames. A route
# percentile over four observations would turn p95 into just the maximum.
first_visits = []
4.times do |index|
  values = %w[separate cached].flat_map do |mode|
    samples = runs.fetch(mode).values.map { |run| run.groups.fetch("Cold").fetch(index)[3, 2] }
    samples.transpose.map { |v| "%.2f" % v.sort[1] }
  end
  first_visits << tr(index + 1, *values)
end
paired = ArrivalProfile.new("#{prefix}-arrivals.txt")
paired_visits = paired.visits.each_with_index.map do |(old, grouped, change, faster), i|
  tr(i + 1, "%.2f" % old, "%.2f" % grouped, "%+.2f" % change, "#{faster}/8")
end
passes = paired.passes.map { |label, a, b| tr(label, "%.2f" % a, "%.2f" % b) }
events = []
[["West", 89], ["East", 179], ["Return", 269]].each do |label, n|
  events << tr(label, *[n, n+270].map do |i|
    ready, builds, restored = checks.match(/^#{i} first ready frame (\d+) built (\d+) restored (\d+)$/).captures
    "#{ready} &nbsp; / &nbsp; #{builds} &nbsp; / &nbsp; #{restored}"
  end)
end
panels = [
  ["Return · stored", "landfall-450", "Frame one on the return flight. All 48 requested chunks were already in memory. Look along the beaches, in the grass and among the pines."],
  ["Return · cold", "landfall-180", "The same frame with storage off. The two nearest chunks are detailed. The remaining 46 requests start with simpler coastlines and trees."],
  ["Grouped", "landfall-271", "The first stop on the second lap. The renderer sets up each terrain material once per mesh and projection direction. Compare Material binds with the next tab."],
  ["Per layer", "landfall-1", "The same stop on the first lap. Every lighting draw sets up a material. Both first visits start from the empty overview."],
  ["Map · stored", "landfall-451", "The next frame. The grid restored all 884,736 ray hits and misses. The renderer still lights each surface and transports the light again."],
  ["Map · cold", "landfall-181", "The same view with the queue in pink. Each frame can build at most two chunks. The map includes terrain needed for offscreen shadows."],
  ["Later · stored", "landfall-508", "Later in the same approach. The camera continues moving and can request new chunks after the first complete frame."],
  ["Later · cold", "landfall-238", "Every pixel here matches the previous tab. Both approaches use the same terrain, lighting and camera once the queue clears."],
  ["East channel", "landfall-148", "The second stop takes the camera to a rocky island across the strait, beyond the margin that keeps active chunks loaded."],
  ["Editor", "residency-profile", "Press F3 in the chart editor to inspect the queue and memory use. Click a different island on the inset to test a return trip."]
].map { |title, path, caption| [title, "build/#{path}", caption] }
write_study(prefix, version, "Landfall on Glass Strait", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; THE FLIGHT</small><h2>Back to the beacon</h2>
<p>Each cell lists the first frame with an empty queue, then the total chunks built and reused over the shot. Each lap begins with an empty cache. On the second lap the engine reserves up to 32 MiB for terrain and keeps up to three inactive lighting grids.</p>
<p>Compare 0:06 and 0:15 in Landfall.mp4. Playback is fixed at 30 fps.</p></article>
<table><thead><tr><th>Shot</th><th>First lap</th><th>Second lap</th></tr></thead><tbody><%= events.join %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; FIRST VISITS</small><h2>Fewer material changes</h2>
<p>Watch the first two stops on each lap. Both render the same number of surfaces in the same order at each pixel. Grouped draws keep a terrain mesh bound across lighting layers.</p>
<p>The last two columns count material setups on arrival. These two stops always require a new lighting grid.</p></article>
<table><thead><tr><th>Stop</th><th>Draws</th><th>Per layer</th><th>Grouped</th></tr></thead><tbody><%= bindings.join %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; TERRAIN</small><h2>Revisiting an island</h2>
<p>The separate editor benchmark jumps 12 times, pans out and back, then holds still. Built and reused cover all 408 frames. The last two columns show the 95th percentile in milliseconds for terrain updates over the full run and the eight repeat visits.</p>
<p>Off disables both reserves. Terrain stores vertex buffers. Per layer and Grouped store both terrain and lighting, with different draw orders. Off and Terrain use the grouped renderer.</p></article>
<table><thead><tr><th>Mode</th><th>Built</th><th>Reused</th><th>p95</th><th>Repeat p95</th></tr></thead><tbody><%= detail.join %></tbody></table></section>
<section><article><small>04 &nbsp; / &nbsp; COLD START</small><h2>First frame on each island</h2>
<p>At each stop, A uses one material setup per layer draw. B groups the same terrain draws. Both runs start in the overview and use both reserves. These first arrivals also include loading the first terrain chunks.</p>
<p>Each figure is the middle result from three visits in milliseconds. Wall time includes waiting for the GPU. CPU counts only time spent on the render thread.</p></article>
<table><thead><tr><th>Stop</th><th>Wall A</th><th>CPU A</th><th>Wall B</th><th>CPU B</th></tr></thead><tbody><%= first_visits.join %></tbody></table></section>
<section><article><small>05 &nbsp; / &nbsp; ARRIVAL</small><h2>The first frame back</h2>
<p>These measurements isolate the first frame on each of the eight return visits. The other frames spent exploring an island are excluded.</p>
<p>Times are in milliseconds. CPU is the median active thread time. The last column counts arrivals over the 16.67 ms frame budget for 60 fps.</p></article>
<table><thead><tr><th>Mode</th><th>p50</th><th>p95</th><th>CPU</th><th>Over budget</th></tr></thead><tbody><%= landings.join %></tbody></table></section>
<section><article><small>06 &nbsp; / &nbsp; LIGHTING</small><h2>A cut every frame</h2>
<p>This test switches between four loaded islands for 80 frames. Day uses 32 rays per probe and one bounce. Sky uses 64 rays and two bounces. Per layer and Grouped rebuild the grid on every frame. Restored reuses surface and ray data. Every mode updates the lighting.</p>
<p>The first two columns show whole frames in milliseconds. CPU is median thread time. Grid is the median surface setup and capture time from 12 separate samples with GPU waits.</p></article>
<table><thead><tr><th>Mode</th><th>p50</th><th>p95</th><th>CPU</th><th>Grid</th></tr></thead><tbody><%= cuts.join %></tbody></table></section>
<section><article><small>07 &nbsp; / &nbsp; EDITOR</small><h2>Whole frames</h2>
<p>The first two measurements include waiting for the GPU. CPU measures active time on the render thread. Times are in milliseconds. The slow frames still exceed the 16.67 ms budget for 60 fps.</p>
<p>Timing varied even at rest. The raw logs in Reference include every trial and the stationary frames.</p></article>
<table><thead><tr><th>Mode</th><th>p50</th><th>p95</th><th>CPU p50</th><th>CPU p95</th></tr></thead><tbody><%= timings.join %></tbody></table></section>
<section><article><small>08 &nbsp; / &nbsp; REPEAT TEST</small><h2>Eight fresh starts</h2>
<p>We repeated the first four stops in pairs, alternating which renderer went first. Each side opened a new editor and spent 20 frames at each stop. Both used the same amount of geometry, terrain and ray work.</p>
<p>Layer and Grouped show median first-frame times in milliseconds. Change is the median difference within each pair. A negative value favors grouping. Faster counts the pairs where grouping saved time.</p></article>
<table><thead><tr><th>Stop</th><th>Layer</th><th>Grouped</th><th>Change</th><th>Faster</th></tr></thead><tbody><%= paired_visits.join %></tbody></table></section>
<section><article><small>09 &nbsp; / &nbsp; FRAME COST</small><h2>Where the time went</h2>
<p>Four additional pairs waited for the GPU between passes. Each row shows the median across 16 first visits in milliseconds. These waits change the timing, so the samples are excluded from the frame comparisons.</p>
<p>The first interval includes terrain uploads, editor work and shadows. The surface grid includes update planning. Temporal AA is off in this editor preset. Its row measures the wait alone.</p></article>
<table><thead><tr><th>Pass</th><th>Per layer</th><th>Grouped</th></tr></thead><tbody><%= passes.join %></tbody></table></section>
<footer><%= chip %> · 1440 × 900 · Release OpenGL · The editor runs offscreen with its interface, lighting and GPU synchronization. Sound, display pacing and physical input are excluded. Sections 03–07 show the middle result from three trials per mode.</footer>

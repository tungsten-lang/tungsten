#!/usr/bin/env ruby
require_relative "study"
require_relative "wayfinder-profile"

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Wayfinder-#{version}"
chip = ERB::Util.html_escape(ARGV.fetch(0))
checks = File.read("#{prefix}-checks.txt")
abort "Texture binding failed" if checks.include?("using zero texture because texture unloadable")
["PASS Wayfinder 540 frames", "PASS chart dwell", "PASS active frame", "PASS four regions",
 "PASS two-budget eviction", "PASS ring seam edits", "PASS predictive demand", "PASS disjoint staged"].each do |message|
  abort "Missing #{message}" unless checks.include?(message)
end
cut = checks.lines.grep(/^Cut \d+ ready/)
raise "Missing lap" unless cut.size == 6
3.times do |i|
  raise "On-demand work" unless cut[i].strip == "Cut #{34+90*i} ready false hit false built 2 staged 0 cells 221184 rays 1769472"
  raise "Expected preview" unless cut[i+3].strip == "Cut #{304+90*i} ready true hit true built 0 staged 2 cells 0 rays 0"
end
profiles = %w[day sky].map { |mode| WayfinderProfile.new("#{prefix}-#{mode}.txt",mode) }
File.write("#{prefix}-benchmark.txt",profiles.map(&:summary).join("\n\n") + "\n")

def tr(*values)
  "<tr>" + values.map { |v| "<td>#{v.is_a?(Float) ? "%.2f" % v : v}</td>" }.join + "</tr>"
end

def samples(profiles, stage)
  profiles.flat_map do |profile|
    WayfinderProfile::MODES.map do |mode|
      label = "#{profile.style.capitalize} / #{mode == "hint" ? "Preview" : "Click"}"
      median, slow, cpu, avg, over = profile.stats(stage, mode)
      tr(label, median, slow, cpu, stage == "Whole route" ? avg : over)
    end
  end.join
end

pairs = profiles.map do |profile|
  delta, wins = profile.paired
  tr(profile.style.capitalize, "#{wins}/24", format("%+.2f",delta))
end.join
panels = [
  ["West on arrival", "wayfinder-306", "Second lap, western beacon. The two detailed chunks, all 24 layers and the ray intersections were ready at the click. Shadows and both diffuse bounces use the current lighting."],
  ["On demand", "wayfinder-36", "First lap, same camera and scene. The counters show work performed on the arrival frame. Switch back to West on arrival to compare."],
  ["In progress", "wayfinder-280", "While the harbor stays on screen, the renderer draws three separated heights per step into an inactive slot. The bars count completed layers."],
  ["South channel", "wayfinder-394", "The second jump takes the camera across Glass Strait. The prepared grid is independent of the moving beacon lights."],
  ["North at dusk", "wayfinder-486", "The last stop at dusk. A prepared grid stores material data and first intersections. Sun, lamps and sky are evaluated again at the cut."],
  ["Editor", "chart-building", "In the Glass Strait editor hover over a distant island on the upper-right chart. A gold marker shows the target. Clicking at any time moves the camera immediately."],
  ["Ready", "chart-ready", "Teal marks a prepared destination. The visible terrain and active lighting stay unchanged during preparation. Leaving the chart cancels unfinished work."],
  ["Play", "chart-play", "The same chart works during a voyage. A hover leaves the crew, explored area and action points unchanged."]
].map { |name,file,caption| [name, "build/#{file}",caption] }
write_study(prefix,version,"Wayfinder on Glass Strait",panels,ERB.new(DATA.read).result(binding),zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; ARRIVAL</small><h2>When the camera jumps</h2>
<p>Click builds the destination on arrival. Preview starts during a hover. Both draw the same terrain and apply the same two-chunk budget.</p>
<p>All times are milliseconds. CPU is median active thread time. The last column counts arrivals over 33.33 ms out of 24. Day uses 32 rays per probe and one bounce. Sky uses 64 and two.</p></article>
<table><thead><tr><th>Preset</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= samples(profiles,"Click") %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; PAIRS</small><h2>How often did it help?</h2>
<p>Six pairs of fresh editors visited the same four locations, alternating which mode ran first. Each difference compares the same stop within a pair. A negative change means a faster arrival.</p></article>
<table><thead><tr><th>Preset</th><th>Faster</th><th>Median change</th></tr></thead><tbody><%= pairs %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; BEFORE</small><h2>The cost of hovering</h2>
<p>These 576 frames per mode include a short dwell, two uploads, eight grid batches, a ray trace and the wait for the click. The last column counts frames over 33.33 ms.</p>
<p>Preview does extra work if you change your mind. Immediate clicks can use prepared meshes, but only a finished grid can replace the active one.</p></article>
<table><thead><tr><th>Preset</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= samples(profiles,"Hover") %></tbody></table></section>
<section><article><small>04 &nbsp; / &nbsp; AFTER</small><h2>As detail streams in</h2>
<p>Each arrival is followed by 23 frames. Both modes load the remaining terrain in the same order. The last column counts frames over 33.33 ms out of 552.</p></article>
<table><thead><tr><th>Preset</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= samples(profiles,"After") %></tbody></table></section>
<section><article><small>05 &nbsp; / &nbsp; WHOLE ROUTE</small><h2>All 1,152 frames per mode</h2>
<p>Moving work earlier helps with the wait after a click. The mean includes every hover, arrival and follow-up frame. These runs still exceed the 16.67 ms target for 60 fps.</p></article>
<table><thead><tr><th>Preset</th><th>p50</th><th>p95</th><th>CPU</th><th>Mean</th></tr></thead><tbody><%= samples(profiles,"Whole route") %></tbody></table></section>
<footer><%= chip %> · 1440 × 900 · Release OpenGL · Offscreen editor with interface and GPU completion. No display pacing, physical input or audio. The benchmark visits four locations. The separate Wayfinder film illustrates three cuts twice at 30 fps.</footer>

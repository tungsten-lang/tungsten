#!/usr/bin/env ruby
# Reconstruct the tables from interleaved moving-window release runs.
require_relative "study"
require "fileutils"
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Unknown version"
prefix = "build/Crossing-#{version}"
bench = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")
chip = ERB::Util.html_escape(ARGV.fetch(0))
abort "Incomplete checks" unless ["PASS Crossing", "12 matched frames", "PASS mode 0 four axes",
  "PASS mode 1 four axes", "PASS ring seam edits"].all? { |s| checks.include?(s) }
12.times do |i|
  a = "build/crossing-clean-#{15*i}.png"
  b = "build/crossing-clean-#{180+15*i}.png"
  abort "Camera match failed at #{i}" unless FileUtils.compare_file(a, b)
end

panels = [
  ["Moving grid", "controls-270", "Gold marks the entering strip. The upper left map shows all ray updates from the last move, including paths from nearby terrain."],
  ["Full rebuild", "controls-90", "The same position with the complete lighting grid redrawn. Compare the two clean views for the camera images alone."],
  ["Clean · moving", "clean-270", "The optimized crossing. All twelve pairs of camera frames matched byte for byte."],
  ["Clean · full", "clean-90", "The full rebuild at the same camera position. Use 2.5× detail to inspect the lighthouse and shoreline."],
  ["West bank", "clean-225", "The camera travels east across Glass Strait. The probe window follows in four-tile steps."],
  ["East bank", "clean-315", "The far shore enters the lighting window. Each newly exposed column is captured from both sides."],
  ["Evening", "controls-418", "Longer visibility rays reach farther into the new territory and require a wider band of fresh traces."],
  ["Harbor lights", "controls-498", "At night, the same geometry cache supplies two bounces of light from the harbor lamps."]
].map { |title, file, alt| [title, "build/crossing-#{file}", alt] }

def middle(rows)
  abort "Expected three trials" unless rows.size == 3
  rows.transpose.map { |a| "%.2f" % a.map(&:to_f).sort[1] }
end

def tr(*values)
  "<tr>" + values.map { |v| "<td>#{v}</td>" }.join + "</tr>"
end

timings = {}
work = {}
{"Short" => "Daylight", "Sky" => "Skylight"}.each do |scene, title|
  timings[title] = []
  %w[Full Culled Strips Rebased].each_with_index do |mode, i|
    prefix_text = "#{scene} #{mode}"
    wall = middle(bench.scan(/^#{prefix_text} wall 64 frames, median ([\d.]+) p95 ([\d.]+) ms$/))
    cpu = middle(bench.scan(/^#{prefix_text} thread 64 frames, median ([\d.]+) p95 ([\d.]+) ms$/))
    sample = bench.scan(/^#{scene} #{i} (\d+) voxels (\d+) paths (\d+) triangles (\d+) calls$/)
    abort "Inconsistent work" unless sample.size == 6 && sample.uniq.size == 1
    voxels, paths, triangles, calls = sample.first
    work[mode] = [triangles, calls, voxels, paths] if scene == "Short"
    timings[title] << tr(mode, wall[0], wall[1], cpu[0])
  end
end
write_study(prefix, version, "Light across Glass Strait", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; WORK PER CROSSING</small><h2>Keep five of six strips</h2>
<p>Full redraws the entire window. Culled skips terrain cells outside each slice. Strips keeps the overlap and captures only the new terrain. Rebased also shifts the previous ray hits and traces any paths that could reach the new strip.</p>
<p>The counts are from the same four-tile daylight move in each release run. Triangles and calls cover the lighting capture alone.</p></article>
<table><thead><tr><th>Mode</th><th>Triangles</th><th>Calls</th><th>Voxels</th><th>Rays</th></tr></thead>
<tbody><% work.each do |mode, cells| %><%= tr(mode, *cells.map { |s| s.reverse.scan(/.{1,3}/).join(",").reverse }) %><% end %></tbody></table></section>
<% timings.each_with_index do |(title, rows), i| %>
<section><article><small>0<%= i+2 %> &nbsp; / &nbsp; FRAME TIME</small><h2><%= title %></h2>
<% if i == 0 %>
<p>One diffuse bounce and 32 directions per probe. The camera crosses a grid boundary every frame to isolate the cost of updating the light. Ordinary play spends many frames within the same window.</p>
<% else %>
<p>Two bounces and 64 directions per probe. Longer rays can reach new terrain from farther away. Compare the median with p95 to see how the slow frames differ.</p>
<% end %>
<p>Median and p95 include the wait for GPU completion. CPU measures median active time on the render thread. All times are in milliseconds.</p></article>
<table><thead><tr><th>Mode</th><th>Median</th><th>p95</th><th>CPU</th></tr></thead>
<tbody><%= rows.join %></tbody></table></section>
<% end %>
<footer><%= chip %> · 1440 × 900 · Release OpenGL · Three trials of 64 measured frames per mode, with the order reversed in the second half of each trial. Each column reports the middle trial value. The camera path runs offscreen with terrain loaded and excludes interface, sound and display pacing. See Reference for the raw timings.</footer>

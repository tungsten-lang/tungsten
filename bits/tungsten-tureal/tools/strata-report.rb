#!/usr/bin/env ruby
require_relative "study"
require_relative "arrival-profile"
require_relative "cut-profile"
require "fileutils"

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Strata-#{version}"
chip = ERB::Util.html_escape(ARGV.fetch(0))
checks = File.read("#{prefix}-checks.txt")
abort "Graphics driver used a missing texture" if checks.include?("using zero texture because texture unloadable")
["PASS ties", "PASS reordered", "PASS ring ", "PASS fractional", "PASS custom fragment", "PASS four regions",
 "PASS ring seam edits", "PASS Strata 540 frames", "PASS editor views", "PASS cold, local"].each do |expected|
  abort "Missing #{expected}" unless checks.include?(expected)
end
%w[auto general high view-1].each do |key|
  abort "Lighting mismatch" unless FileUtils.compare_file("build/strata-static.png", "build/strata-#{key}.png")
end
abort "No cutaway" if FileUtils.compare_file("build/strata-static.png", "build/strata-low.png")

def tr(*values)
  "<tr>" + values.map { |v| "<td>#{v.is_a?(Float) ? "%.2f" % v : v}</td>" }.join + "</tr>"
end

visits = ArrivalProfile.new("#{prefix}-arrivals.txt")
abort "Wrong comparison" unless visits.modes == %w[general static]
modes = CutProfile.shaders("#{prefix}-cuts.txt")
shots = []
summary = [visits.summary, "", "Cut            wall p50/p95   CPU p50/p95    GI p50/p95     grid   trace  light"]
modes.each do |mode, trials|
  %w[Day Sky].each do |style|
    medians = trials.values.map { |run| run.metrics(style) }.transpose.map { |column| column.sort[1] }
    summary << format("%-13s" + " %6.2f" * 9, "#{style} #{mode}", *medians)
    shots << tr("#{style} · #{mode}", *medians.values_at(0, 1, 2, 6))
  end
end
File.write("#{prefix}-benchmark.txt", summary.join("\n") + "\n")
trial = modes.fetch("static").fetch("1")
draws = trial.bindings.fetch("Day").map(&:last)
used = trial.variants.fetch("Day")
work = draws.each_with_index.map { |n,i| tr(i+1, n, used[i], n-used[i]) }
first = visits.visits.each_with_index.map do |(a,b,delta,faster), i|
  tr(i+1, a, b, "%+.2f" % delta, "#{faster}/8")
end
totals = visits.totals.map { |name,*v| tr(name.capitalize,*v.values_at(0,1,2,4)) }
timings = visits.thread.each_with_index.map do |(label, a, b),i|
  tr(label, *visits.passes.fetch(i+1).drop(1), a, b)
end
panels = [
  ["Surface color", "strata-view-1", "The lighting solver sees 24 layers of solid cells. The water and moving boat are absent. Switch channels to inspect the same cells from the same angle."],
  ["Normals", "strata-view-2", "The three color components encode the surface direction. Green marks upward-facing terrain. Vertical cliffs have a different response to sunlight."],
  ["Outgoing light", "strata-view-3", "Radiance leaving each captured surface after the second lighting pass. Bright points include the beacon and the prism."],
  ["Indirect light", "strata-view-4", "Incoming light sampled at each captured surface, including the sky. This view uses its own display curve to reveal weaker light."],
  ["Rendered scene", "strata-view-0", "The regular camera at the same instant. It includes the water, shadows, color grading and the full scene geometry."],
  ["Six layers", "strata-160", "The top 18 layers are hidden. Amber edges mark exposed cells along the cut. Press the bracket keys to move the cut during the flight."],
  ["Nightfall", "strata-507", "The beacon sweeps the western channel at dusk. The light changes while the renderer reuses cached surface and ray data."],
  ["Editor", "grid-0", "Press F2 in the editor to cycle through the four views. Use comma and period to orbit, the bracket keys to change height and F3 for frame timings."]
].map { |name, file, caption| [name, "build/#{file}", caption] }
write_study(prefix, version, "Strata on Glass Strait", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; MATERIALS</small><h2>One lighting grid, two shader paths</h2>
<p>Both paths use the same draw order. The static path leaves out skeletal animation and instancing for eligible terrain. Objects with vertex colors alone also skip material texture reads.</p>
<p>Of <%= draws.sum %> grid draws across four loaded islands, <%= used.sum %> used a specialized shader. Imported models and custom materials retain the general path.</p></article>
<table><thead><tr><th>Stop</th><th>Draws</th><th>Static</th><th>General</th></tr></thead><tbody><%= work.join %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; FIRST VISIT</small><h2>Arriving on an island</h2>
<p>Each mode started eight fresh editors and visited four islands in order. Each arrival includes loading two terrain chunks. The two modes drew the same geometry and traced the same rays.</p>
<p>Frame times include GPU completion. CPU measures active render thread time. GI measures elapsed time in the indirect lighting pass before final synchronization. All times are milliseconds.</p></article>
<table><thead><tr><th>Shader</th><th>p50</th><th>p95</th><th>CPU</th><th>GI</th></tr></thead><tbody><%= totals.join %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; PAIRS</small><h2>How often did it help?</h2>
<p>The runs alternate which mode goes first. Each column shows the median across eight runs. Change is the difference within each pair, then the median of those differences.</p>
<p>Faster counts the pairs where static shaders reduced whole-frame time. Slow frames still exceed the 16.67 ms budget for 60 fps.</p></article>
<table><thead><tr><th>Stop</th><th>General</th><th>Static</th><th>Change</th><th>Faster</th></tr></thead><tbody><%= first.join %></tbody></table></section>
<section><article><small>04 &nbsp; / &nbsp; LIGHTING COST</small><h2>Inside a first visit</h2>
<p>Four extra editor pairs waited for the GPU after each stage. Wall columns include these waits. CPU columns measure active thread time before the wait. The numbers are medians across 16 visits per mode.</p>
<p>A uses the general shader. B enables static variants. Other passes can vary with machine load. The additional waits are excluded from the frame results.</p></article>
<table><thead><tr><th>Stage</th><th>Wall A</th><th>Wall B</th><th>CPU A</th><th>CPU B</th></tr></thead><tbody><%= timings.join %></tbody></table></section>
<section><article><small>05 &nbsp; / &nbsp; CAMERA CUTS</small><h2>Switch islands every frame</h2>
<p>Terrain is already loaded. Every cut rebuilds the surface grid and traces all rays. Day uses 32 directions and one bounce. Sky uses 64 directions and two bounces.</p>
<p>Each column shows the middle result from three runs per mode. Frame percentiles and median CPU time use 80 cuts per run. Grid uses 12 additional samples per run with GPU waits.</p></article>
<table><thead><tr><th>Mode</th><th>p50</th><th>p95</th><th>CPU</th><th>Grid</th></tr></thead><tbody><%= shots.join %></tbody></table></section>
<footer><%= chip %> · 1440 × 900 · Release OpenGL · The offscreen editor includes the interface and GPU completion. Measurements exclude display pacing, audio, physical input and the optional inspection panel. Strata.mp4 plays at 30 fps.</footer>

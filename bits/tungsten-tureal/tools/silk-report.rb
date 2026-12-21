#!/usr/bin/env ruby
# Standalone inspection of the release captures and the Eclipse replay test.
require_relative "study"
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Unknown version"
prefix = "build/Silk-#{version}"
shots = ARGV.fetch(0)
bench = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")
abort "Missing motion comparison" unless bench.scan(/^PASS exact RGB/).size == 3
abort "Incomplete checks" unless ["independent moving cloth", "PASS Festival game", "PASS moving sun"].all? { |s| checks.include?(s) }
trials = %w[Material Direct].to_h do |mode|
  rows = bench.scan(/^#{mode} 64 samples, median (\d+) draws, submit ([\d.]+) ms, fenced ([\d.]+) ms\n#{mode} 1920x1080 96 frames p50 ([\d.]+) ms p95 ([\d.]+) ms$/)
  abort "Expected three #{mode} trials" unless rows.size == 3
  [mode, rows.map { |row| row.map(&:to_f) }]
end
cpu = trials.values.map { |rows| rows.map { |r| r[1] }.sort[1] }
panels = [
  ["Wind", "#{shots}/silk", "Two standards share a mesh. Their position along the causeway sets the phase of each wave."],
  ["Calm", "#{shots}/silk-calm", "The gust subsides, leaving the vertical pleats and embroidery in place."],
  ["Motion", "#{shots}/silk-vectors", "Hue shows the direction of movement. Both the camera and the brass dial remain fixed."],
  ["Detail", "#{shots}/silk-detail", "The crest follows the material as sunlight crosses the folds."],
  ["Festival", "build/festival-night", "Lanterns illuminate the pennants around the market. This exposure uses 25 samples per pixel."],
  ["Editor", "build/festival-editor", "Use Objects to place, turn and resize a pennant. F10 captures the scene without the interface."]
]
write_study(prefix, version, "Silk at the crossing", panels, ERB.new(DATA.read).result(binding))

__END__
<section>
<article><small>ECLIPSE &nbsp; / &nbsp; 1920 × 1080</small>
<h2>Motion pass timings</h2>
<p>Median CPU time to submit moving geometry fell from <strong><%= "%.3f" % cpu.first %> ms</strong> to <strong><%= "%.3f" % cpu.last %> ms</strong> across three trials. Direct draws keep the depth texture bound and reuse unchanged transforms.</p>
<p>All eight frames of the sampling cycle matched exactly. Whole-frame times varied across runs.</p></article>
<table aria-label="Release measurements in milliseconds">
<thead><tr><th>Trial</th><th>Draws</th><th>CPU</th><th>Fenced</th><th>p50</th><th>p95</th></tr></thead>
<tbody><% 3.times do |i| %><% trials.each do |mode, rows| %>
<tr><td><%= i+1 %> · <%= mode %></td><td><%= rows[i][0].to_i %></td><% rows[i].drop(1).each_with_index do |n,j| %><td><%= (j.zero? ? "%.3f" : "%.2f") % n %></td><% end %></tr>
<% end %><% end %></tbody></table>
</section>
<footer>All times in milliseconds. The motion columns report medians of 64 isolated samples. Fenced time includes waiting for GPU completion. The last two columns cover 96 separate full frames per path, without extra waits or pixel readback. Release build<%= " · " + ERB::Util.html_escape(ARGV[1]) if ARGV[1] %> · offscreen.</footer>

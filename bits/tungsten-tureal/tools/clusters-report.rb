#!/usr/bin/env ruby
# Compare matched, offscreen Eclipse flights from the same release build.
require_relative "study"
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Unknown version"
prefix = "build/Clusters-#{version}"
shots = ARGV.fetch(0)
bench = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")
abort "Missing image comparisons" unless bench.scan(/^PASS exact RGB over eight/).size == 3
abort "Incomplete checks" unless ["22 identical color and velocity", "PASS moving mesh multi-draw",
  "PASS asynchronous page reads"].all? { |s| checks.include?(s) }
trials = %w[Independent Shared Multi].to_h do |mode|
  rows = bench.scan(/^#{mode} pool (\d+) bytes, scene (\d+) draws ([\d.]+) ms, velocity (\d+) draws ([\d.]+) ms fenced ([\d.]+) ms\n#{mode} 1920x1080 96 frames p50 ([\d.]+) ms p95 ([\d.]+) ms$/)
  abort "Expected three #{mode} trials" unless rows.size == 3
  [mode, rows.map { |row| row.map(&:to_f) }]
end
def median(rows, index)
  rows.map { |row| row[index] }.sort[1]
end
before, shared, after = trials.values
abort "Buffer mismatch" unless median(shared, 0).positive? && median(shared, 0) == median(after, 0)
panels = [
  ["Eclipse", "eclipse", "The brass braid turns behind the luminous arcs. Each panel comes from the release renderer."],
  ["Individual", "individual-controls", "The upper right panel counts calls in four passes. Each visible cluster has its own draw."],
  ["Multi-draw", "eclipse-controls", "The same view and mesh pages, grouped into one submission per visible pass. Press F9 in the demo to switch."],
  ["Root", "root", "The first page provides a complete silhouette before the finer geometry arrives."],
  ["Clusters", "clusters", "Colors separate the active pages. This diagnostic view sends a distinct material value for each page."],
  ["Motion", "vectors", "Hue shows the direction of motion. A replacement page starts with no velocity history."]
].map { |label, file, caption| [label, File.join(shots, file), caption] }
write_study(prefix, version, "Inside the Orrery", panels, ERB.new(DATA.read).result(binding))

__END__
<section>
<article><small>ECLIPSE &nbsp; / &nbsp; 1920 × 1080</small>
<h2>One mesh, four passes</h2>
<p>Median scene calls fell from <strong><%= median(before, 1).to_i %> to <%= median(after, 1).to_i %></strong> across sun, reflection and camera views. The motion pass fell from <strong><%= median(before, 3).to_i %> to <%= median(after, 3).to_i %></strong>. All eight sampled frames matched pixel for pixel.</p>
<p>Independent uses one node per page. Shared keeps individual draws in one <%= "%.1f" % (median(after, 0)/1048576) %> MiB buffer. Multi groups those draws. Compare the two rightmost columns to see how frame times varied.</p></article>
<table aria-label="Release times in milliseconds">
<thead><tr><th>Trial</th><th>Scene</th><th>Motion</th><th>Fenced</th><th>p50</th><th>p95</th></tr></thead>
<tbody><% 3.times do |i| %><% trials.each do |mode, rows| %>
<tr><td><%= i+1 %> · <%= mode %></td><% rows[i].values_at(2, 4, 5, 6, 7).each do |ms| %><td><%= "%.2f" % ms %></td><% end %></tr>
<% end %><% end %></tbody></table>
</section>
<footer>Times in milliseconds. Scene sums the sun, reflection and camera submission times. Motion measures velocity submission. Fenced includes waiting for velocity rendering to finish. Each column shows the median of 64 samples. Frame p50 and p95 cover 96 separate frames per mode and trial, including offscreen completion. Release build<%= " · " + ERB::Util.html_escape(ARGV[1]) if ARGV[1] %> · offscreen.</footer>

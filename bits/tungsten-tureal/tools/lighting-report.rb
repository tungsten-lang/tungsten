#!/usr/bin/env ruby
# Render the captures and paired release measurements into one offline file.
require "base64"
require "erb"

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Lighting-#{version}"
shots = ARGV.fetch(0)
results = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")

def median(rows)
  abort "Expected three paired runs, got #{rows.size}" unless rows.size == 3
  rows.transpose.map { |column| column.map { |v| Float(v) }.sort[1] }
end

def grouped(value)
  value.to_i.to_s.reverse.scan(/.{1,3}/).join(",").reverse
end

def percent(count, total)
  format("%.2f%%", 100.0 * count.to_i / total.to_i)
end

def png(path)
  bytes = File.binread(path)
  abort "Expected 1080p capture #{path}" unless bytes[16, 8].unpack("NN") == [1920, 1080]
  "data:image/png;base64,#{Base64.strict_encode64(bytes)}"
end

def timings(results, label, frames = 80)
  median(results.scan(/^#{label} #{frames} frames, p50 ([\d.]+) ms, p95 ([\d.]+) ms/))
end

scenes = {"Market" => "Market · short", "Skylight" => "Market · long", "Shutter" => "Orrery · roof"}
counts = {}
runs = {}
scenes.each_key do |scene|
  values = results.scan(/^PASS #{scene} (\d+) \/ (\d+) of (\d+) entries, identical first-hit atlases and renders$/)
  abort "Inconsistent #{scene}" unless values.size == 3 && values.uniq.size == 1
  a, b, total = values.first.map(&:to_i)
  abort "Missing partial update" unless a == b && a.between?(1, total - 1)
  counts[scene] = [a, total]
  %w[full projected].each do |mode|
    label = "#{scene} #{mode}"
    phases = median(results.scan(/^#{label} synchronized ms, plan \/ capture \/ trace \/ light \[([\d.]+), ([\d.]+), ([\d.]+), ([\d.]+)\]$/))
    runs[label] = phases + timings(results, label)
  end
end
visibility = %w[samples cells].map { |mode| timings(results, "Visibility #{mode}") }
orbit = %w[full projected].map do |mode|
  timings(results, "Orbit #{mode} edit", 20) + timings(results, "Orbit #{mode} warm", 280)
end
hits, misses = checks.match(/^(\d+) analytic crossings, (\d+) sample misses, 0 traversal errors$/).captures
changed, strong = checks.match(/^PASS (\d+) changed pixels, (\d+) by at least four channel levels/).captures
edits = checks.scan(/^Frame (\d+), .*?, (\d+) voxels on \d+ layers, (\d+) of (\d+) paths$/)
abort "Missing editor checks" unless edits.map(&:first) == %w[0 90 165 240 315 390 465] &&
  checks.include?("PASS cold, local, warm and forced renders")
names = ["Initial load", "Raise square", "Build mill", "Move mill", "Plant grove", "Dig pond", "Undo all six"]
frames = {
  "cells" => ["All cells", "#{shots}/orrery.png", "A surface receives light from nearby probes with a clear line of sight through the voxel grid."],
  "samples" => ["Three samples", "#{shots}/orrery-sampled.png", "The earlier test checks three points along each segment. A thin obstruction can fall between them."],
  "diff" => ["Difference ×12", "#{prefix}-difference.png", "Absolute RGB difference, amplified before scaling. #{grouped(changed)} pixels changed. #{grouped(strong)} shifted by at least four levels in one channel."],
  "closed" => ["Roof closed", "#{shots}/closed.png", "A shutter blocks the skylight. Light from the lamps still bounces around the room."],
  "map" => ["Update map", "#{shots}/roof-update.png", "Each square at top right represents a column of 12 probes. Warm colors mark columns with the most updated paths."]
}

output = "#{prefix}.html"
File.write(output, ERB.new(DATA.read).result(binding))
puts "Wrote #{output}"
runs.each { |name, values| puts "#{name} #{values.map { |v| v.round(3) }.inspect}" }
puts "Visibility #{visibility.inspect}"

__END__
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tureal <%= version %> · Indirect lighting</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#091318;color:#f4f2e9;font:16px/1.55 system-ui,sans-serif}
main{max-width:1192px;margin:auto;padding:0 30px 64px}
header,nav,.line{display:flex;align-items:center;justify-content:space-between;gap:18px;flex-wrap:wrap}
header{padding:20px 0;border-bottom:1px solid #294048}
.brand,.section,th{font:600 12px/1.5 ui-monospace,monospace;letter-spacing:.09em;text-transform:uppercase;color:#7ddace}
.brand{color:#f7c576;letter-spacing:.19em}
nav{font-size:.88rem}
a{color:#c3d9dc;text-decoration:none}
a:hover,a:focus-visible{color:#ffc467;text-decoration:underline}
h1,h2{letter-spacing:-.04em;line-height:1.08;margin:0;font-weight:520}
h1{font-size:clamp(2.3rem,5vw,4.4rem)}
h2{font-size:clamp(1.9rem,3.5vw,2.8rem);margin:8px 0 20px}
section{margin:44px auto}
p{color:#b8cbd2;max-width:74ch;margin:12px 0 24px}
strong{color:#f6c67f;font-weight:550}
.pills{position:relative;display:flex;flex-wrap:wrap;gap:6px}
input{position:absolute;opacity:0;width:1px;height:1px}
label{cursor:pointer;padding:8px 15px;border-radius:30px;background:#17282e;color:#dce8e9;font-size:.92rem}
input:checked+label{background:#f6c67f;color:#101b1e}
input:focus-visible+label,label:hover{outline:2px solid #7ddace;outline-offset:2px}
figure{width:100%;display:none;margin:12px 0 0}
img{display:block;width:100%;height:auto;border-radius:8px;background:#050d11}
figcaption{color:#b8cbd2;font-size:.94rem;padding:12px 0}
<% frames.each_key do |key| %>
#<%= key %>:checked~.<%= key %>{display:block}
<% end %>
.data{border-top:1px solid #294048;padding-top:36px}
.pair{display:grid;grid-template-columns:1fr 1.15fr;gap:5%;align-items:start}
table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums;text-align:right}
th,td{padding:11px 8px;border-bottom:1px solid #243a42}
td:first-child,th:first-child{text-align:left;padding-left:0}
tr.local{background:#10272a;color:#9ce4da}
tr.local td:first-child{padding-left:8px}
.note{font-size:.9rem;color:#a5bac1}
@media(max-width:800px){
  main{padding:0 16px 30px}
  .pair{display:block}
  header{gap:10px}
  section{margin:28px 0}
  label{font-size:.81rem;padding:7px 11px}
  table{font-size:.82rem}
  th,td{padding:9px 4px}
  th{font-size:.65rem;letter-spacing:.03em}
  .secondary{display:none}
}
</style>
<main>
  <header>
    <div class="brand">Tureal &nbsp; / &nbsp; <%= version %></div>
    <nav><a href="#probe">Visibility</a><a href="#paths">Frame times</a><a href="#editor">Editor</a></nav>
  </header>
  <section>
    <div class="line"><h1>Light in the Orrery</h1><span class="section">Meridian &nbsp; / &nbsp; 1920 × 1080</span></div>
    <p>Compare two ways of checking which light reaches the clockwork. Close the roof to see how much of the lighting cache changes.</p>
    <div class="pills" role="radiogroup" aria-label="Orrery view">
      <% frames.each do |id, (label, _, _)| %>
        <input id="<%= id %>" type="radio" name="view" <%= "checked" if id == "cells" %>><label for="<%= id %>"><%= label %></label>
      <% end %>
      <% frames.each do |id, (label, path, caption)| %>
        <figure class="<%= id %>"><img width="1920" height="1080" alt="Orrery · <%= label %>" src="<%= png(path) %>"><figcaption><%= caption %></figcaption></figure>
      <% end %>
    </div>
  </section>
  <section class="pair data" id="probe">
    <div>
      <div class="section">01 &nbsp; / &nbsp; Visibility</div>
      <h2>Between the samples</h2>
      <p>In a separate test, <%= grouped(hits) %> segments crossed a one-cell box. The three-point test missed <strong><%= grouped(misses) %></strong>. Traversing the cells matched the analytic intersection test on every segment. Surfaces too thin to enter the grid can still leak light.</p>
    </div>
    <div>
      <table aria-label="Visibility timing in milliseconds">
        <thead><tr><th>Orrery</th><th>p50 ms</th><th>p95 ms</th></tr></thead>
        <% visibility.each_with_index do |(p50, p95), i| %>
          <tr class="<%= "local" if i == 1 %>"><td><%= ["Three samples", "All cells"][i] %></td><td><%= "%.2f" % p50 %></td><td><%= "%.2f" % p95 %></td></tr>
        <% end %>
      </table>
      <p class="note">Moving camera, warm cache. Press <strong>F5</strong> with long rays active in the Orrery to switch the test.</p>
    </div>
  </section>
  <section id="paths" class="data">
    <div class="section">02 &nbsp; / &nbsp; GPU and frame timing</div>
    <h2>What a roof change costs</h2>
    <p>Closing the roof updates <strong><%= grouped(counts["Shutter"].first) %> of <%= grouped(counts["Shutter"].last) %></strong> cached paths. The engine projects the changed volume back along each ray direction. All three scenes reproduced the complete cache and rendered image byte for byte.</p>
    <table aria-label="Paired measurements in milliseconds">
      <thead><tr><th>Scene</th><th>Paths</th><th class="secondary">Plan</th><th class="secondary">Capture</th><th>Trace</th><th class="secondary">Light</th><th>p50</th><th>p95</th></tr></thead>
      <% scenes.each do |scene, label| %>
        <% %w[full projected].each do |mode| %>
          <tr class="<%= "local" if mode == "projected" %>">
            <td><%= label %></td><td><%= mode == "full" ? "100%" : percent(*counts[scene]) %></td>
            <% runs["#{scene} #{mode}"].each_with_index do |time, i| %>
              <td class="<%= "secondary" if [0,1,3].include?(i) %>"><%= format(i.zero? ? "%.3f" : "%.2f", time) %></td>
            <% end %>
          </tr>
        <% end %>
      <% end %>
    </table>
    <p class="note">Times in milliseconds. Each pair compares full retracing and local updates for the same edit. Both use local surface capture. The phase measurements wait for GPU completion and run separately from frame timing. A shorter trace can coincide with a slower frame.</p>
    <h3>During the moving orbit</h3>
    <p>The first test toggles the roof every frame with the camera fixed and temporal AA off. This second test moves the camera with temporal AA on, leaving 14 frames between changes.</p>
    <table aria-label="Spaced roof changes in milliseconds">
      <thead><tr><th>Roof</th><th>Edit p50</th><th>Edit p95</th><th>Warm p50</th><th>Warm p95</th></tr></thead>
      <% orbit.each_with_index do |row, i| %>
        <tr class="<%= "local" if i == 1 %>"><td><%= ["Full", "Local"][i] %></td>
          <% row.each do |time| %><td><%= "%.2f" % time %></td><% end %>
        </tr>
      <% end %>
    </table>
    <p class="note">Per run and policy, 20 changed frames and 280 warm frames. The cost of drawing the scene varies as the camera moves. Compare policies within each column.</p>
  </section>
  <section class="pair data" id="editor">
    <div>
      <div class="section">03 &nbsp; / &nbsp; Tidelight</div>
      <h2>Editing Night Market</h2>
      <p>Follow the square in the lighting tour. The map in the upper left shows the most recent update. Press <strong>Tab</strong> to force full rebuilds on subsequent edits.</p>
      <p>The initial load builds <%= grouped(edits.first.last) %> paths. Raising the square touches just <strong><%= grouped(edits[1][2]) %></strong>. The final undo restores the original chart.</p>
    </div>
    <table aria-label="Editor update sizes">
      <thead><tr><th>Action</th><th>Voxels</th><th>Paths</th><th>Share</th></tr></thead>
      <% edits.each_with_index do |(_, voxels, paths, total), i| %>
        <tr><td><%= names[i] %></td><td><%= grouped(voxels) %></td><td><%= grouped(paths) %></td><td><%= percent(paths, total) %></td></tr>
      <% end %>
    </table>
  </section>
  <footer class="data">
    <div class="section">Measurement notes</div>
    <p class="note">Release build · <%= ERB::Util.html_escape(ARGV[1] + " · ") if ARGV[1] %>1440 × 900 offscreen, with GPU completion. Each table shows the median of three runs for each timing statistic. Except for the spaced orbit test, each run measured 80 frames per policy in alternating blocks. Phase timings use 20 separate frames per policy. End-to-end timing excludes display presentation and audio. Captures above use a separate fixed 1080p camera. Raw logs accompany the demo in Reference.</p>
  </footer>
</main>
</html>

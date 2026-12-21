#!/usr/bin/env ruby
# Self-contained, script-free inspection of actual benchmark frames.
require "base64"
require "erb"

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Unknown version"
prefix = "build/Temporal-#{version}"
bench = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")
scenes = {
  "orbit" => ["Eclipse", "0-7", 1920, 1080, "68% 40%", "Follow the fine spokes behind the planet and the luminous arcs crossing its rim."],
  "market" => ["Night Market", "1-7", 1440, 900, "42% 48%", "Compare the awnings, lantern supports and narrow roof lines during a turn in the editor."],
  "rift" => ["Rift", "1-7", 1920, 1080, "56% 55%", "Trace the brass railing and the small teeth on the dial above the bridge in the Alpenglow flight."]
}
modes = {"Reconstructed" => "Reconstructed", "Previous" => "Previous", "Spatial" => "Spatial", "Reference" => "25 samples"}

def png(file, w, h)
  bytes = File.binread(file)
  abort "Unexpected capture #{file}" unless bytes[16, 8].unpack("NN") == [w, h]
  "data:image/png;base64,#{Base64.strict_encode64(bytes)}"
end

def cells(values)
  values.map { |v| "<td>%.2f</td>" % Float(v) }.join
end

scores = {}
scenes.each do |key, (_, _, w, h, _, _)|
  scores[key] = {}
  %w[Spatial Previous Reconstructed].each do |mode|
    values = bench.scan(/^#{key} #{mode} #{w}x#{h} 16 frames RGB RMSE ([\d.]+), frame difference RMSE ([\d.]+)$/)
    abort "Missing #{key} #{mode}" unless values.size == 1
    scores[key][mode] = values.first.map(&:to_f)
  end
end
timings = {}
%w[Previous Reconstructed].each do |mode|
  runs = bench.scan(/^#{mode} 1920x1080 128 frames p50 ([\d.]+) ms p95 ([\d.]+) ms, synchronized vectors and resolve ([\d.]+) ms$/)
  abort "Expected three timing runs" unless runs.size == 3
  timings[mode] = runs.map { |row| row.map(&:to_f) }
end
edges = checks.scan(/^([A-Za-z ]+) RGB RMSE ([\d.]+) to ([\d.]+)$/)
abort "Missing moving edge tests" unless edges.size == 7 && checks.include?("PASS fixed-time HDR integration")
output = "#{prefix}.html"
File.write(output, ERB.new(DATA.read).result(binding))
puts "Wrote #{output}"

__END__
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Tureal · Temporal reconstruction</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:#0b141b;color:#fcf7ee;font:16px/1.55 system-ui,sans-serif}
main{max-width:1200px;margin:auto;padding:0 34px 56px}
header,.legend{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap}
header{padding:19px 0 16px;border-bottom:1px solid #2f434e}
.heading,h3,th,.legend{font:600 12px/1.5 ui-monospace,monospace;letter-spacing:.09em;text-transform:uppercase;color:#83dcd1}
.heading{color:#ffcc83;letter-spacing:.2em}
nav{display:flex;gap:18px;flex-wrap:wrap;font-size:.91rem}
a{color:#c2dade;text-decoration:none}
a:hover,a:focus-visible{color:#ffca78;text-decoration:underline}
h1,h2{font-weight:530;line-height:1.1;letter-spacing:-.04em}
h1{font-size:clamp(2.3rem,4vw,3.85rem);margin:35px 0 10px}
h2{font-size:clamp(1.85rem,3vw,2.6rem);margin:8px 0 18px}
h3{margin:0 0 4px}
p{color:#bad0d7;margin:10px 0 20px;max-width:77ch}
section{margin:28px 0 40px;scroll-margin-top:20px}
.viewer{display:flex;align-items:center;flex-wrap:wrap;position:relative;gap:6px}
input{width:1px;height:1px;opacity:0;position:absolute}
label{background:#1b2e39;color:#dfeaed;border-radius:24px;font-size:.93rem;padding:8px 17px;cursor:pointer}
input:checked+label{background:#ffd08c;color:#101c21}
label:hover,input:focus-visible+label{outline:2px solid #82dbd2;outline-offset:2px}
.zoom{margin-left:auto;border:1px solid #548689;background:transparent;color:#93e3db}
input[type=checkbox]:checked+label{background:#80dfd0}
figure{display:none;width:100%;margin:10px 0 0}
.image{overflow:hidden;border-radius:8px;background:#030a0c}
.image img{display:block;width:100%;height:auto}
input[type=checkbox]:checked~figure img{transform:scale(4);image-rendering:pixelated}
<% modes.each_key do |mode| %>
input[value="<%= mode %>"]:checked~.<%= mode %>{display:block}
<% end %>
figcaption{font-size:.93rem;padding-top:9px;color:#b5cfd9}
.legend{padding:0 0 16px;margin-top:0;color:#91bebf}
table{width:100%;text-align:right;border-collapse:collapse;font-variant-numeric:tabular-nums}
td,th{padding:9px 10px;border-bottom:1px solid #283d48}
td:first-child,th:first-child{text-align:left}
.highlight{color:#92e9dc;background:#112c31}
.grid{display:grid;gap:28px;grid-template-columns:1fr 1fr}
.summary{margin:24px 0 10px;border-top:1px solid #314750;padding-top:32px}
.note{font-size:.92rem}
details{padding:10px 0}
summary{cursor:pointer;color:#ffc87c;margin-bottom:13px}
strong{font-weight:520;color:#ffcf89}
@media(max-width:760px){
  main{padding:0 16px 36px}.grid{display:block}
  header{gap:8px}nav{gap:12px}
  label{font-size:.8rem;padding:7px 11px}.zoom{margin-left:0}
  table{font-size:.86rem;margin-bottom:16px}
  th,td{padding:9px 5px}th{font-size:.65rem;letter-spacing:.03em}
  h1{margin-top:28px}
}
</style>
<main>
<header>
  <div class="heading">Tureal &nbsp; / &nbsp; <%= version %></div>
  <nav><a href="#orbit">Eclipse</a><a href="#market">Night Market</a><a href="#rift">Rift</a><a href="#edges">Edges</a><a href="#timing">Timing</a></nav>
</header>
<h1>Edges in motion</h1>
<p>Switch filters on a moving camera shot. Select <strong>4× detail</strong> to inspect individual pixels. The 25-sample view holds the scene still at the same instant.</p>
<% scenes.each_with_index do |(key, (name, stamp, w, h, origin, hint)), i| %>
<section id="<%= key %>">
  <div class="legend"><span>0<%= i+1 %> &nbsp; / &nbsp; <%= name %></span><span><%= w %> × <%= h %></span></div>
  <div class="viewer">
    <% modes.each do |mode, label| %>
      <input type="radio" name="<%= key %>" id="<%= key %>-<%= mode %>" value="<%= mode %>" <%= "checked" if mode == "Reconstructed" %>><label for="<%= key %>-<%= mode %>"><%= label %></label>
    <% end %>
    <input id="<%= key %>-zoom" type="checkbox"><label for="<%= key %>-zoom" class="zoom">4× detail</label>
    <% modes.each do |mode, label| %>
      <figure class="<%= mode %>">
        <div class="image"><img src="<%= png("build/#{key}-#{stamp}-#{mode}.png", w, h) %>" width="<%= w %>" height="<%= h %>" style="transform-origin:<%= origin %>" alt="<%= name %> · <%= label %>"></div>
        <figcaption><%= hint %></figcaption>
      </figure>
    <% end %>
  </div>
  <div class="grid summary">
    <div>
      <h3><%= name %> &nbsp; / &nbsp; 16 frames</h3>
      <% old = scores[key]["Previous"]; improved = scores[key]["Reconstructed"] %>
      <h2><%= "%.1f" % (100*(1-improved[0]/old[0])) %>% less color error</h2>
      <p>Compared with the previous temporal filter, error in the change between consecutive frames fell by <strong><%= "%.1f" % (100*(1-improved[1]/old[1])) %>%</strong>. Lower scores are closer to the reference.</p>
    </div>
    <table aria-label="<%= name %> error">
      <thead><tr><th>Filter</th><th>Color</th><th>Frame change</th></tr></thead>
      <% scores[key].each do |mode, row| %>
        <tr class="<%= "highlight" if mode == "Reconstructed" %>"><td><%= mode %></td><%= cells(row) %></tr>
      <% end %>
    </table>
  </div>
</section>
<% end %>
<section id="edges" class="grid summary">
  <div>
    <h3>04 &nbsp; / &nbsp; Controlled motion</h3>
    <h2>Behind a moving edge</h2>
    <p>Two diagonal panels travel 5.375 pixels per frame over a striped surface. The test checks both edges of a solid panel and a translucent one against a 49-sample reference.</p>
    <p>The exposed strip has just appeared. The swept strip has been visible for several frames. The background stays clear throughout the test.</p>
  </div>
  <table aria-label="Edge errors">
    <thead><tr><th>Region</th><th>Previous</th><th>New</th></tr></thead>
    <% edges.each do |label, a, b| %>
      <tr><td><%= label %></td><%= cells([a,b]) %></tr>
    <% end %>
  </table>
</section>
<section id="timing" class="summary">
  <h3>05 &nbsp; / &nbsp; Eclipse</h3>
  <h2>Frame time at 1080p</h2>
  <p>The table shows elapsed milliseconds per frame, including GPU completion. Each trial measures 128 frames per filter in alternating blocks. The reference renders and pixel readback run separately.</p>
  <table aria-label="Timing runs">
    <thead><tr><th>Filter</th><th>Run</th><th>p50</th><th>p95</th><th>Motion + AA</th></tr></thead>
    <% 3.times do |i| %>
      <% timings.each do |mode, rows| %>
        <tr class="<%= "highlight" if mode == "Reconstructed" %>"><td><%= mode %></td><td><%= i+1 %></td><%= cells(rows[i]) %></tr>
      <% end %>
    <% end %>
  </table>
  <p class="note">Motion vectors and temporal AA are timed together on 24 separate frames per trial with GPU waits around the pass. These readings include synchronization costs and can vary substantially.</p>
  <details open>
    <summary>Measurement notes</summary>
    <p>Each scene covers two eight-frame sequences with 12 warm-up frames per sequence. Color is the root mean square error of the displayed RGB channels on a scale of 0 to 255. Frame change compares consecutive RGB differences with the matching differences in the reference, across 14 frame pairs. This metric captures motion error as well as flicker.</p>
    <p>The reference integrates a 5 × 5 grid on the primary camera before bloom and display mapping. The game uses its normal display RGB materials. The other two scenes use linear HDR. Shadows and reflections keep their usual resolution. The controlled panel test uses a 7 × 7 grid. The spatial path applies the regular display filter to one sample. Both temporal paths also use that display filter.</p>
    <p>Release build · <%= ERB::Util.html_escape(ARGV[0] + " · ") if ARGV[0] %>offscreen, without display presentation or audio. Raw measurements are in the accompanying Reference folder.</p>
  </details>
</section>
</main>
</html>

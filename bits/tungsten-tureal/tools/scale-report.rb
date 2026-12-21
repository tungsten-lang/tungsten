#!/usr/bin/env ruby
# Keep short fixed-scale trials separate from the longer adaptive flight.
require_relative "study"
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Unknown version"
prefix = "build/Scale-#{version}"
bench = File.read("#{prefix}-benchmark.txt")
checks = File.read("#{prefix}-checks.txt")
chip = ERB::Util.html_escape(ARGV.fetch(0))
abort "Incomplete checks" unless ["PASS automatic scale", "PASS scaled motion", "PASS graphics panel",
  "PASS market-scale", "PASS eclipse-scale"].all? { |s| checks.include?(s) }

def row(name, *values)
  "<tr><td>#{name}</td>" + values.map { |v| "<td>#{v}</td>" }.join + "</tr>"
end

panels = []
quality = []
fixed = []
adaptive = []
sizes = []
paced = []
window = File.read("#{prefix}-window.txt")
scenes = {"Eclipse" => ["1920x1080", "1286 × 724", "Follow the fine gold arcs across the blue sphere."],
  "Market" => ["1440x900", "965 × 603", "Inspect the striped awnings and the edges of the quay."]}
scenes.each do |name, (size, raster, hint)|
  key = "#{name.downcase}-scale"
  modes = {"spatial" => "Spatial", "temporal" => "Temporal", "native" => "Native", "reference" => "Reference"}
  modes.each do |mode, label|
    description = {"spatial" => "#{raster} without history", "temporal" => "#{raster} with temporal reconstruction",
      "native" => "Native temporal AA", "reference" => "25 samples per output pixel"}.fetch(mode)
    panels << ["#{name} · #{label}", "build/#{key}-0-7-#{mode}", "#{description} at #{size.sub("x", " × ")} output. #{hint}"]
    next if mode == "reference"
    match = checks.match(/^#{key} #{mode} #{size} 16 frames RGB RMSE ([\d.]+), change RMSE ([\d.]+)$/)
    abort "Missing #{key} #{mode} measurements" unless match
    quality << row("#{name} · #{label}", *match.captures.map { |v| "%.2f" % v.to_f })
  end
  [100,75,67,0].each do |pct|
    [160,600].each do |n|
      next if n == 160 ? pct == 0 : ![100,0].include?(pct)
      trials = bench.scan(/^#{name} #{pct} #{n} frames, (\d+) over budget\n#{name} #{pct} frame median ([\d.]+) p95 ([\d.]+) worst frame ([\d.]+) ms$/)
      abort "Incomplete #{name} #{pct} trials" unless trials.size == (n == 160 ? 3 : 1)
      missed, p50, p95, peak = trials.transpose.map { |a| a.map(&:to_f).sort[a.size / 2] }
      values = ["#{name} · #{pct == 0 ? "Auto" : "#{pct}%"}", "%.2f" % p50, "%.2f" % p95]
      if n == 160
        fixed << row(*values, missed.to_i)
      else
        adaptive << row(*values, "%.2f" % peak, missed.to_i)
      end
    end
  end
  [100,0].each do |pct|
    result = window.match(/^#{name} #{pct} 600 frames, (\d+) over 18\.5 ms\n#{name} #{pct} mean ([\d.]+) ms, [\d.]+ intervals per second\n#{name} #{pct} frame median ([\d.]+) p95 ([\d.]+) worst frame ([\d.]+) ms$/)
    abort "Missing #{name} #{pct} windowed trial" unless result
    missed, *times = result.captures
    native = window[/^#{name} #{pct} (\d+) frames at 100 percent$/, 1].to_i
    paced << row("#{name} · #{pct == 0 ? "Auto" : "100%"}", *times.values_at(0,2).map { |t| "%.2f" % t.to_f }, native, missed)
  end
  frames = bench.scan(/^#{name} 0 (\d+) frames at (\d+) percent$/)
  abort "Missing scale counts" unless frames.sum { |n, _| n.to_i } == 600
  sizes << "#{name} spent " + frames.reverse.map { |n, p| "#{n} frames at #{p}%" }.join(", ") + "."
end
write_study(prefix, version, "The cost of a frame", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; IMAGE QUALITY</small>
<h2>What survives the move?</h2>
<p>Spatial and temporal use 67% of each dimension, about 45% of the pixels. Native uses temporal AA at full size. Switch views with the arrow keys and use 2.5× detail to hold a closer view.</p>
<p>Lower error is better. Color measures RGB root mean square error against a 25-sample reference. Change measures error in the difference between adjacent frames. Each scene covers two eight-frame moves and fourteen transitions in 8-bit color.</p></article>
<table><thead><tr><th>View</th><th>Color</th><th>Change</th></tr></thead>
<tbody><%= quality.join %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; FIXED SCALE</small><h2>Shading fewer pixels</h2>
<p>Compare the same camera path with temporal AA throughout. Each row gives the median result of three trials with 160 measured frames each. The order reverses halfway through each trial.</p>
<p>Times are milliseconds per frame. Late counts frames over 16.67 ms. The 95th percentile shows how long the slower frames take.</p></article>
<table><thead><tr><th>Scene</th><th>Median</th><th>p95</th><th>Late / 160</th></tr></thead>
<tbody><%= fixed.join %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; ADAPTIVE SCALE</small><h2>A longer flight</h2>
<p>Two 300-frame passes per setting. Auto starts at full resolution and adjusts the scene size while retaining the previous image at display size. Both output dimensions and text stay fixed.</p>
<p><%= sizes.join(" ") %></p></article>
<table><thead><tr><th>Scene</th><th>Median</th><th>p95</th><th>Worst</th><th>Late / 600</th></tr></thead>
<tbody><%= adaptive.join %></tbody></table></section>
<section><article><small>04 &nbsp; / &nbsp; WINDOW TIMING</small><h2>Holding a 60 Hz cadence</h2>
<p>The same long paths run in a hidden Mac window. Each interval includes the swap and the wait for the next frame. The driver can overlap rendering with other work. The offscreen trials above force all work to finish on every frame.</p>
<p>Native counts frames at full size out of 600. Late counts intervals over the controller’s 18.5 ms threshold to allow for small wake-up delays.</p></article>
<table><thead><tr><th>Scene</th><th>Mean</th><th>p95</th><th>Native</th><th>Late</th></tr></thead>
<tbody><%= paced.join %></tbody></table></section>
<footer><%= chip %> · Release build · OpenGL. Timings include driver and scheduling delays. A visible window and physical display can behave differently. See the Reference folder for raw timings and checks.</footer>

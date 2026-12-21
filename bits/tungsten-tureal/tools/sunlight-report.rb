#!/usr/bin/env ruby
require_relative "study"

# Keep the order of every pair. Each trial reverses which mode goes
# first on successive blocks. Ignore no recorded observations.
class SunlightProfile
  VIEWS = %w[voyage editor overview market].freeze

  def initialize(path, soft: false, overview: false, fenced: false)
    views = overview ? ["overview"] : VIEWS
    @groups = views.to_h { |view| [view, [[], []]] }
    rows = File.readlines(path, chomp: true)
    3.times do |trial|
      raise "Missing trial" unless rows.shift == "Trial #{trial+1}"
      @groups.each do |view, modes|
        (overview ? 12 : 6).times do |round|
          2.times do |phase|
            mode = (round+phase)%2
            16.times do
              row = rows.shift.split
              raise "Out of order" unless row.shift(4) == ["View", view, round.to_s, mode.to_s]
              raise "Expected full frame measurements" unless row.size == (fenced ? 12 : 9)
              wall, cpu = row.shift(2).map { |v| Float(v) }
              camera = fenced ? Float(row.pop(3).last) : nil
              counts = row.map { |v| Integer(v) }
              raise "Invalid measurement" unless [wall,cpu].all? { |v| v.positive? && v.finite? } && counts.min >= 0
              expected = (soft || mode == 1) && view != "overview"
              raise "Unexpected index path" unless counts.last(2).all? { |v| expected ? v.positive? : v.zero? }
              raise "Excess reuse" if counts.last > 3*counts.first
              modes[mode] << [wall,cpu,*counts,camera]
            end
          end
        end
      end
    end
    raise "Unexpected extra rows" unless rows.empty?
    @groups.each_value do |a,b|
      a.zip(b).each do |x,y|
        raise "Different geometry" unless x[2,4] == y[2,4]
      end
    end
  end

  def percentile(samples, fraction = 0.5)
    samples.sort[(samples.size*fraction).ceil-1]
  end

  def timings(labels)
    @groups.flat_map do |view, modes|
      modes.each_with_index.map do |samples,i|
        wall,cpu = samples.transpose
        ["#{view.capitalize} #{labels[i]}", percentile(wall), percentile(wall,0.95),
          percentile(cpu), wall.count { |ms| ms > 1000.0/30 }]
      end
    end
  end

  def overview_rows(fenced)
    @groups.fetch("overview").each_with_index.map do |samples,i|
      values = samples.map { |r| fenced ? r.last : r.first }
      label = fenced ? "Camera" : "Frame"
      ["#{label} #{i.zero? ? "scan" : "packed"}", percentile(values), percentile(values,0.95)]
    end
  end

  def pairs
    @groups.map do |view,(a,b)|
      delta = a.zip(b).map { |x,y| y.first-x.first }
      [view.capitalize, delta.count(&:negative?), percentile(delta), percentile(b.map { |row| row[8] })]
    end
  end
end

def cells(rows)
  rows.map do |row|
    "<tr>" + row.map { |v| "<td>#{v.is_a?(Float) ? "%.2f" % v : v}</td>" }.join + "</tr>"
  end.join
end

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Sunlight-#{version}"
chip = ERB::Util.html_escape(ARGV.fetch(0))
checks = File.read("#{prefix}-checks.txt")
["PASS Sunlight 540", "PASS shadow contact", "PASS all 270 pairs", "PASS sun, planar reflection"].each do |message|
  abort "Missing #{message}" unless checks.include?(message)
end
contact, raised = %w[contact raised].map { |name| Integer(checks[/^#{name} (\d+) partial pixels/, 1]) }
base = SunlightProfile.new("#{prefix}-shading.txt", soft: false)
optional = SunlightProfile.new("#{prefix}-soft.txt", soft: true)
water = SunlightProfile.new("#{prefix}-water.txt", overview: true).overview_rows(false)
water += SunlightProfile.new("#{prefix}-fenced.txt", overview: true, fenced: true).overview_rows(true)
frames = base.timings(%w[base fast])
filters = optional.timings(%w[fixed soft])
File.open("#{prefix}-benchmark.txt", "w") do |out|
  out.puts "#{ARGV.first} / 1440 x 900 / release / offscreen / 288 frames per mode per view"
  out.puts "Base and fast compare original and optimized submission with fixed filtering."
  out.puts "Fixed and soft compare filtering on optimized submission in a separate run."
  out.puts "View  p50 ms  p95 ms  CPU ms  over 33.33 ms"
  [frames,filters,base.pairs,water].each_with_index do |rows,i|
    out.puts "Overview water only. 576 samples per mode. Camera has forced GPU completion. p50 ms  p95 ms" if i == 3
    out.puts "View  fast wins  median paired change ms  shared corners" if i == 2
    rows.each { |row| out.puts row.map { |v| v.is_a?(Float) ? "%.2f" % v : v }.join("  ") }
  end
end
panels = [
  ["West light", "sunlight-90", "The same sun map feeds both sides. Watch where the shadow of the roof reaches the grass."],
  ["West fixed", "sunlight-fixed-90", "A fixed 3 by 3 shadow filter at every distance from the caster."],
  ["West soft", "sunlight-soft-90", "Contact hardening on the lighthouse, the roof, the cliff and the water."],
  ["West mask", "sunlight-visibility-90", "The visibility view isolates the shape of the shadows. White receives direct sunlight."],
  ["Pine ridge", "sunlight-270", "Look below the canopy. The filter grows wider as a branch rises above the ground."],
  ["Pine fixed", "sunlight-fixed-270", "The lowest branches and the highest branches receive the same filter width."],
  ["Pine soft", "sunlight-soft-270", "Compare the base of each tree with the tip of its shadow."],
  ["Channel", "sunlight-450", "Low light at South channel. The shared vertex count comes from the actual sun draw."]
].map { |label,file,caption| [label, "build/#{file}", caption] }
write_study(prefix, version, "Sunlight on Glass Strait", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; FRAME TIME</small><h2>Did the renderer get faster?</h2>
<p>Base uses the original sun geometry and a 25-cell shoreline scan. Fast shares sun vertices and reads a packed shoreline lookup. Both use the fixed filter. CPU measures active time on the main thread. p50 and p95 include GPU completion and the interface. All times are in milliseconds.</p>
<p>Each row covers 288 frames from three runs at 1440 × 900 on <%= chip %>. These are offscreen measurements. The final column counts frames slower than 30 fps.</p></article>
<table><thead><tr><th>View</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= cells(frames) %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; WORK SAVED</small><h2>How often did Fast win?</h2>
<p>Two players ran the same animation with identical triangle and draw counts. Each trial alternated the order of six 18-frame blocks, dropping the first two frames of each block. A negative median change favors Fast. Shared counts repeated corners redirected to an existing vertex. The overview already draws two packed layers and keeps their original sun path.</p></article>
<table><thead><tr><th>View</th><th>Wins / 288</th><th>Change, ms</th><th>Shared</th></tr></thead><tbody><%= cells(base.pairs) %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; SOFT SUNLIGHT</small><h2>What does the filter cost?</h2>
<p>A separate trial compares fixed and soft shadows with both optimizations enabled. Raising the test objects from 0.1 to 2.5 units increased partially shadowed pixels from <%= contact %> to <%= raised %>. A bounded search estimates the average blocker distance. At large separations the blur stops growing.</p>
<p>In Sunlight, press Space to pause, Tab to compare filters, V to isolate shadow visibility and H to hide the overlay. Enable Soft sunlight under Graphics in the game or editor.</p></article>
<table><thead><tr><th>View</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= cells(filters) %></tbody></table></section>

<section><article><small>04 &nbsp; / &nbsp; OVERVIEW</small><h2>Does packing the shoreline help?</h2>
<p>The overview took longer with packing in the main run. A separate overview-only check timed 576 more pairs of frames. The first two rows show full frames. The last two time the camera pass in a separate run with forced GPU waits between stages. The packed lookup reduces texture reads but adds decoding work. The timing results vary across runs.</p></article>
<table><thead><tr><th>Measurement</th><th>p50 ms</th><th>p95 ms</th></tr></thead><tbody><%= cells(water) %></tbody></table></section>

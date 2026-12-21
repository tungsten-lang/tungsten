#!/usr/bin/env ruby
require_relative "study"

# Read in execution order. A missing or duplicated frame changes the next
# expected prefix, including at the order reversal between paired blocks.
class HeadlandsProfile
  VIEWS = {"voyage" => "Voyage", "editor" => "Editor", "overview" => "Overview", "market" => "Market"}.freeze
  attr_reader :groups, :first

  def initialize(path)
    @groups = VIEWS.keys.to_h { |key| [key, [[], []]] }
    @first = [[], []]
    @lines = File.readlines(path, chomp: true)
    3.times do |trial|
      raise "Trial order" unless @lines.shift == "Trial #{trial+1}"
      @groups.each do |scene, modes|
        6.times do |round|
          2.times do |phase|
            mode = (round+phase)%2
            if scene == "overview"
              row = read_frame("First #{round} #{mode}", 3)
              raise "Packing budget" unless mode.zero? ? row.last.zero? : row.last.between?(1, 8*1024*1024)
              @first[mode] << row
            end
            16.times do
              row = read_frame("View #{scene} #{round} #{mode}", 7)
              raise "Draw counters" unless row[2,4].all?(&:positive?) && row[6].between?(0, row[5])
              raise "State reuse" if mode.zero? && row.last.positive?
              modes[mode] << row
            end
          end
        end
        modes.first.zip(modes.last).each do |a, b|
          raise "More geometry" if (2..5).any? { |i| b[i] > a[i] }
          next unless scene == "overview"
          raise "Changed detail or too many calls" unless a[2,3] == b[2,3] && 3*b[5] < a[5]
        end
      end
    end
    raise "Extra samples" unless @lines.empty?
  end

  def read_frame(prefix, count)
    line = @lines.shift
    raise "Expected #{prefix}" unless line&.start_with?("#{prefix} ")
    data = line.delete_prefix("#{prefix} ").split
    raise "Expected #{count} counters" unless data.size == count
    wall, cpu = data.shift(2).map { |v| Float(v) }
    raise "Invalid interval" unless [wall, cpu].all? { |v| v.finite? && v.positive? }
    [wall, cpu, *data.map { |v| Integer(v, 10) }]
  end

  def median(values)
    sorted = values.sort
    (sorted[(sorted.size-1)/2]+sorted[sorted.size/2])/2.0
  end

  def timings(rows)
    wall, cpu = rows.transpose
    [median(wall), wall.sort[(wall.size*0.95).ceil-1], median(cpu), wall.count { |t| t > 1000.0/30 }]
  end

  def timing_rows
    @groups.merge("first" => @first).flat_map do |key, modes|
      modes.each_with_index.map do |rows, i|
        ["#{VIEWS.fetch(key, "First")} / #{i.zero? ? "Base" : "Fine"}", *timings(rows)]
      end
    end
  end

  def geometry_rows
    @groups.flat_map do |scene, modes|
      modes.each_with_index.map do |rows, i|
        sun, water, camera, calls, reused = rows.transpose.drop(2).map { |column| median(column).round }
        ["#{VIEWS.fetch(scene)} / #{i.zero? ? "Base" : "Fine"}", camera, water, sun, calls, reused]
      end
    end
  end

  def pairs
    @groups.map do |scene, (base, fine)|
      diffs = fine.zip(base).map { |a, b| a.first-b.first }
      [VIEWS.fetch(scene), "#{diffs.count(&:negative?)}/#{diffs.size}", median(diffs)]
    end
  end
end

def table(rows)
  rows.map do |row|
    "<tr>" + row.map { |v| "<td>#{v.is_a?(Float) ? "%.2f" % v : v}</td>" }.join + "</tr>"
  end.join
end

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Headlands-#{version}"
chip = ERB::Util.html_escape(ARGV.fetch(0))
profile = HeadlandsProfile.new("#{prefix}-frames.txt")
File.open("#{prefix}-benchmark.txt", "w") do |out|
  out.puts "Frame times in ms. Each view has 288 samples per path. First includes packing, 18 samples per path."
  out.puts "View  p50  p95  CPU  over33"
  profile.timing_rows.each { |label,*row| out.puts "%s  %.2f  %.2f  %.2f  %d" % [label,*row] }
  out.puts "View  camera  mirror  sun  calls  reused"
  profile.geometry_rows.each { |row| out.puts row.join("  ") }
  out.puts "View  faster frames  median change in ms"
  profile.pairs.each { |row| out.puts "%s  %s  %+.2f" % row }
end
checks = File.read("#{prefix}-checks.txt")
["PASS Headlands 540 frames", "PASS all 270 pairs", "PASS sun, planar reflection", "PASS 12 edits", "PASS identical image"].each do |phrase|
  abort "Missing #{phrase}" unless checks.include?(phrase)
end
panels = [
  ["West light", "headlands-433", "Cell culling at the west light. Green cells reached the camera pass. Blue shows additional cells sent to the reflection. Gold shows the remaining sun casters. The outline is the sea-level camera footprint."],
  ["West before", "headlands-163", "Whole sectors at the same instant. The four bars on the second lap compare against this view. The passes can submit cells obscured by other objects."],
  ["Full chart", "headlands-297", "Over Glass Strait, the visible terrain fits in two material layers plus the original draws for sectors separated by scenery. The triangle count stays the same."],
  ["Chart before", "headlands-27", "The original chart sends one command for each visible ground or prop mesh in each pass. The sun, reflection and camera share the same terrain."],
  ["Dusk", "headlands-494", "Low sunlight reaches beyond the camera footprint. The renderer keeps off-camera casters. Look at the gold cells on the chart."],
  ["Dusk before", "headlands-224", "The same lantern and shore at dusk with whole sectors. The panels report submitted geometry, including scenery outside the chart overlay."],
  ["Editor", "views-detail", "F3 shows the number of draws that reused shader and transform bindings this frame. This editor is using close terrain."],
  ["Editor chart", "views-packed", "When zoomed out, F3 shows the extra vertex memory used to reduce draws. The editor retains the original meshes for future changes."]
].map { |label, image, caption| [label, "build/#{image}", caption] }
write_study(prefix, version, "Headlands on Glass Strait", panels, ERB.new(DATA.read).result(binding), zoom: true)
__END__
<section><article><small>01 &nbsp; / &nbsp; FRAME TIME</small><h2>How long did a frame take?</h2>
<p>Base draws whole sectors. Fine selects individual cells and packs the overview. Each row covers 288 frames. p50 is the median, p95 is the slow end and CPU is median active time on the main thread. Times are milliseconds. The last column counts frames above 33.33 ms.</p>
<p>Voyage, Editor and Overview use Glass Strait. Market uses the Night Market editor. All four include the interface and wait for the GPU.</p></article>
<table><thead><tr><th>View</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= table(profile.timing_rows.first(8)) %></tbody></table></section>
<section><article><small>02 &nbsp; / &nbsp; SUBMISSION</small><h2>What changed?</h2>
<p>Median triangle counts for the main camera, water reflection and sun. Calls adds the draw counts from those passes. The overview still needs the whole island chain. Packing makes it possible to submit the same triangles with fewer calls.</p></article>
<table><thead><tr><th>View</th><th>Camera</th><th>Water</th><th>Sun</th><th>Calls</th></tr></thead><tbody><%= table(profile.geometry_rows.map { |r| r.first(5) }) %></tbody></table></section>
<section><article><small>03 &nbsp; / &nbsp; PAIRS</small><h2>How often was Fine faster?</h2>
<p>Three trials each used two independent players at the same simulation tick. Every trial alternated the order of six pairs of 18-frame blocks. The first two frames of each block are excluded from steady times. A negative difference means Fine was faster.</p></article>
<table><thead><tr><th>View</th><th>Faster</th><th>Median change, ms</th></tr></thead><tbody><%= table(profile.pairs) %></tbody></table></section>
<section><article><small>04 &nbsp; / &nbsp; FIRST FRAME</small><h2>Building the overview</h2>
<p>These 18 first frames per mode include assembly and upload in Fine. Each block starts with an active scene and no packed copy. This measures rebuilding the draw buffers on a loaded chart. Startup and loading from disk are excluded.</p></article>
<table><thead><tr><th>View</th><th>p50</th><th>p95</th><th>CPU</th><th>&gt;33</th></tr></thead><tbody><%= table(profile.timing_rows.last(2)) %></tbody></table></section>
<footer><%= chip %> · 1440 × 900 · Release OpenGL · Offscreen with no display pacing, physical input or audio. The separate 30 fps film uses two light bounces and a scripted camera. All 270 clean views matched byte for byte in a separate lockstep replay. A second test compared full sun, HDR reflection, camera, motion and resolved pixels.</footer>

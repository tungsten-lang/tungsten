#!/usr/bin/env ruby
require "cgi"
require_relative "study"

abort "Pass the prefix of the paired meadow logs and optionally a round count" unless (1..2).cover?(ARGV.size)
trials = Integer(ARGV.fetch(1, "2"))
abort "Use pairs of alternating rounds" unless trials.positive? && trials.even?
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Breeze-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
conditions = ENV.fetch("TUREAL_BENCH_CONDITIONS", "").strip
views = %w[Planting Mill Dusk]

def quantile(values, q = 0.5)
  values.sort[(q * values.size).ceil - 1]
end

def row(*cells)
  "<tr>" + cells.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join + "</tr>"
end

def table(heads, rows)
  "<table><thead><tr>" + heads.map { |name| "<th>#{name}</th>" }.join +
    "</tr></thead><tbody>#{rows.join}</tbody></table>"
end

# Match the cameras and alternating order, including the reverse round.
def round(file, trial, fenced, raw)
  abort "Missing timing log #{file}" unless File.file?(file)
  lines = File.readlines(file, chomp: true)
  name = fenced ? "VelocityPass" : "Velocity"
  entries = lines.grep(/^#{name} /)
  victory = "PASS Windward, 144 paired frames through planting, breeze and dusk with equal geometry and stereo mix"
  abort "Incomplete #{file}" unless lines.include?(victory) && entries.size == 288
  raw.push("Round #{trial+1}", *entries, victory)
  entries.each_slice(2).with_index.map do |pair, n|
    clip, frame = n.divmod(48)
    rows = pair.each_with_index.map do |line, k|
      _, id, i, side, *metrics = line.split
      expected = [clip, [224,391,593][clip] + frame, (trial+n+k)%2].map(&:to_s)
      abort "Unexpected camera #{line}" unless [id, i, side] == expected && metrics.size == 11
      data = metrics.each_with_index.map { |v, j| [0,1,2,4,5].include?(j) ? Float(v) : Integer(v) }
      wall, cpu, wait, calls, submit, finish = data
      abort "Invalid metrics #{line}" unless data.all? { |v| v.finite? && v >= 0 } &&
        cpu.positive? && wall >= wait && wall >= finish && calls.positive? &&
        (fenced ? (submit.positive? && finish >= submit) : (submit.zero? && finish.zero?))
      data
    end
    rows.reverse! if (n+trial).odd?
    a, b = rows
    abort "Scene mismatch #{file} #{n}" unless a.drop(6) == b.drop(6)
    abort "Invalid grouping #{file} #{n}" unless a[3] == a.last && b[3] < a[3] && b[3] * 128 >= a[3]
    rows
  end
end

raw = ["Velocity or VelocityPass clip frame batched frame_ms thread_ms final_wait_ms calls submission_ms completion_ms triangles casters color_calls shadow_calls ungrouped"]
report = ["Breeze / Tureal #{version} / #{machine}", "Windward, release, 1440 x 900 offscreen. #{trials} rounds of 48 paired frames per view and clock. Times in ms."]
report << conditions unless conditions.empty?
runs = %w[bench passes].map do |mode|
  trials.times.map { |trial| round("#{ARGV[0]}-#{mode}-#{trial+1}.log", trial, mode == "passes", raw) }
end
counts = runs.flatten(1).map { |run| run.map { |pair| pair.map { |r| [r[3], *r.drop(6)] } } }
abort "Camera, geometry or draw counts changed between runs" unless counts.uniq.size == 1
frames, passes, cpu, paired, rounds = [], [], [], [], []
views.each_with_index do |view, i|
  normal, fenced = runs.map { |group| group.flat_map { |trial| trial.slice(i*48,48) } }
  frame_stats = normal.transpose.flat_map do |samples|
    wall = samples.map(&:first)
    [quantile(wall), quantile(wall, 0.95)]
  end
  stage = fenced.transpose.map do |samples|
    columns = samples.transpose
    [quantile(columns[3]), quantile(columns[4]), quantile(columns[5]), quantile(columns[5], 0.95)]
  end
  times = normal.transpose.flat_map do |samples|
    columns = samples.transpose
    [quantile(columns[1]), quantile(columns[2])]
  end
  frames << row(view, *frame_stats)
  cpu << row(view, *times)
  deltas = normal.map { |a, b| b.first-a.first }
  slow = normal.transpose.map { |side| side.count { |s| s.first > 1000.0/30 } }
  paired << row(view, "#{deltas.count(&:negative?)}/#{deltas.size}", quantile(deltas), *slow)
  report << format("%-8s frame single p50/p95 %.2f %.2f   batched %.2f %.2f", view, *frame_stats)
  report << format("         thread and final wait, single %.2f %.2f   batched %.2f %.2f", *times)
  report << format("         %d of %d faster   paired median %+.2f   above 33.33 ms %d -> %d", deltas.count(&:negative?), deltas.size, quantile(deltas), *slow)
  runs.first.each_with_index do |trial, r|
    times = trial.slice(i*48,48).transpose.flat_map do |samples|
      wall = samples.map(&:first)
      [quantile(wall), quantile(wall, 0.95)]
    end
    rounds << row("#{view} #{r+1}", *times)
    report << format("         round %d single p50/p95 %.2f %.2f   batched %.2f %.2f", r+1, *times)
  end
  stage.each_with_index do |values, side|
    label = side.zero? ? "Single" : "Batch"
    passes << row("#{view} #{label}", *values)
    report << format("         %-6s %4d draws   submit %.3f   complete p50/p95 %.3f %.3f", label, *values)
  end
end
report << "Frame includes two simulation and stereo ticks, scene rendering and GPU completion. Pass timings use separate runs with glFinish before and after motion replay. No display or input."
abort "Run the GPU comparisons first" unless File.file?("#{prefix}-checks.txt")
checks = File.read("#{prefix}-checks.txt")
quality = checks.scan(/^Windward (\d+) changed RGB components, (\d+) above one step, peak (\d+), max per frame (\d+), max RMS ([\d.]+)\nMotion (\d+) changed components, shared max ([\d.]+) \/ ([\d.]+) px, (\d+) depth steps, (\d+) holes filled\nPASS shared motion/).last
abort "Missing continuous motion comparison" unless quality && checks.include?("PASS Windward, 144 paired frames") && checks.include?("PASS Breeze, scripted")
channels, above, peak, per_frame, rms, _, x, y, depth, filled = quality
accuracy = "Across 144 pairs at full resolution, #{channels} RGB channels changed and #{above} moved by more than one step. The largest change was #{peak} on a 0–255 scale. At most #{per_frame} channels differed per frame. The highest frame root mean square error was #{format('%.4f', rms)}."
motion = "Where both paths wrote motion, the largest difference was #{format('%.4f', x)} pixels horizontally and #{format('%.4f', y)} vertically. Depth differed by up to #{depth} half-precision #{depth == "1" ? "step" : "steps"}. Grouping preserved all previously covered pixels and filled #{filled} isolated #{filled == "1" ? "hole" : "holes"}."
report.push(accuracy, motion)
File.write("#{prefix}-frames.txt", raw.join("\n") + "\n")
File.write("#{prefix}-benchmark.txt", report.join("\n") + "\n")
puts report

panels = [
  ["The mill", "build/breeze-278", "Arrows show the direction of travel. Teal moves right, orange moves left. Long arrows indicate faster movement. The blade crosses flowers that sway much more slowly."],
  ["Single", "build/breeze-90", "The camera is still. Each moving submission has its own draw. Compare the counter with the next frame from the same camera."],
  ["Batched", "build/breeze-131", "The breeze continues. Adjacent instances with compatible meshes and materials share a draw, each with its own pair of transforms."],
  ["Dusk", "build/breeze-456", "The sun and lamps change the lighting. Only geometry writes object vectors, so light moving across a stationary surface stays dark in this view."],
  ["Harbor", "build/breeze-496", "The wipe reveals the finished frame. The overlay reads the motion field after temporal accumulation and leaves the stored history untouched."],
  ["Editor", "build/breeze-editor", "In Enhanced mode with Temporal AA enabled, press F3 and then K in the editor. The motion row counts submissions before grouping and draws issued."],
]
measurements = <<~HTML
  <section><article><small>01 &nbsp; / &nbsp; OBJECT MOTION</small><h2>What did grouping save?</h2>
  <p>Each batch shares a mesh and holds up to 128 current and previous transforms. A still object can also move on screen as the camera turns. The temporal shader handles that camera motion separately.</p>
  <p>These measurements replay three moving shots from Windward. Each row covers #{48*trials} frames. Draws, submission and completion are medians. The last column gives the 95th percentile for completion. Times are in milliseconds.</p></article>
  #{table(%w[View Draws Submit Done p95], passes)}</section>
  <section><article><small>02 &nbsp; / &nbsp; WHOLE FRAME</small><h2>How does the game run?</h2>
  <p>Two players made the same three edits with captions hidden. Each of the #{trials} rounds has nine warmup frames per shot followed by 48 frames with the players alternating who goes first.</p>
  <p>Frame time includes two simulation ticks, the stereo mix and offscreen GPU completion. Single and Batch are medians. Each p95 belongs to the column on its left.</p></article>
  #{table(%w[View Single p95 Batch p95], frames)}</section>
  <section><article><small>03 &nbsp; / &nbsp; FRAME PACING</small><h2>How often was it faster?</h2>
  <p>Wins count pairs in which batching finished sooner. Change gives the median paired difference in milliseconds. Negative values favor batching. The last two columns count frames over 33.33 ms.</p></article>
  #{table(%w[View Wins Change Single Batch], paired)}</section>
  <section><article><small>04 &nbsp; / &nbsp; THREAD AND DRIVER</small><h2>Where was the time spent?</h2>
  <p>CPU measures active render thread time. Wait measures the last GPU wait. Both are medians in milliseconds. Driver stalls can also occur during submission.</p>
  <p>The motion table uses separate runs with waits before and after that pass. These extra waits would disturb whole-frame timing.</p></article>
  #{table(["View","CPU 1","Wait 1","CPU B","Wait B"],cpu)}</section>
  <section><article><small>05 &nbsp; / &nbsp; REPEATABILITY</small><h2>How much did the runs vary?</h2>
  <p>Every row covers the same 48 frames of a shot with individual and grouped motion draws. Even rounds reverse which player goes first on each frame. Times are medians and 95th percentiles in milliseconds.</p>
  <p>#{CGI.escapeHTML(conditions)}</p></article>
  #{table(%w[Round Single p95 Batch p95], rounds)}</section>
  <section><article><small>06 &nbsp; / &nbsp; IMAGE CHECK</small><h2>Did any pixels change?</h2>
  <p>#{accuracy}</p></article><article><p>#{motion}</p>
  <p>The comparison also checks every camera, reflection and sun sample before temporal filtering. Geometry counts and the stereo mixes agree. These checks run separately from the timing trials.</p></article></section>
  <footer>Release build on #{CGI.escapeHTML(machine)} at 1440 × 900. In the thread table 1 denotes individual draws and B denotes batches. The test excludes live input and display presentation.</footer>
HTML
write_study(prefix, version, "Breeze over Windward", panels, measurements, zoom: true)

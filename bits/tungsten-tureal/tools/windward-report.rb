#!/usr/bin/env ruby
# Each argument is a prefix, followed on disk by -MODE-TRIAL.log.
require "cgi"
require_relative "study"

abort "Pass the common prefix of the transfer logs and the round count, optionally the window and meadow prefixes" unless (2..4).cover?(ARGV.size)
rounds = Integer(ARGV[1])
abort "Run pairs of forward and reverse rounds" unless rounds.positive? && rounds.even?
route = File.read("tests/strait.route").split.map { |s| Integer(s) }
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Windward-#{version}"
machine = CGI.escapeHTML(ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine"))
conditions = ENV.fetch("TUREAL_BENCH_CONDITIONS", "").strip

def quantile(values, q = 0.5)
  values.sort[(values.size * q).ceil - 1]
end

def row(*cells)
  "<tr>" + cells.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join + "</tr>"
end

def samples(file, mode, trial, route, raw, window: false)
  lines = File.readlines(file, chomp: true)
  records = lines.grep(/^Transfer /)
  abort "Unexpected sample count in #{file}" unless records.size == route.size * 2
  victory = "PASS #{mode} #{route.size} paired orders, active planner, streamed terrain, matching audio and safe return"
  abort "Incomplete voyage in #{file}" unless lines.include?(victory)
  raw.push("Trial #{trial + 1}", *records, victory)
  records.each_slice(2).with_index.map do |pair, j|
    rows = pair.each_with_index.map do |line, k|
      _, test, step, command, side, *metrics = line.split
      expected = [mode, j.to_s, route[j].to_s, ((j + k + trial) % 2).to_s]
      abort "Unexpected order #{line}" unless [test, step, command, side] == expected && metrics.size == 18
      times = metrics.shift(4).map { |s| Float(s) }
      wait = times[3]
      abort "Wrong renderer in #{file}" unless window ? wait == -1 : wait >= 0
      abort "Invalid time #{line}" unless times.all?(&:finite?) && times[0].positive? &&
        times[1] >= 0 && times[2] >= 0 && times[1] + [wait, 0].max <= times[0] + 0.001
      counts = metrics.map { |s| Integer(s) }
      abort "Negative counter #{line}" if counts.any?(&:negative?)
      times + counts
    end
    rows.reverse! if (j + trial).odd?
    base, changed = rows
    abort "Geometry or resize mismatch #{file} at #{j}" unless base.drop(11) == changed.drop(11)
    abort "Unexpected baseline #{file}" unless base[4,4].all?(&:zero?) && base[10].zero?
    abort "Patch accounting #{file}" unless base[8] == changed[8] + changed[10] && changed[9] <= base[9]
    abort "Terrain changed #{file}" if mode == "instances" && changed[8,3] != base[8,3]
    abort "Transforms changed #{file}" if mode == "terrain" && changed[4,4] != base[4,4]
    rows
  end
end

raw = ["Transfer mode order_index command enabled frame_ms order_ms thread_ms finish_ms hits writes matrix_B wraps patch_writes patch_B skips resizes rebuilt triangles casters submitted calls shadow_calls"]
report = ["Windward / Tureal #{version} / #{machine}", "1440 x 900 offscreen, release, Glass Strait, #{rounds} paired rounds, #{route.size} orders per player and round.",
  "Mode          Side   Orders  Frame p50    p95   Order p50   CPU p50   Finish p50    Over 33.33 ms"]
timing, traffic, pacing, trials = [], [], [], []
details = []
{"instances" => "Lists", "terrain" => "Terrain", "both" => "Both"}.each do |mode, label|
  runs = rounds.times.map { |r| samples("#{ARGV[0]}-#{mode}-#{r+1}.log", mode, r, route, raw) }
  pairs = runs.flatten(1)
  totals = runs.map { |run| run.transpose.map { |side| side.transpose.drop(4).map(&:sum) } }
  abort "Different work across rounds of #{mode}" unless totals.uniq.size == 1
  base, current = totals.first
  abort "Missing reuse" if mode != "terrain" && current[0].zero?
  abort "Missing skips" if mode != "instances" && current[6].zero?
  players = pairs.transpose
  over = players.map { |rows| rows.count { |v| v.first > 1000.0 / 30 } }
  players.each_with_index do |rows, i|
    side = i.zero? ? "Base" : "On"
    wall, order, cpu, finish = rows.transpose
    values = [quantile(wall), quantile(wall, 0.95), quantile(order), quantile(cpu), quantile(finish)]
    report << format("%-13s %-5s %7d %10.2f %6.2f %11.2f %9.2f %12.2f %16d", mode, side, rows.size, *values, over[i])
    timing << row("#{label} #{side}", *values)
  end
  changes = pairs.map { |a, b| b.first - a.first }
  wins = changes.count(&:negative?)
  pacing << row(label, "#{wins}/#{pairs.size}", quantile(changes), *over)
  traffic << row(label, current[0], current[1], current[4], current[6], current[5] / 1e6)
  details << format("%s faster on %d/%d orders, median paired change %+.2f ms", mode, wins, pairs.size, quantile(changes))
  details << "#{mode} per run, #{current[0]} list hits, #{current[1]} writes, #{current[2]} B, #{current[3]} wraps"
  details << "Terrain writes #{base[4]} -> #{current[4]}, #{base[5]} -> #{current[5]} B, #{current[6]} skipped and #{current[7]} resized"
  runs.each_with_index do |run, i|
    values = run.transpose.flat_map { |rows| t = rows.map(&:first); [quantile(t), quantile(t, 0.95)] }
    trials << row("#{i+1} · #{label}", *values)
    details << format("Round %d %-10s frame base p50/p95 %.2f %.2f   enabled %.2f %.2f", i+1, mode, *values)
  end
end
report.insert(2, conditions) unless conditions.empty?
report.concat(details)
report << "All times in ms. Order through GPU completion includes HUD, planner and offline audio. Camera setup and movement between samples are excluded."
report << "CPU measures the render thread. Finish measures only the final glFinish wait. No presentation or input."
window_study = ""
if ARGV[2] && ARGV[2] != "-"
  raw << "Hidden window / swap and frame limiter / finish_ms is -1"
  runs = 2.times.map { |i| samples("#{ARGV[2]}-#{i+1}.log", "both", i, route, raw, window: true) }
  report << "Hidden window with swap and 60 Hz limiter, two more paired voyages. No explicit GPU completion wait."
  window_rows = runs.flatten(1).transpose.each_with_index.map do |rows, i|
    side = i.zero? ? "Base" : "Both"
    wall, order, cpu = rows.transpose
    values = [quantile(wall), quantile(wall, 0.95), quantile(order), quantile(cpu), wall.count { |v| v > 1000.0 / 30 }]
    report << format("%s %d frames, median %.2f p95 %.2f, order %.2f, CPU %.2f, over 33.33 ms %d", side, rows.size, *values)
    row(side, *values)
  end
  window_study = <<~HTML
    <section><article><small>05 &nbsp; / &nbsp; PACED WINDOW</small><h2>What changes with a swap?</h2>
    <p>Two more voyages per player used a hidden macOS window with a 60 Hz limiter. This clock includes the buffer swap. The renderer can queue GPU work across frames, so compare these rows only with each other.</p>
    <p>Times are medians in milliseconds except for frame p95. Over counts frames above 33.33 ms out of #{route.size * 2}. A hidden window cannot measure visible latency.</p></article>
    <table><thead><tr><th>Test</th><th>Frame</th><th>p95</th><th>Order</th><th>CPU</th><th>Over</th></tr></thead><tbody>#{window_rows.join}</tbody></table></section>
  HTML
end
meadow = ""
if ARGV[3]
  raw << "Meadow clip frame enabled wall_ms cpu_ms finish_ms hits sent submitted casters calls shadow_calls moving"
  groups = Array.new(3) { [] }
  2.times do |trial|
    file = "#{ARGV[3]}-#{trial+1}.log"
    lines = File.readlines(file, chomp: true)
    records = lines.grep(/^Meadow /)
    success = lines.grep(/^PASS Windward, 144 paired frames/)
    abort "Incomplete meadow trial #{file}" unless records.size == 288 && success.size == 1
    raw.push("Trial #{trial+1}", *records, *success)
    records.each_slice(2).with_index do |pair, n|
      clip, frame = n.divmod(48)
      samples = pair.each_with_index.map do |line, k|
        _, id, time, side, *metrics = line.split
        expected = [clip, [224,391,593][clip] + frame, (trial+n+k)%2].map(&:to_s)
        abort "Unexpected camera #{line}" unless [id, time, side] == expected && metrics.size == 10
        times = metrics.shift(3).map { |v| Float(v) }
        counts = metrics.map { |v| Integer(v) }
        abort "Unexpected counters #{line}" unless times.all? { |v| v.finite? && v >= 0 } &&
          times.first >= times.last && counts.none?(&:negative?)
        times + counts
      end
      samples.reverse! if (trial + n).odd?
      a, b = samples
      abort "Changed scene #{n}" unless a.drop(5) == b.drop(5) && a[3,2] == [0,0]
      groups[clip] << samples
    end
  end
  report << "Windward, two 48-frame passes per view after nine warmup frames. Offscreen, full animation and offline mix, captions hidden."
  rows = []
  groups.each_with_index do |pairs, i|
    name = %w[Planting Breeze Dusk][i]
    values = pairs.transpose.flat_map do |frames|
      wall = frames.map(&:first)
      [quantile(wall), quantile(wall, 0.95)]
    end
    hits, sent = pairs.map(&:last).transpose[3,2].map(&:sum)
    abort "No matrix traffic" unless hits + sent > 0
    rate = 100.0 * hits / (hits + sent)
    rows << row(name, *values, "#{rate.round}%")
    report << format("%-9s frame base p50/p95 %.2f %.2f   cached %.2f %.2f   %d hits, %d writes", name, *values, hits, sent)
  end
  meadow = <<~HTML
    <section><article><small>WINDWARD &nbsp; / &nbsp; MOVING CAMERA</small><h2>Through the meadow</h2>
    <p>Two players follow the same three shots with captions hidden. Base uploads transforms at every draw. Cache checks for an exact match before sending a list. Reuse shows the percentage of shared buffer requests that hit.</p>
    <p>Each view covers two passes of 48 consecutive frames per player, after nine warmup frames. The players alternate going first. Medians and 95th percentiles in milliseconds include animation, two stereo blocks and offscreen GPU completion at 1440 × 900.</p></article>
    <table><thead><tr><th>Shot</th><th>Base</th><th>p95</th><th>Cache</th><th>p95</th><th>Reuse</th></tr></thead><tbody>#{rows.join}</tbody></table></section>
  HTML
end
File.write("#{prefix}-frames.txt", raw.join("\n") + "\n")
File.write("#{prefix}-benchmark.txt", report.join("\n") + "\n")
puts report

panels = [
  ["Oval", "build/windward-52", "The oval outlines a bed of poppies. The editor still holds the original 922 plants."],
  ["Line", "build/windward-144", "Drag out a line of lupines below the mill. Each stroke makes a single undo entry."],
  ["Box", "build/windward-251", "A box adds sea oats on the slope above the harbor. The brush only plants meadow tiles."],
  ["Meadow", "build/windward-330", "Three strokes bring the count to 1,092. The counters show transform lists reused and uploaded during this frame."],
  ["Breeze", "build/windward-410", "The color, shadow and motion passes share the same wind animation."],
  ["Dusk", "build/windward-608", "The editor switches on both beacons and the chart’s night lamps. Follow the light across the water."],
]
measurements = <<~HTML
  #{conditions.empty? ? "" : "<p>#{CGI.escapeHTML(conditions)}</p>"}
  #{meadow}
  <section><article><small>01 &nbsp; / &nbsp; FIRST FRAME</small><h2>Where did the time go?</h2>
  <p>The tour shows Windward. For timing we replayed Glass Strait, a larger chart. Two players each followed the same #{route.size} orders with the planner open and stereo sound mixed to disk. They alternated going first after six warmup frames.</p>
  <p>Base uses fresh transforms and the previous mesh updates. On enables list reuse, terrain changes or both. Each row covers #{route.size * rounds} frames. Times are medians in milliseconds except for the frame’s 95th percentile.</p></article>
  <table><thead><tr><th>Test</th><th>Frame</th><th>p95</th><th>Order</th><th>CPU</th><th>Wait</th></tr></thead><tbody>#{timing.join}</tbody></table></section>
  <section><article><small>02 &nbsp; / &nbsp; UPLOADS</small><h2>Keep what still matches</h2>
  <p>Hits count exact matches of a complete list of transforms. Sent counts fresh writes to the shared buffer. Both counters stay at zero when that buffer is disabled.</p>
  <p>Writes, skips and decimal megabytes cover the four terrain attributes over a single voyage. A skip means every byte of that range already matched. The Lists row shows the original terrain traffic. Driver traffic can differ.</p></article>
  <table><thead><tr><th>Test</th><th>Hits</th><th>Sent</th><th>Writes</th><th>Skips</th><th>MB</th></tr></thead><tbody>#{traffic.join}</tbody></table></section>
  <section><article><small>03 &nbsp; / &nbsp; PACING</small><h2>How often was it faster?</h2>
  <p>Wins count faster frames for matching orders. Change shows the median paired difference in milliseconds. Negative favors the new path. The last two columns count frames above the 33.33 ms budget for 30 fps.</p></article>
  <table><thead><tr><th>Test</th><th>Wins</th><th>Change</th><th>Base</th><th>On</th></tr></thead><tbody>#{pacing.join}</tbody></table></section>
  <section><article><small>04 &nbsp; / &nbsp; VARIATION</small><h2>Every round</h2>
  <p>Each row compares frame medians and 95th percentiles for one pair of voyages. The camera follows the party and turns 90° every 21 orders. The frame includes the order, interface and GPU completion.</p>
  <p>CPU measures render thread time. Wait measures the final glFinish call. The GPU can run while the CPU is busy, and other driver calls can also stall.</p></article>
  <table><thead><tr><th>Round</th><th>Base</th><th>p95</th><th>On</th><th>p95</th></tr></thead><tbody>#{trials.join}</tbody></table></section>
  #{window_study}
  <footer>Release build on #{machine} at 1440 × 900. Camera setup, travel between orders, live input and visible presentation are excluded. The movie uses a fixed recording cadence.</footer>
HTML
write_study(prefix, version, "Windward in bloom", panels, measurements, zoom: true)

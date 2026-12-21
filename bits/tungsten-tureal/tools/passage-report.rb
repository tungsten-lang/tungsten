#!/usr/bin/env ruby
# Pair the two players by command, including rests and the final return.
require "cgi"
require_relative "study"

abort "Pass release logs from tests/passage.w --bench" if ARGV.empty?
route = File.read("tests/strait.route").split.map { |s| Integer(s) }
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
prefix = "build/Passage-#{version}"
machine = CGI.escapeHTML(ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine"))

def quantile(values, q = 0.5)
  values.sort[(values.size * q).ceil - 1]
end

trials = ARGV.map do |file|
  lines = File.readlines(file, chomp: true)
  records = lines.grep(/^Passage /)
  abort "Unexpected sample count" unless records.size == route.size * 4
  first = Integer(records.first.split.fetch(4))
  abort "Invalid first player" unless [0, 1].include?(first)
  %w[fixed travel].to_h do |view|
    abort "Missing victory in #{file}" unless lines.include?("PASS strait #{view} #{route.size} orders and safe return")
    samples = records.grep(/^Passage #{view} /)
    abort "Incomplete trial #{file}" unless samples.size == route.size * 2
    pairs = samples.each_slice(2).with_index.map do |pair, j|
      rows = pair.each_with_index.map do |line, k|
        _, _, step, command, side, *metrics = line.split
        abort "Wrong order #{line}" unless [step, command, side] == [j, route[j], (j + k + first) % 2].map(&:to_s)
        abort "Wrong counters #{line}" unless metrics.size == 11
        times = metrics.shift(3).map { |v| Float(v) }
        abort "Bad timing #{line}" unless times.all? { |v| v.finite? && v.positive? } && times[1] <= times[0]
        counts = metrics.map { |v| Integer(v) }
        abort "Negative counter #{line}" if counts.any?(&:negative?)
        times + counts
      end
      rows.reverse! if (j + first).odd?
      scan, local = rows
      abort "Geometry differs at #{j}" unless scan.drop(7) == local.drop(7)
      abort "Map rows at #{j}" unless scan[6] == 72 && local[6] <= 72
      abort "Vertex cache over budget" if local[4] > 64 * 1024 * 1024
      abort "Shore bytes at #{j}" unless local[5] <= scan[5] && (route[j] == -1) == scan[5].positive?
      rows
    end
    [view, pairs]
  end
end

timing = []
traffic = []
pacing = []
report = ["Glass Strait   /   1440 x 900 offscreen   /   #{ARGV.size} release trials",
  "Pooled nearest-rank percentiles in milliseconds through GPU completion.",
  "Path          Frames    Frame p50    p95   Order p50    p95    CPU p50   Mapped B   Map rows   Tide B peak   CPU copies peak B"]
%w[fixed travel].each do |view|
  pairs = trials.flat_map { |test| test.fetch(view) }
  pairs.transpose.each_with_index do |rows, side|
    label = "#{view.capitalize} #{%w[Scan Local][side]}"
    columns = rows.transpose
    frame, tail, order, slow = columns.take(2).flat_map { |v| [quantile(v), quantile(v, 0.95)] }
    cpu, mapped, copies, water, map = columns[2..6]
    report << format("%-13s %6d %12.2f %6.2f %11.2f %6.2f %10.2f %10d %10d %13d %19d",
      label, rows.size, frame, tail, order, slow, quantile(cpu), quantile(mapped), quantile(map), water.max, copies.max)
    timing << "<tr><td>#{label}</td>" + [order, slow, frame, tail, quantile(cpu)].map { |v| "<td>%.2f</td>" % v }.join + "</tr>"
    traffic << format("<tr><td>%s</td><td>%d</td><td>%.2f</td><td>%d</td><td>%.1f</td></tr>",
      label, quantile(map), quantile(mapped) / 1e6, water.max, copies.max / 1_048_576.0)
  end
  deltas = pairs.map { |scan, local| local.first - scan.first }
  wins = deltas.count(&:negative?)
  slow = pairs.transpose.map { |rows| rows.count { |values| values.first > 1000.0 / 30 } }
  report << format("%s local faster %d/%d, median paired change %+.2f ms, over 33.33 ms %d -> %d",
    view.capitalize, wins, pairs.size, quantile(deltas), *slow)
  pacing << format("<tr><td>%s</td><td>%d / %d</td><td>%+.2f</td><td>%d</td><td>%d</td></tr>",
    view.capitalize, wins, pairs.size, quantile(deltas), *slow)
end
report << "CPU is render thread time. Mapped bytes and rows are medians. Copies count retained mesh vertices."
report << "Excludes input, audio, presentation and movement between orders. The course overlay is closed. Travel moves the camera before each order."
report << "Trial   View     Scan p50    p95   Local p50    p95"
individual = trials.each_with_index.flat_map do |trial, i|
  %w[fixed travel].map do |view|
    values = trial.fetch(view).transpose.flat_map do |player|
      frames = player.map(&:first)
      [quantile(frames), quantile(frames, 0.95)]
    end
    report << format("%5d   %-6s %10.2f %6.2f %11.2f %6.2f", i+1, view, *values)
    "<tr><td>#{i+1} · #{view.capitalize}</td>" + values.map { |v| "<td>%.2f</td>" % v }.join + "</tr>"
  end
end
File.write("#{prefix}-benchmark.txt", report.join("\n") + "\n")
puts report
File.open("#{prefix}-frames.txt", "w") do |out|
  out.puts "Passage view order_index command local frame_ms order_ms thread_ms mapped_B copies_B shore_B rows rebuilt triangles casters submitted"
  ARGV.each_with_index do |file, index|
    out.puts "Trial #{index + 1}"
    File.foreach(file) { |line| out.puts line if line.start_with?("Passage ", "PASS strait ") }
  end
end

panels = [
  ["Depart", "build/passage-36", "Pin the western beacon in fog. The gold line ends at the edge of the known coast."],
  ["West light", "build/passage-172", "The first beacon lights as the last action of day one runs out."],
  ["High tide", "build/passage-325", "The whole chart shows the return crossing. The D3 flag marks the wait for low tide."],
  ["Rescue", "build/passage-739", "The stranded sailor is just beyond the ridge. The party has one more day of high tide ahead."],
  ["East light", "build/passage-929", "Both towers are lit. The two travelers must wait for day seven to cross the eastern flats."],
  ["Return", "build/passage-1164", "The harbor comes into view as the crew arrives on the last move before the storm."],
]
measurements = <<~HTML
  <section><article><small>01 &nbsp; / &nbsp; FIRST FRAME</small><h2>Orders on Glass Strait</h2>
  <p>The pictures above follow Bell Shoal. For a heavier load we replayed the #{route.size} orders of Glass Strait on two players at 1440 × 900. Each player warmed up for six frames. They took turns going first. Fixed stays at harbor. Travel follows the party and turns 90° every 21 orders.</p>
  <p>Each row covers #{route.size * trials.size} orders. Times in milliseconds show medians and 95th percentiles. The frame includes the order, interface and GPU completion. CPU measures time on the render thread.</p></article>
  <table><thead><tr><th>Path</th><th>Order</th><th>p95</th><th>Frame</th><th>p95</th><th>CPU</th></tr></thead><tbody>#{timing.join}</tbody></table></section>
  <section><article><small>02 &nbsp; / &nbsp; MEMORY</small><h2>What changed on shore?</h2>
  <p>Scan checks all tiles and rebuilds the entire map. Local uses the voyage’s list of changed cells, updates affected rows and keeps more mesh data in memory.</p>
  <p>Rows and mapped megabytes are medians. Mapped ranges can differ from actual driver traffic. Tide shows the largest shoreline upload in bytes. Copies shows peak retained mesh data in MiB under a 64 MiB limit.</p></article>
  <table><thead><tr><th>Path</th><th>Rows</th><th>Mapped</th><th>Tide</th><th>Copies</th></tr></thead><tbody>#{traffic.join}</tbody></table></section>
  <section><article><small>03 &nbsp; / &nbsp; PACING</small><h2>How often did it help?</h2>
  <p>Wins count orders whose first frame finished faster with local updates. Change is the median difference for matching orders in milliseconds. Negative values favor local updates.</p>
  <p>The last columns count frames over the 33.33 ms budget for 30 fps. They include every order, even the slowest change of tide.</p></article>
  <table><thead><tr><th>View</th><th>Wins</th><th>Change</th><th>Scan</th><th>Local</th></tr></thead><tbody>#{pacing.join}</tbody></table></section>
  <section><article><small>04 &nbsp; / &nbsp; VARIATION</small><h2>Every run</h2>
  <p>Each row covers the same #{route.size} orders. The first two columns of times give the median and 95th percentile for full scans. The next two cover local updates. All times include GPU completion.</p>
  <p>Compare runs down the table to see how the same game and camera can produce very different frame times. We included every trial in the pooled results above.</p></article>
  <table><thead><tr><th>View</th><th>Scan</th><th>p95</th><th>Local</th><th>p95</th></tr></thead><tbody>#{individual.join}</tbody></table></section>
  <footer>Offscreen release build on #{machine}. We left the planner closed and advanced movement between samples. Travel repositions the camera before timing starts. Times exclude input, audio and window presentation. The movie uses a separate camera, lighting settings and fixed recording cadence.</footer>
HTML
write_study(prefix, version, "Passage through Bell Shoal", panels, measurements, zoom: true)

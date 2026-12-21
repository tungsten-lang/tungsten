#!/usr/bin/env ruby
# Report every measured frame, including stalls. A trial alternates the
# order of reference and local paths and discards one warmup round.
study = ARGV.delete("--study")
abort "Pass one or more logs from tests/brush_bench.w" if ARGV.empty?
runs = ARGV.map do |file|
  samples = {}
  File.foreach(file).grep(/^Brush /).each do |line|
    _, view, round, tool, path, step, *values = line.split
    key = [view, round, tool, path, step]
    abort "Invalid sample #{key}" if samples.key?(key) || values.size != 13
    wall, update, cpu = values.shift(3).map { |v| Float(v) }
    abort "Invalid timing #{key}" unless [wall, update, cpu].all? { |v| v.finite? && v >= 0 } && update <= wall
    samples[key] = [wall, update, cpu, *values.map { |v| Integer(v) }]
  end
  abort "Expected 576 samples in #{file}" unless samples.size == 576
  %w[close wide].product(%w[1 2 3], %w[f . g], (0..15).map(&:to_s)).each do |view, round, tool, step|
    a, b = %w[0 1].map { |path| samples.fetch([view, round, tool, path, step]) }
    abort "Mismatched triangles" unless a[3, 2] == b[3, 2] && a[7, 2] == b[7, 2]
    abort "Map update" unless a[6] == 72 && b[6] == 1
    abort "Water update" unless [[0, 0], [25_536, 100]].include?([a[5], b[5]])
    abort "CPU copy budget exceeded" if b[10] > 64 * 1024 * 1024
    abort "Unexpected overview copy" if view == "wide" && b[11] >= a[11]
  end
  samples
end

def quantile(values, q)
  values.sort[(values.size * q).ceil - 1]
end

series = []
puts "Glass Strait at 1440 x 900, offscreen, #{runs.size} release trials"
puts "Times in ms through GPU completion. Pooled nearest-rank percentiles."
puts "View    Path       Frames    Frame p50    p95   Edit p50    p95    CPU p50   Mapped B    Pack B    Draws   Peak CPU copy B"
%w[close wide].product(%w[0 1]).each do |view, path|
  values = runs.flat_map do |run|
    run.select { |key, _| key[0] == view && key[3] == path }.values
  end
  v = values.transpose
  stats = [0, 1].flat_map { |i| [0.5, 0.95].map { |q| quantile(v[i], q) } }
  stats.concat([2, 9, 11, 12].map { |i| quantile(v[i], 0.5) })
  series << ["#{view.capitalize} / #{path == "1" ? "Local" : "Scan"}", values.size, *stats, v[10].max]
  printf "%-7s %-9s %7d %12.2f %6.2f %10.2f %6.2f %10.2f %10d %9d %8d %17d\n",
    view, path == "1" ? "Local" : "Reference", values.size, *stats, v[10].max
end
puts "Mapped and packed bytes and draw counts are medians. CPU time is for the render thread."
puts "Excludes input polling, saving recovery data on release and window presentation."

pairs = %w[close wide].map do |view|
  frames = runs.flat_map do |run|
    run.filter_map do |(camera, round, tool, path, step), values|
      next unless camera == view && path == "0"
      [values.first, run.fetch([camera, round, tool, "1", step]).first]
    end
  end
  wins = frames.count { |a, b| b < a }
  delta = quantile(frames.map { |a, b| b - a }, 0.5)
  slow = frames.transpose.map { |times| times.count { |time| time > 1000.0 / 30 } }
  printf "%s local faster %d/%d, median paired change %+.2f ms, over 33.33 ms %d -> %d\n",
    view, wins, frames.size, delta, *slow
  format("<tr><td>%s</td><td>%d / %d</td><td>%+.2f</td><td>%d</td><td>%d</td></tr>",
    view.capitalize, wins, frames.size, delta, *slow)
end.join

if study
  require "cgi"
  require_relative "study"
  machine = CGI.escapeHTML(ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine"))
  version = File.read("Bitfile")[/^version "([\d.]+)"/, 1]
  prefix = "build/Chartwork-#{version}"
  File.open("#{prefix}-frames.txt", "w") do |out|
    ARGV.each_with_index do |file, i|
      out.puts "Trial #{i + 1}"
      out.write File.read(file)
    end
  end
  panels = [
    ["Oval", "build/chartwork-51", "The gold tiles show the proposed island before the first release."],
    ["Terrace", "build/chartwork-135", "A box lifts the land inside the shore. Mint marks the new height."],
    ["Grove", "build/chartwork-251", "The line brush connects each pair of adjacent trees along the ridge."],
    ["Sandbar", "build/chartwork-310", "Three sandbar cells can connect the new island to the harbor at low tide."],
    ["Undo", "build/chartwork-465", "Undo removes the beacon, leaving the path and the windbreak in place."],
    ["Redo", "build/chartwork-500", "Redo restores the beacon and its reflected light."],
  ]
  timing = series.map do |name, _, frame, tail, edit, slow, cpu, *|
    "<tr><td>#{name}</td>" + [edit, slow, frame, tail, cpu].map { |n| "<td>%.2f</td>" % n }.join + "</tr>"
  end.join
  traffic = series.map do |name, _, _, _, _, _, _, mapped, pack, draws, peak|
    format("<tr><td>%s</td><td>%.2f</td><td>%.2f</td><td>%d</td><td>%.1f</td></tr>",
      name, mapped / 1e6, pack / 1e6, draws, peak / 1_048_576.0)
  end.join
  measurements = <<~HTML
    <section><article><small>01 &nbsp; / &nbsp; FRAME TIME</small><h2>Painting Glass Strait</h2>
    <p>Each row covers #{series.first[1]} frames at 1440 × 900. The editor paints one tile per frame across a 16-tile strip, alternating grove, water and meadow. Each run discards the first round and alternates which player goes first.</p>
    <p>Times are in milliseconds. The edit is part of the frame. The full frame includes the interface and GPU completion. The last column gives median render thread CPU time. The 95th percentile includes the longer stalls.</p></article>
    <table><thead><tr><th>View</th><th>Edit</th><th>p95</th><th>Frame</th><th>p95</th><th>CPU</th></tr></thead><tbody>#{timing}</tbody></table></section>
    <section><article><small>02 &nbsp; / &nbsp; MEMORY</small><h2>Fewer reads, more draws</h2>
    <p>Scan checks the chart, rebuilds the entire map overlay and packs the overview in two layers. Local keeps CPU copies of editable meshes, updates affected rows and splits those layers into ranges. Both use the same cell geometry and lighting.</p>
    <p>Mapped and packed show median megabytes per frame. Mapped counts buffer ranges, so actual driver traffic may differ. Draws are medians. Peak measures retained vertex copies in MiB, capped at 64. It excludes temporary buffers and other allocations.</p></article>
    <table><thead><tr><th>View</th><th>Mapped</th><th>Packed</th><th>Draws</th><th>Peak</th></tr></thead><tbody>#{traffic}</tbody></table></section>
    <section><article><small>03 &nbsp; / &nbsp; PACING</small><h2>How often did it help?</h2>
    <p>Each pair uses the same trial, round, terrain and cell. Wins count faster local frames. Change is the median paired difference in milliseconds. A negative change favors local updates.</p>
    <p>The last two columns count frames taking longer than a 30 fps budget, first with a full scan and then with local updates.</p></article>
    <table><thead><tr><th>View</th><th>Wins</th><th>Change</th><th>Scan</th><th>Local</th></tr></thead><tbody>#{pairs}</tbody></table></section>
    <footer>These are offscreen release timings on #{machine}. They exclude pointer input, recovery saves and presentation. Chartwork shows different strokes and lighting settings. Tab switches the chart scan in the tour. The benchmark also compares mesh copies, overview packing and marker culling.</footer>
  HTML
  write_study(prefix, version, "Chartwork on Glass Strait", panels, measurements, zoom: true)
end

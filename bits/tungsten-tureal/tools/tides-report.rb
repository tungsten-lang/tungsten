#!/usr/bin/env ruby
require "cgi"
require_relative "study"

abort "Pass the transfers log prefix and tour log" unless ARGV.size == 2
prefix, tour = ARGV
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Tides-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
route = File.read("tests/strait.route").split.map { |s| Integer(s) }
abort "Missing proof" unless route.size == 122 && route.count(-1) == 28
columns = %i[index order side wall order_ms thread wait reuse updates instance_bytes wraps writes bytes skipped resized
             rebuilt triangles casters submitted calls shadows hits misses restored reserve uploaded copied order_cpu]
raw = ["Tides / Tureal #{version}", machine, "Transfer tides #{columns.join(' ')}",
       "Milliseconds. Side 0 rebuilds. Side 1 keeps inactive uploads. Window wait is -1.",
       "Sail frame day wall_ms thread_ms reserved_bytes"]

def percentile(rows, key, p = 0.5)
  rows.map { |r| r.fetch(key) }.sort[(p * rows.size).ceil - 1]
end

def table(head, rows)
  header = head.map { |name| "<th>#{name}</th>" }.join
  body = rows.map do |row|
    cells = row.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join
    "<tr>#{cells}</tr>"
  end.join
  "<table><thead><tr>#{header}</tr></thead><tbody>#{body}</tbody></table>"
end

def timings(data, past, now)
  data.flat_map do |label, key|
    [0.5, 0.95].map do |p|
      ["#{label} p#{(100*p).to_i}", percentile(past, key, p), percentile(now, key, p)]
    end
  end
end

def total(rows, key)
  rows.sum { |r| r.fetch(key) }
end

def percent(old, current)
  format("%.1f", 100.0*(old - current)/old)
end

reference = nil
offscreen, window = [["", 4], ["-present", 2]].map do |suffix, rounds|
  rounds.times.flat_map do |round|
    file = "#{prefix}#{suffix}-#{round+1}.log"
    lines = File.readlines(file, chomp: true)
    abort "Incomplete #{file}" unless lines.last.start_with?("PASS tides 122 paired")
    raw << "#{suffix.empty? ? 'Offscreen' : 'Window'} round #{round+1}"
    raw.concat(lines)
    samples = lines.grep(/^Transfer tides /)
    abort "Missing rows" unless samples.size == 2*route.size
    rows = samples.each_with_index.map do |line, k|
      values = line.split.drop(2)
      abort "Missing values" unless values.size == columns.size
      r = columns.zip(values).to_h.transform_values { |v| v.match?(/^-?\d+$/) ? Integer(v) : Float(v) }
      order = k / 2
      abort "Unpaired sample" unless r.values_at(:index, :order, :side) == [order, route.fetch(order), (order+round+k)%2]
      abort "Bad clock" unless r.values_at(:wall, :order_ms, :order_cpu, :thread).all? { |v| v.finite? && v >= 0 } &&
        (suffix.empty? ? r[:wait] >= 0 : r[:wait] == -1)
      abort "Budget exceeded" unless r[:reserve].between?(0, r[:side]*8*1024*1024)
      r
    end
    rows.each_slice(2) do |a, b|
      keys = %i[rebuilt triangles casters submitted calls shadows]
      abort "Geometry diverged" unless a.values_at(*keys) == b.values_at(*keys)
    end
    # Keep transfer counts per single expedition. Mixing paths or runs
    # with different geometry would invalidate the time comparison.
    pair = rows.group_by { |r| r[:side] }.values_at(0, 1)
    reference ||= pair
    pair.zip(reference).each do |run, ref|
      keys = %i[bytes writes resized hits misses restored reserve uploaded copied]
      abort "Inconsistent transfers in #{file}" unless run.zip(ref).all? { |a,b| a.values_at(*keys) == b.values_at(*keys) }
    end
    rows
  end.group_by { |r| r[:side] }.values_at(0, 1)
end
pixels = File.readlines("#{prefix}-pixels.log", chomp: true)
abort "Missing exact comparison" unless pixels.last.start_with?("PASS tides 122 paired")
raw.concat(pixels)
record = File.readlines(tour, chomp: true)
sail = File.readlines("#{prefix}-sail.log", chomp: true)
abort "Tour mismatch" unless record.last.start_with?("PASS Tides 23 orders") && sail.last == record.last
clock = sail.grep(/^Sail /).each_with_index.map do |line, i|
  _, frame, day, wall, work, size = line.split
  abort "Missing tour frame" unless Integer(frame) == i && Integer(day).between?(1, 7) && Integer(size).between?(0, 8*1024*1024)
  { wall: Float(wall), thread: Float(work) }
end
abort "Missing crossing" unless clock.size == 900
raw.concat(sail)

# The extra window timestamps give wall intervals, not isolated GPU costs.
# The offscreen diagnostic fences each pass and changes the pipeline.
def trace(file, kind, names, first, clock, ending, raw)
  lines = File.readlines(file, chomp: true)
  abort "Incomplete trace in #{file}" unless lines.last == ending
  raw << "#{kind} frame day wall_ms thread_ms reserved_bytes #{names.join(' ')}"
  raw.concat(lines)
  trace = lines.grep(/^#{kind} /).each_with_index.map do |line, i|
    _, frame, day, wall, thread, reserve, *parts = line.split
    abort "Missing frame in #{file}" unless Integer(frame) == i + first && Integer(day).between?(1, 7)
    abort "Invalid frame in #{file}" unless Integer(reserve).between?(0, 8*1024*1024) && Float(thread) >= 0
    times = parts.map { |n| Float(n) }
    abort "Incomplete stages in #{file}" unless times.size == names.size && times.all? { |t| t.finite? && t >= 0 } &&
      (times.sum - Float(wall)).abs < 0.01
    names.zip(times).to_h.merge(wall: Float(wall))
  end
  abort "Missing frames in #{file}" unless trace.size == clock.size - first
  trace
end

def phase_rows(rows, labels)
  labels.map do |key, label|
    [label, percentile(rows, key), percentile(rows, key, 0.95), rows.map { |r| r[key] }.max]
  end
end

window_labels = { ticks: "Simulation", draw: "Draw", present: "Present" }
pass_labels = { ticks: "Simulation", depth: "Depth + light", mirror: "Mirror", camera: "Camera",
                air: "Air", motion: "Motion + AA", post: "Finish" }
traced = trace("#{prefix}-window.log", "Window", window_labels.keys, 0, clock, record.last, raw)
passes = trace("#{prefix}-stages.log", "Stage", pass_labels.keys, 1, clock, record.last, raw)
late = traced.drop(1).select { |r| r[:wall] > 1000.0/30 }
longest = window_labels.keys.to_h do |key|
  [key, late.count { |r| window_labels.keys.max_by { |k| r[k] } == key }]
end
File.write("#{out}-benchmark.txt", raw.join("\n")+"\n")
File.write("#{out}-frames.txt", (record + pixels).join("\n")+"\n")

def rests(pair)
  pair.map { |rows| rows.select { |r| r[:order] == -1 } }
end

old, kept = rests(reference)
hits = total(kept, :hits)
abort "No reuse" unless hits > 0 && pixels.include?("Restored #{hits} terrain versions")
saved = percent(total(old, :bytes), total(kept, :bytes))
peak = reference.last.map { |r| r[:reserve] }.max
movement = offscreen.map { |rows| rows.reject { |r| r[:order] == -1 } }
timed = rests(offscreen)
gain = percent(*timed.map { |rows| percentile(rows, :order_ms) })
dropped = clock.count { |r| r[:wall] > 1000.0/30 }
header = ["ms", "Rebuild", "Reuse"]
counts = [["Patch MiB", :bytes], ["Writes", :writes], ["Resizes", :resized], ["New triangles", :uploaded], ["Copied", :copied]].map do |label, key|
  [label, *[old, kept].map { |rows| total(rows, key) / (key == :bytes ? 1048576.0 : 1) }]
end
counts << ["Restored", 0, total(kept, :restored)]
counts << ["Route MiB", *reference.map { |r| total(r, :bytes)/1048576.0 }]
phases = [["Order", :order_ms], ["Order CPU", :order_cpu], ["Frame", :wall], ["GPU wait", :wait]]
presentation = [["Order", :order_ms], ["Frame", :wall], ["Thread", :thread]]
tour_rows = [0.5, 0.95, 0.99, 1.0].map do |p|
  [p == 1 ? "Max" : "p#{(100*p).to_i}", percentile(clock, :wall, p), percentile(clock, :thread, p)]
end
panels = [
  ["First light", "build/tides-230", "Day two. The west tower lights as the crew crosses the flats. The low bars mark the two days available for the return trip."],
  ["The chart", "build/tide-atlas", "Open Saltglass in the atlas. Each stranded crew needs its own escort. Find the second prism north of the harbor."],
  ["High water", "build/tide-high", "Day four. Both crossings are flooded. In the editor, T opens the repeating pattern. Change a day in the top row or click any bar to preview it."],
  ["Low water", "build/tide-low", "Day two from the same camera. Sand replaces the flooded crossing. The lights, shore, navigation and ambient sounds follow the preview."],
  ["Second ebb", "build/tides-631", "Day six. The first crew is safe. The second crossing reuses terrain still valid after the western rescue and the trip north."],
  ["Home", "build/tides-863", "Day seven. The last action brings the second crew back to the harbor. Both beacons are lit."]
]
measurements = <<~HTML
  <section><article><small>01 &nbsp; GLASS STRAIT</small><h2>#{saved}% fewer patch bytes at dawn</h2>
  <p>One 122-order voyage has 28 dawns. The engine brought back #{hits} ground meshes and built #{total(kept, :misses)} replacements. It kept up to #{format('%.2f', peak/1048576.0)} MiB of inactive vertex and index data within an 8 MiB limit.</p>
  <p>The last row covers the entire route. Counts exclude textures, instance data and CPU copies. The same frames, lighting buffers, geometry counts and stereo audio matched in a separate comparison.</p></article>
  #{table(["Per voyage", "Rebuild", "Reuse"], counts)}</section>
  <section><article><small>02 &nbsp; OFFSCREEN</small><h2>#{gain}% less median time to process a rest</h2>
  <p>Four paired runs give #{timed.first.size} rests per path. Each order includes game logic and scene updates. Frame time spans the order, sound mix, rendering and GPU completion. Wait measures only the final synchronization.</p></article>
  #{table(header, timings(phases, *timed))}</section>
  <section><article><small>03 &nbsp; OTHER ORDERS</small><h2>Travel between dawns</h2>
  <p>Across #{movement.first.size} other orders per path, moving through fog and changing the terrain still require updates. The reserve only helps when a tide repeats and the affected terrain is unchanged.</p></article>
  #{table(header, timings([["Order", :order_ms], ["Frame", :wall]], *movement))}</section>
  <section><article><small>04 &nbsp; WINDOWED</small><h2>Presentation at dawn</h2>
  <p>Two runs give 56 rests per path. Frame time includes display pacing. The render thread clock counts CPU time. Neither clock isolates GPU work. The p95 rows include presentation stalls.</p></article>
  #{table(header, timings(presentation, *rests(window)))}</section>
  <section><article><small>05 &nbsp; SALTGLASS</small><h2>#{dropped} of 900 frames over 33.33 ms</h2>
  <p>The complete windowed tour advances two fixed simulation ticks for each frame and mixes stereo sound to disk. This stress run includes first-frame setup and no image captures. The encoded movie plays at a fixed 30 fps.</p></article>
  #{table(["ms", "Frame", "Thread"], tour_rows)}</section>
  <section><article><small>06 &nbsp; WINDOW TIMELINE</small><h2>Where the slow frames spend time</h2>
  <p>A second windowed run took #{format('%.2f', traced.first[:wall])} ms on its first frame. Of #{late.size} later frames over 33.33 ms, simulation took the most time on #{longest[:ticks]}, drawing on #{longest[:draw]} and presentation on #{longest[:present]}.</p>
  <p>Simulation includes commands and sound. Draw includes submission and any stalls inside the driver. Present includes the engine’s frame limiter and the window swap. The table includes the first frame.</p></article>
  #{table(["ms", "p50", "p95", "Max"], phase_rows(traced, window_labels.merge(wall: "Frame")))}</section>
  <section><article><small>07 &nbsp; OFFSCREEN TIMELINE</small><h2>One rendering pass at a time</h2>
  <p>Each stage waits for the GPU. This isolates work while losing normal overlap. The 899 samples start after the first draw creates the render targets. Depth includes scene setup, shadow maps and indirect lighting. Finish includes bloom, tone mapping, labels and synchronization.</p>
  <p>Percentiles and maxima can come from different frames. Read each row independently.</p></article>
  #{table(["ms", "p50", "p95", "Max"], phase_rows(passes, pass_labels.merge(wall: "Frame")))}</section>
  <footer>#{CGI.escapeHTML(machine)} · Release build · 1440 × 900. Glass Strait alternates the first player on successive orders and reverses the opening player each run. Both use sparse patches, instance reuse, the same moving camera and an active course planner. Measurements use the nearest rank. See the Reference folder for the raw clocks.</footer>
HTML
write_study(out, version, "Saltglass &nbsp; / &nbsp; Two low tides", panels, measurements, zoom: true)
puts CGI.unescapeHTML(measurements.gsub(/<\/tr>/, "\n").gsub(/<[^>]*>/, " ").gsub(/ +/, " "))

#!/usr/bin/env ruby
require_relative "focus-study"

abort "Pass the coverage log prefix and supersampling log" unless ARGV.size == 2
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Focus-#{version}"
machine = CGI.escapeHTML(ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine"))
render, study = ARGV
clips = %w[Fixed Dusk Mill]
raw = ["Focus / Tureal #{version}", CGI.unescapeHTML(machine),
  "Frame rows are clip frame side wall_ms thread_ms submit_ms finish_ms camera_triangles calls moving faces lamp_triangles groups opaque_triangles",
  "Stage rows replace the four clocks with mirror_ms camera_ms. Window finish_ms is -1.",
  "Side 0 uses the general shader. Side 1 enables the opaque path. Both use the new temporal filter."]

def pairs(file, kind, round, keys, raw)
  lines = File.readlines(file, chomp: true)
  abort "Incomplete #{file}" unless lines.last == "PASS 144 paired filter frames with identical geometry and audio"
  raw << "#{kind} round #{round + 1}"
  keys.to_h do |key|
    rows = lines.grep(/^#{key} /)
    abort "Missing pairs in #{file}" unless rows.size == 96
    raw.concat(rows)
    data = rows.each_slice(2).with_index.map do |pair, i|
      order = (i + round) % 2
      values = pair.each_with_index.map do |line, k|
        _, frame, side, *tokens = line.split
        abort "Unexpected order #{line}" unless Integer(frame) == i + 593 && Integer(side) == (order + k) % 2
        times = kind == "Stage" ? 2 : 4
        nums = tokens.each_with_index.map { |t, j| j < times ? Float(t) : Integer(t) }
        abort "Missing metrics #{line}" unless nums.size == times + 7
        abort "Invalid sample #{line}" unless nums.each_with_index.all? do |n, j|
          n.finite? && (kind == "Window" && j == 3 ? n == -1 : n >= 0)
        end
        abort "Clock #{line}" unless nums[0].positive? && nums[1].positive?
        nums
      end
      values.reverse! if order == 1
      a, b = values
      abort "Different scene #{pair}" unless a.last(7).take(5) == b.last(7).take(5)
      abort "Bad selection #{pair}" unless a.last(2) == [0,0] && b.last(2).all?(&:positive?) && b.last <= b[-7]
      values
    end
    [key, data]
  end
end

def rounds(prefix, kind, n, keys, raw)
  data = keys.to_h { |key| [key, []] }
  n.times do |round|
    part = pairs("#{prefix}-#{round+1}.log", kind, round, keys, raw)
    part.each { |key, samples| data.fetch(key).concat(samples) }
  end
  data
end

hidden = rounds(render, "Offscreen", 4, clips, raw)
window = rounds("#{render}-present", "Window", 2, clips, raw)
stages = pairs("#{render}-stages.log", "Stage", 0, clips, raw)
pixels = File.readlines("#{render}-pixels.log", chomp: true)
abort "Incomplete pixel check" unless pixels.last == "PASS 144 paired filter frames with identical geometry and audio"
raw.concat(pixels)
raw << "Block clip first_frame side elapsed_ms including completion of all 12 frames"
blocks = clips.to_h { |clip| [clip, []] }
2.times do |round|
  lines = File.readlines("#{render}-blocks-#{round+1}.log", chomp: true)
  abort "Incomplete window blocks" unless lines.last == "PASS 144 paired filter frames with identical geometry and audio"
  raw << "Consecutive frames round #{round+1}"
  blocks.each do |clip, samples|
    rows = lines.grep(/^Block #{clip} /)
    abort "Missing blocks" unless rows.size == 8
    raw.concat(rows)
    rows.each_slice(2).with_index do |pair, i|
      order = (i + round) % 2
      times = pair.each_with_index.map do |line, k|
        frame, side, elapsed = line.split.drop(2)
        abort "Block sequence" unless Integer(frame) == 593 + i * 12 && Integer(side) == (order + k) % 2
        ms = Float(elapsed)
        abort "Invalid time" unless ms.positive? && ms.finite?
        ms / 12
      end
      samples << (order.zero? ? times : times.reverse)
    end
  end
end
summary = ["Focus / Tureal #{version}", CGI.unescapeHTML(machine), "All times in milliseconds"]
quality_table = focus_quality(study, raw, summary)
File.write("#{out}-frames.txt", raw.join("\n") + "\n")

def frame_table(summary, name, groups)
  rows = groups.flat_map do |clip, data|
    data.transpose.each_with_index.map do |samples, side|
      wall, cpu = samples.transpose
      ["#{clip} #{side == 0 ? 'all' : 'fast'}", percentile(wall), percentile(wall, 0.95), percentile(cpu),
       "#{wall.count { |w| w > 1000.0 / 30 }}/#{wall.size}"]
    end
  end
  summarize(summary, [name, "p50", "p95", "CPU", ">33 ms"], rows)
end
off_table = frame_table(summary, "Offscreen", hidden)
live_table = frame_table(summary, "Window", window)
stretches = blocks.map do |clip, data|
  a, b = data.transpose
  delta = data.map { |x, y| y - x }
  [clip, a.sum / a.size, b.sum / b.size, delta.sum / delta.size, "#{delta.count(&:negative?)}/#{data.size}"]
end
block_table = summarize(summary, ["Window", "All", "Fast", "Change", "Faster"], stretches)
deltas = []
[["Off", hidden], ["Live", window]].each do |label, group|
  group.each do |clip, data|
    delta = data.map { |a, b| b[0] - a[0] }
    medians = delta.each_slice(48).map { |v| percentile(v) }
    deltas << ["#{label} #{clip}", percentile(delta), "#{delta.count(&:negative?)}/#{data.size}", medians.min, medians.max]
  end
end
delta_table = summarize(summary, ["Pairs", "Change", "Faster", "Min", "Max"], deltas)
diagnostic = stages.flat_map do |clip, data|
  data.transpose.each_with_index.map do |samples, side|
    mirror, camera = samples.transpose
    ["#{clip} #{side == 0 ? 'all' : 'fast'}", percentile(mirror), percentile(camera), percentile(camera, 0.95)]
  end
end
fences = summarize(summary, ["Stage", "Mirror", "View", "View p95"], diagnostic)
checks = clips.map do |clip|
  line = pixels.find { |l| l.start_with?("#{clip} ") }
  abort "Image check #{line}" unless line == "#{clip} 48 frames, changed sun/mirror/HDR/motion [0, 0, 0, 0], 0 changed channels, peak 0, RMS 0"
  counts = hidden.fetch(clip).map { |_, b| [b[-2], b.last, b[-7], 100.0 * b.last / b[-7]] }
  [clip, *counts.transpose.map { |values| percentile(values) }]
end
pixels_table = summarize(summary, %w[View Groups Opaque Total Share%], checks)
File.write("#{out}-benchmark.txt", summary.join("\n") + "\n")
puts summary

panels = focus_panels
measurements = <<~HTML
  #{focus_motion(quality_table)}
  <section><article><small>02 &nbsp; / &nbsp; COVERAGE</small><h2>Which triangles qualify?</h2>
  <p>The simpler camera shader skips three fragment rejection tests. Group and triangle counts are medians over the paired runs. Fixed uses standard shadows, Dusk repeats the route with soft shadows, and Mill moves in close.</p>
  <p>In a separate check, all 144 pairs matched exactly in final color, sun maps, reflection, camera color, motion, draw counts and stereo audio.</p></article>#{pixels_table}</section>
  <section><article><small>03 &nbsp; / &nbsp; RENDERING</small><h2>Frame time</h2>
  <p>All uses the general shader for every draw. Fast enables the opaque path where safe. Both run the new temporal filter. Offscreen times include two simulation steps, sound mixing, rendering and the final GPU wait. CPU measures thread time and overlaps GPU work.</p></article>#{off_table}</section>
  <section><article><small>04 &nbsp; / &nbsp; PRESENTATION</small><h2>With a window</h2>
  <p>Two rounds include presentation and the 60 Hz limiter. The last column counts frames longer than 33⅓ ms. Alternating players in a single window can move queued work between frames.</p></article>#{live_table}</section>
  <section><article><small>05 &nbsp; / &nbsp; VARIATION</small><h2>Matched frames</h2>
  <p>Change is the median of fast minus general for each matched pair. Negative values favor the opaque path. Min and Max span individual round medians. Load varied during measurement. Reversals between rounds limit conclusions about speed.</p></article>#{delta_table}</section>
  <section><article><small>06 &nbsp; / &nbsp; DIAGNOSTIC</small><h2>Inside the camera pass</h2>
  <p>A separate run waits for the GPU before and after each stage. Mirror keeps the general shader in both modes. View measures the main camera. These times include synchronization.</p></article>#{fences}</section>
  <section><article><small>07 &nbsp; / &nbsp; CONTINUOUS PLAY</small><h2>Twelve frames at a time</h2>
  <p>Here the window shows the same renderer for 12 consecutive frames. A GPU wait finishes each block before switching players. The table gives mean time per frame including the wait and the number of blocks won by the opaque path. Eight matched blocks per view span two rounds with reversed starting order.</p></article>#{block_table}</section>
  <footer>Release build on #{machine} at 1440 × 900. All times in milliseconds. Four offscreen rounds and two windowed rounds each alternate the order of 48 matched frames after ten warmups per view. Two more windowed rounds switch after each block. See Reference for individual samples.</footer>
HTML
write_study(out,version,"Focus on Windward",panels,measurements,zoom: true)

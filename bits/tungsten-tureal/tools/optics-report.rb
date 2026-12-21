#!/usr/bin/env ruby
require "cgi"
require_relative "study"

abort "Pass the lamp_filter and lamp_edits log prefixes" unless ARGV.size == 2
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Optics-#{version}"
machine = CGI.escapeHTML(ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine"))
render, edits = ARGV
clips = %w[Fixed Dusk Mill]
fields = {"7" => "Size", "4" => "Aim", "0" => "Color"}
raw = ["Optics / Tureal #{version}", CGI.unescapeHTML(machine),
  "Edit field pair side edit_ms thread_ms backup_ms fixtures widths grids",
  "Frame rows are clip frame side wall_ms thread_ms submit_ms finish_ms camera_triangles calls moving faces lamp_triangles",
  "Stage rows replace the four clocks with mirror_ms camera_ms. Window finish_ms is -1.",
  "Side 0 uses a full rebuild or reference shaders. Side 1 uses the new editor or shaders."]

def table(headings, rows)
  labels = headings.map { |label| "<th>#{label}</th>" }.join
  body = rows.map do |row|
    cells = row.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join
    "<tr>#{cells}</tr>"
  end.join
  "<table><thead><tr>#{labels}</tr></thead><tbody>#{body}</tbody></table>"
end

def percentile(data, p = 0.5)
  data.sort[(p * data.size).ceil - 1]
end

def pairs(file, kind, round, keys, raw)
  lines = File.readlines(file, chomp: true)
  edit = kind == "Edit"
  ok = edit ? "PASS 144 paired lamp edits, grid, history, recovery, images false" :
    "PASS 144 paired filter frames with identical geometry and audio"
  abort "Incomplete #{file}" unless lines.last == ok
  raw << "#{kind} round #{round + 1}"
  keys.to_h do |key|
    tag = edit ? "Edit #{key}" : key
    rows = lines.grep(/^#{tag} /)
    abort "Missing pairs in #{file}" unless rows.size == 96
    raw.concat(rows)
    data = rows.each_slice(2).with_index.map do |pair, i|
      order = (i + (edit ? 0 : round)) % 2
      values = pair.each_with_index.map do |line, k|
        frame, side, *tokens = line.delete_prefix(tag + " ").split
        abort "Unexpected order #{line}" unless Integer(frame) == i + (edit ? 0 : 593) && Integer(side) == (order + k) % 2
        times = {"Edit" => 3, "Stage" => 2}.fetch(kind, 4)
        nums = tokens.each_with_index.map { |t, j| j < times ? Float(t) : Integer(t) }
        abort "Missing metrics #{line}" unless nums.size == times + (edit ? 3 : 5)
        abort "Invalid sample #{line}" unless nums.each_with_index.all? do |n, j|
          n.finite? && (kind == "Window" && j == 3 ? n == -1 : n >= 0)
        end
        abort "Clock #{line}" unless nums[0].positive? && nums[1].positive?
        nums
      end
      values.reverse! if order == 1
      a, b = values
      if edit
        counts = {"7" => [0,1,0], "0" => [1,0,0], "4" => [0,0,1]}
        abort "Upload counts #{pair}" unless a.last(3) == [1,0,0] && b.last(3) == counts.fetch(key)
      else
        abort "Different scene #{pair}" unless a.last(5) == b.last(5) && a.last(5).all?(&:positive?)
      end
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

editor = rounds(edits, "Edit", 4, fields.keys, raw)
hidden = rounds(render, "Offscreen", 4, clips, raw)
window = rounds("#{render}-present", "Window", 2, clips, raw)
stages = pairs("#{render}-stages.log", "Stage", 0, clips, raw)
pixels = File.readlines("#{render}-pixels.log", chomp: true)
abort "Incomplete pixel check" unless pixels.last == "PASS 144 paired filter frames with identical geometry and audio"
raw.concat(pixels)
File.write("#{out}-frames.txt", raw.join("\n") + "\n")
summary = ["Optics / Tureal #{version}", CGI.unescapeHTML(machine), "All times in milliseconds"]
def summarize(summary, heading, rows)
  summary << "" << heading.join("  ")
  rows.each { |row| summary << row.map { |x| x.is_a?(Float) ? format("%.3f", x) : x }.join("  ") }
  table(heading, rows)
end

cost = editor.flat_map do |key, data|
  data.transpose.each_with_index.map do |samples, side|
    work, cpu, save = samples.transpose
    total = samples.map { |s| s[0] + s[2] }
    name = "#{fields.fetch(key)} #{side == 0 ? 'full' : 'local'}"
    [name, percentile(work), percentile(work, 0.95), percentile(save), percentile(total), percentile(total, 0.95)]
  end
end
edit_table = summarize(summary, ["Edit", "p50", "p95", "Save", "All", "All p95"], cost)
def frame_table(summary, name, groups)
  rows = groups.flat_map do |clip, data|
    data.transpose.each_with_index.map do |samples, side|
      wall, cpu = samples.transpose
      ["#{clip} #{side == 0 ? 'prior' : 'new'}", percentile(wall), percentile(wall, 0.95), percentile(cpu),
       "#{wall.count { |w| w > 1000.0 / 30 }}/#{wall.size}"]
    end
  end
  summarize(summary, [name, "p50", "p95", "CPU", ">33 ms"], rows)
end
off_table = frame_table(summary, "Offscreen", hidden)
live_table = frame_table(summary, "Window", window)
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
    ["#{clip} #{side == 0 ? 'prior' : 'new'}", percentile(mirror), percentile(camera), percentile(camera, 0.95)]
  end
end
fences = summarize(summary, ["Stage", "Mirror", "View", "View p95"], diagnostic)
checks = clips.map do |clip|
  line = pixels.find { |l| l.start_with?("#{clip} ") } or abort "Missing #{clip}"
  m = line.match(/48 frames, changed sun\/mirror\/HDR\/motion \[0, (\d+), (\d+), 0\], (\d+) changed channels, peak (\d+), RMS (.+)$/)
  abort "Image check #{line}" unless m && Float(m[5]) <= 0.025 && Integer(m[4]) <= 4
  [clip, *m.captures.take(4).map(&:to_i)]
end
pixels_table = summarize(summary, %w[View Mirror HDR RGB Peak], checks)
File.write("#{out}-benchmark.txt", summary.join("\n") + "\n")
puts summary

panels = [
  ["Causeway", "build/optics-485", "Windward at night. The lamp above the pennant shines across the path on the near shore."],
  ["Pinpoint", "build/optics-size-0", "The pole and flag use the fixed filter. Look below the flag and to the right of the pole."],
  ["Normal", "build/optics-size-2", "Same instant, same shadow map. The contact edge at the foot of the pole stays sharper than the shadow of the cloth."],
  ["Wide", "build/optics-size-4", "A wide emitter lights more of the ground behind the flag. The lamp’s range, color and power are unchanged."],
  ["Split", "build/optics-split", "The fixed filter is on the left. The wide source is on the right. Both use the same lamp and light map."],
  ["Editor", "build/optics-editor", "Open Edit the causeway.command. Change Size with the arrows. O isolates this light and I switches the comparison on or off."]
]
measurements = <<~HTML
  <section><article><small>01 &nbsp; / &nbsp; EDITOR</small><h2>What changes on a click?</h2>
  <p>Size updates one value. Aim updates the light grid. Color also changes the glass in the fixture mesh. All three skip terrain, routes and scenery.</p>
  <p>Each control has 192 pairs on the planted chart. The first two columns time an edit through submission. Save is the median recovery write including serialization. All includes both steps. The reference forces full fixture, grid and scene updates. Both sides use the same recovery code.</p></article>#{edit_table}</section>
  <section><article><small>02 &nbsp; / &nbsp; RENDERING</small><h2>Dusk on the coast</h2>
  <p>Fixed uses the standard filter. Dusk repeats the camera path with soft shadows. Mill moves in close. These shots use the original Windward lamps at normal size. They measure compatibility and cost on existing content. Wider emitters need additional samples.</p>
  <p>Offscreen timing includes two simulation steps, audio, rendering and the final GPU wait. CPU measures thread time and overlaps GPU work.</p></article>#{off_table}</section>
  <section><article><small>03 &nbsp; / &nbsp; PRESENTATION</small><h2>With a window</h2>
  <p>Two rounds include presentation and the 60 Hz limiter. The last column counts frames longer than 33⅓ ms. Alternating two players in one window can move queued work from one frame to the next.</p></article>#{live_table}</section>
  <section><article><small>04 &nbsp; / &nbsp; VARIATION</small><h2>Matched frames</h2>
  <p>Change is the median of new minus prior for each matched frame. Negative values favor the new shader. Min and Max span the individual round medians. Reversals between rounds limit conclusions about speed.</p></article>#{delta_table}</section>
  <section><article><small>05 &nbsp; / &nbsp; DIAGNOSTIC</small><h2>Inside a frame</h2>
  <p>One separate run waits for the GPU before and after each stage. The reflection and main camera times include these waits. Their medians cannot predict a complete frame time.</p></article>#{fences}</section>
  <section><article><small>06 &nbsp; / &nbsp; IMAGES</small><h2>Same scene, two shaders</h2>
  <p>Mirror and HDR count frames with any differing byte in the reflection and main camera buffers. RGB counts changed output channels across 48 images per view. Peak is the largest change on a scale of 0 to 255. Sun maps, motion data, final alpha, draw counts and stereo audio matched.</p></article>#{pixels_table}</section>
  <footer>Release build on #{machine} at 1440 × 900. All clocks in milliseconds. Four offscreen rounds and two windowed rounds each alternate the order of 48 matched frames after ten warmups per view. Prior uses the 0.44.0 shaders in the same host. Results describe this machine and load. See Reference for individual samples.</footer>
HTML
write_study(out,version,"Light on the causeway",panels,measurements,zoom: true)

#!/usr/bin/env ruby
require_relative "focus-study"

abort "Pass the directory of release logs" unless ARGV.size == 1
dir = ARGV.first
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/History-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
raw = ["Tureal #{version}", machine]
summary = raw + ["RMS in 8-bit steps. Times in ms. Each time comparison has 288 pairs."]
orbit = focus_quality("#{dir}/orbit.log", raw, summary)
fixed = focus_quality("#{dir}/fixed.log", raw, summary, fixed: true)

def read_pairs(dir, view, pass, raw)
  [1, 2].flat_map do |round|
    name = "#{view}-#{pass}-#{round}"
    lines = File.readlines("#{dir}/#{name}.log", chomp: true)
    abort "Incomplete #{name}" unless lines.last == "PASS 144 pairs"
    raw << name
    raw.concat(lines)
    %w[Mill Pennant Harbor].flat_map do |clip|
      rows = lines.grep(/^#{clip} /)
      abort "Incomplete #{clip}" unless rows.size == 96
      rows.each_slice(2).with_index.map do |pair, i|
        order = (i + round - 1) % 2
        values = pair.each_with_index.map do |line, j|
          _, index, side, *times = line.split
          abort "Frame order #{line}" unless Integer(index) == i && Integer(side) == (order + j) % 2
          times.map! { |v| Float(v) }
          abort "Missing times #{line}" unless times.size == (pass == "stage" ? 6 : 2)
          abort "Invalid times #{line}" unless times.first.positive? && times.all? { |v| v.finite? && v >= 0 }
          times
        end
        order.zero? ? values : values.reverse
      end
    end
  end
end

def result_row(label, pairs)
  a, b = pairs.transpose
  delta = pairs.map { |old, current| current - old }
  [label, percentile(a), percentile(b), percentile(delta), percentile(a, 0.95),
    percentile(b, 0.95), delta.count(&:negative?)]
end

frames = []
stages = []
%w[travel fixed still].each do |view|
  raw << {"travel" => "Side 0 selective, side 1 weighted",
          "fixed" => "Side 0 weighted, side 1 aligned weighted",
          "still" => "Side 0 clear velocity, side 1 reuse blank velocity"}.fetch(view)
  frame = read_pairs(dir, view, "frame", raw)
  stage = read_pairs(dir, view, "stage", raw)
  frames << result_row(view.capitalize, frame.map { |pair| pair.map(&:first) })
  stages << result_row(view.capitalize, stage.map { |pair| pair.map { |t| t[2] + t[3] } })
  summary << ""
  %w[Velocity Resolve].each_with_index do |label, j|
    stats = result_row("#{view} #{label}", stage.map { |pair| pair.map { |t| t[j + 2] } })
    summary << stats.map { |v| v.is_a?(Float) ? format("%.4f", v) : v }.join("  ")
  end
end
labels = ["Before", "After", "Pair Δ", "p95 B", "p95 A", "Wins"]
stage_table = summarize(summary, ["TAA", *labels], stages)
frame_table = summarize(summary, ["Frame", *labels], frames)
File.write("#{out}-frames.txt", raw.join("\n") + "\n")
File.write("#{out}-benchmark.txt", summary.join("\n") + "\n")
puts summary
body = <<~HTML
  #{focus_motion(orbit)}
  <section><article><small>02 &nbsp; / &nbsp; FIXED CAMERA</small><h2>When the camera stops</h2>
  <p>The sails, grass and flag keep moving. 1 uses selective recovery, 2 uses weighted recovery and 3 reads one history texel for stationary points. Object motion still uses the full footprint.</p>
  <p>Each score compares the same wind phases against another 25-sample reference.</p></article>#{fixed}</section>
  <section><article><small>03 &nbsp; / &nbsp; TEMPORAL AA</small><h2>Velocity and resolve</h2>
  <p>Travel switches from selective to weighted history. Fixed adds aligned sampling. Still holds time and the camera steady and tests reusing an empty velocity buffer.</p>
  <p>Before and After are medians in ms. Each stage ends with a GPU wait. Paired Δ is the median of after minus before for each pair. Wins counts faster pairs out of 288.</p></article>#{stage_table}</section>
  <section><article><small>04 &nbsp; / &nbsp; COMPLETE FRAME</small><h2>Through the final GPU wait</h2>
  <p>Separate runs include camera positioning, animation and drawing. They wait once at the end. The p95 columns show the slow end of each distribution, before and after. Small differences can reflect scheduling and system load.</p></article>#{frame_table}</section>
  <footer>Release build on #{CGI.escapeHTML(machine)}. Offscreen at 1440 × 900. Each timing trial uses two independent histories, ten warmup frames per view and 48 measured pairs per view. The first draw alternates each frame and reverses in round two.</footer>
HTML
write_study(out, version, "Focus on Windward", focus_panels, body, zoom: true)

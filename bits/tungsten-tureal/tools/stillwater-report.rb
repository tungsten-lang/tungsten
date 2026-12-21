#!/usr/bin/env ruby
require "cgi"
require_relative "study"
require_relative "backdrop"

dir = ARGV.fetch(0)
version = File.read("Bitfile")[/^version "([\d.]+)"/,1] or abort "Missing version"
out = "build/Stillwater-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
raw = ["Stillwater / Tureal #{version}", machine, "Saltglass at 1440 x 900. Times in ms.",
       "Mode frame side metrics calls submitted solid_triangles shadow_faces moving",
       "Reuse side 0 releases at resize. Side 1 retains up to 64 MiB for automatic resolution.",
       "Mirror side 0 renders at half raster dimensions. Side 1 uses quarter dimensions.",
       "stages = camera mirror setup_and_depth remaining. bench = wall thread submit wait.",
       "pixels metric = -1 (no depth query). Includes six warm-ups per clip.",
       "Reserve allocations_without allocations_with hits peak_idle_bytes"]
reuse = File.join(dir,"reuse")
pairs(reuse,"pixels",raw,"Reuse",warmups: true)
abort "Buffer check" unless raw.include?("PASS Sun, mirror, HDR, motion and final color")
timings = %w[Reuse Mirror].to_h do |mode|
  sets = %w[bench stages].map do |key|
    [1,2].flat_map { |i| pairs(File.join(dir,mode.downcase),"#{key}#{i}",raw,mode) }
  end
  [mode,sets]
end
counts = raw.grep(/^Reserve \d/)
abort "Unstable reserve count" unless counts.size == 5 && counts.uniq.one?
original, kept, hits, peak = counts.first.split.drop(1).map(&:to_i)
abort "Target reserve" unless hits.positive? && kept+hits == original && peak.between?(1,64*1024*1024)
record = File.readlines("#{dir}/tour.log",chomp: true).grep(/^(Frame |PASS )/)
abort "Incomplete film" unless record.grep(/^Frame /).size == 12 && record.grep(/^PASS Stillwater/).size == 2
quality = File.readlines("#{dir}/quality.log",chomp: true).grep(/^(Error |PASS )/)
abort "Missing mirror checks" unless quality.grep(/^PASS Three reflection/).one?
values = quality.grep(/^Error /).map do |row|
  _, frame, divisor, rms, changed, peak_step = row.split
  [Integer(frame),Integer(divisor),Float(rms),Integer(changed),Integer(peak_step)]
end
abort "Unmatched exposures" unless values.map { |r| r.first(2) } == [156,268,455,627].product([4,2])
File.write("#{out}-benchmark.txt",raw.join("\n")+"\n")
File.write("#{out}-frames.txt",(record+["Error frame divisor RGB_RMSE channels_over_8 max_step"]+quality).join("\n")+"\n")

auto, = timings["Reuse"]
mirrors, stages = timings["Mirror"]
resized = auto.select { |a,_| a[0]%4 == 0 }
reserve = [clocks("Resize CPU",resized,3),clocks("Other CPU",auto-resized,3),clocks("All CPU",auto,3),clocks("Wall",auto)]
reflection = [clocks("Mirror",stages,3),clocks("Wall",mirrors),clocks("CPU",mirrors,3)]
rounds = [["Reuse",auto],["Mirror",mirrors]].flat_map do |key,group|
  group.each_slice(120).with_index.map { |round,i| clocks("#{key} #{i+1}",round) }
end
scenes = ["Harbor","North","East","Return"]
errors = values.each_slice(2).with_index.map { |(q,h),i| [scenes[i],h[2],q[2],q[3]] }
order = File.read("tests/stillwater.route").split.size
panels = [
  ["Harbor","build/mirror-156-1","Stillwater at dusk. Look below the cyan pier light and the red channel marker. The reflection surface is 1440 × 900."],
  ["Half","build/mirror-156-2","The same instant with a 720 × 450 reflection. The main camera stays at 1440 × 900 in all three views."],
  ["Quarter","build/mirror-156-4","At 360 × 225 the reflected lanterns soften and narrow posts can disappear. Use the detail switch and change views."],
  ["Source","build/stillwater-source","The virtual camera below the water looks up at the islands. Empty sky appears in dark blue. The ocean flips the source vertically and distorts it with waves."],
  ["Lagoon","build/mirror-627-1","A seven-day crossing. Trade for a prism, build a bridge, light three towers and bring one crew home. The winning test route uses #{order} orders."],
  ["Editor","build/stillwater-editor","Tides → Waves → Finish. Change the reflected highlights independently of wave direction, speed, height, foam and color. Undo, save, reopen or playtest the chart."]
]
measurements = <<~HTML
  <section><article><small>01 / Water detail</small><h2>What gets softer?</h2>
  <p>Each shot uses the first unjittered sample of a frozen frame with the interface hidden. Half and Quarter show root mean square RGB error against a full-size mirror in 8-bit display units. The last column counts quarter-size channels that changed by over eight steps out of 3,888,000. Most of the picture stays unchanged.</p>
  <p>Returning to full resolution restored every byte in all four shots.</p></article>
  #{table(["Shot","Half","Quarter","Over 8"],errors)}</section>
  <section><article><small>02 / Saltglass at native size</small><h2>Mirror cost</h2>
  <p>The quarter-size mirror shades one fourth as many target pixels as Half. Geometry and the 1440 × 900 main camera stay fixed. Only the first row waits for GPU completion after each pass. The others measure an entire offscreen frame or its CPU time.</p></article>
  #{table(["Median ms","Half","Quarter","Paired Δ"],reflection)}</section>
  <section><article><small>03 / Automatic resolution</small><h2>#{hits} allocations avoided</h2>
  <p>We forced the Fast controller through a scale change every four frames, with pressure and recovery simulated outside the clocks. Across 150 frames the GPU allocated #{kept} surfaces instead of #{original}. Idle attachments peaked at #{format("%.2f",peak/1048576.0)} MiB. The 64 MiB cap excludes active surfaces and driver overhead.</p>
  <p>The sun, reflected view, HDR color, available motion, final image and stereo mix matched exactly. Resize CPU covers #{resized.size} timed frame pairs.</p></article>
  #{table(["Median ms","Release","Reuse","Paired Δ"],reserve)}</section>
  <section><article><small>04 / Run order</small><h2>Full frame timings</h2>
  <p>Each experiment used five clips, six warm-up frames and 24 timed pairs per clip. Players alternated order every frame and reversed order in round two. The last column is the median of changes within pairs. Negative means the second setting finished sooner.</p>
  <p>These wall times include a final GPU wait. They exclude screen presentation. Load varied, so small changes in either direction need another run.</p></article>
  #{table(["Median ms","First","Second","Paired Δ"],rounds)}</section>
  <footer>Release builds on #{CGI.escapeHTML(machine)}. The offline movie advances two simulation ticks per frame. Its fixed 30 fps playback does not measure live performance.</footer>
HTML
write_study(out,version,"Stillwater",panels,measurements,zoom: true)
puts [reserve,reflection,rounds,errors].map(&:inspect)

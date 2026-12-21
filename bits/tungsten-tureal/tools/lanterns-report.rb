#!/usr/bin/env ruby
require "cgi"
require_relative "study"

abort "Pass the shadow_layers log prefix and optionally an even round count" unless (1..2).cover?(ARGV.size)
rounds = Integer(ARGV.fetch(1, "4"))
abort "Use alternating pairs" unless rounds.positive? && rounds.even?
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Lanterns-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
conditions = ENV.fetch("TUREAL_BENCH_CONDITIONS", "")
modes = {"Layers" => %w[Redraw Cache], "Copies" => %w[Separate Grouped], "Disk" => %w[Fixed Soft]}

def quantile(values, q = 0.5)
  values.sort[(q * values.size).ceil - 1]
end

def table(headings, rows)
  labels = headings.map { |label| "<th>#{label}</th>" }.join
  body = rows.map do |row|
    cells = row.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join
    "<tr>#{cells}</tr>"
  end.join
  "<table><thead><tr>#{labels}</tr></thead><tbody>#{body}</tbody></table>"
end

def read_round(file, mode, round, raw)
  lines = File.readlines(file, chomp: true)
  rows = lines.grep(/^#{mode} /)
  result = lines.grep(/^PASS #{mode} 48 pairs/)
  abort "Incomplete #{file}" unless rows.size == 96 && result.size == 1
  raw.push("Round #{round+1}", *rows, *result)
  rows.each_slice(2).with_index.map do |pair, i|
    data = pair.each_with_index.map do |line, k|
      _, frame, side, *numbers = line.split
      abort "Camera or order #{line}" unless frame == (593+i).to_s && side == ((round+i+k)%2).to_s && numbers.size == 14
      values = numbers.each_with_index.map { |x, j| j < 4 ? Float(x) : Integer(x) }
      wall, cpu, wait, submit, calls, triangles, copies, pixels, faces = values
      abort "Bad metrics #{line}" unless values.all? { |x| x.finite? && x >= 0 } &&
        wall >= wait && wall >= submit && cpu.positive? && submit.positive? &&
        calls.positive? && triangles.positive? && faces.positive? && (copies.zero? == pixels.zero?)
      values
    end
    data.reverse! if (round+i).odd?
    a, b = data
    abort "Scene mismatch #{file}" unless a.drop(8) == b.drop(8) && b[6].between?(1,b[8]-1)
    case mode
    when "Layers"
      abort "Redraw mismatch" unless a[6].zero? && a[4] > b[4] && a[5] > b[5]
    when "Copies"
      abort "Restores mismatch" unless a[6] == a[8] && a[4,2] == b[4,2] && b[7] <= a[7]*4
    when "Disk"
      abort "Filter mismatch" unless a.drop(4) == b.drop(4)
    end
    data
  end
end

raw = ["Mode frame variant frame_ms thread_ms final_wait_ms lamp_submit_ms lamp_calls lamp_triangles blits pixels faces camera_triangles sun_triangles camera_draws sun_draws moving"]
summary = ["Lanterns / Tureal #{version} / #{machine}", "Windward dusk at 1440 x 900, release, offscreen, #{rounds} rounds of 48 frame pairs per comparison.", conditions]
times, work, paired, trials = [], [], [], []
reference = nil
modes.each do |mode, names|
  runs = rounds.times.map { |r| read_round("#{ARGV[0]}-#{mode}-#{r+1}.log", mode, r, raw) }
  counts = runs.map { |run| run.map { |pair| pair.map { |values| values.drop(4) } } }
  abort "Submission counts changed across trials" unless counts.uniq.size == 1
  cache = counts.first.map(&:last)
  reference ||= cache
  abort "Different scenes" unless reference == cache
  pairs = runs.flatten(1)
  pairs.transpose.each_with_index do |values, side|
    name = names.fetch(side)
    wall, cpu, wait, submit, calls, triangles, copies, pixels, faces = values.transpose
    times << [name, quantile(wall), quantile(wall,0.95), quantile(cpu), quantile(wait)]
    work << [name, quantile(submit), quantile(calls), quantile(triangles), quantile(copies)]
    summary << format("%-10s frame p50/p95 %.2f %.2f   thread %.2f   wait %.2f", *times.last)
    summary << format("           lamp submit %.2f   draws %d   triangles %d   blits %d   pixels %d   faces %d", *work.last.drop(1), quantile(pixels), quantile(faces))
  end
  diffs = pairs.map { |a,b| b.first-a.first }
  slow = pairs.transpose.map { |s| s.count { |frame| frame.first > 1000.0/30 } }
  paired << [names.last, "#{diffs.count(&:negative?)}/#{diffs.size}", quantile(diffs), *slow]
  summary << format("%s faster %s   paired change %+.2f ms   over 33.33 ms %d to %d", *paired.last)
  runs.each_with_index do |run, i|
    times_per_round = run.transpose.flat_map do |samples|
      values = samples.map(&:first)
      [quantile(values), quantile(values,0.95)]
    end
    trials << ["#{names.last} #{i+1}", *times_per_round]
    summary << format("  %s   A p50/p95 %.2f %.2f   B p50/p95 %.2f %.2f", *trials.last)
  end
end
File.write("#{out}-frames.txt",raw.join("\n")+"\n")
File.write("#{out}-benchmark.txt",summary.join("\n")+"\n")
puts summary

panels = [
  ["West light","build/lanterns-78","The tide turns at West light. The display counts lamp draws. Each turquoise square marks one updated cube face."],
  ["Cached","build/lanterns-100","Two copies restore the static shadows. The moving pennants still cast a fresh shadow every frame."],
  ["Fixed","build/lanterns-still-0","A single lamp illuminates the causeway. Look below the flag at the pole and the outline of the cloth."],
  ["Split","build/lanterns-still-1","Fixed on the left, soft on the right. Both halves sample the same distance maps at the same instant."],
  ["Soft","build/lanterns-still-2","The shadow widens beneath the pennant. The foot of the pole stays sharp. Switch back to Fixed for the same moment."],
  ["Windward","build/lanterns-497","All lamps, the sweeping beacons and the sea. In the game or editor, open F3 and press U to isolate the nearest stationary lamp."]
]
measurements = <<~HTML
  <section><article><small>01 / Rendering work</small><h2>What changes at dusk</h2>
  <p>Compare adjacent rows. Redraw submits all casters on the affected faces. Cache restores a static layer first. Separate and Grouped compare one copy per face with copies across neighboring faces. Fixed and Soft compare the receiver filters with the cache on.</p>
  <p>Submit is elapsed time issuing lamp work, including any driver stalls. All times are in milliseconds. The tour moves one lamp for the close-up. The timing route uses the original Windward layout.</p></article>
  #{table(%w[Mode Submit Draws Tris Copies],work)}</section>
  <section><article><small>02 / Full frame</small><h2>How long a frame took</h2>
  <p>Each pair includes two simulation ticks, stereo mixing and rendering through the final GPU wait. Thread measures CPU time on the calling thread. Wait includes the final synchronization. Neither includes image readbacks.</p>
  <p>p50 is the median. Five percent of frames took about the p95 time or longer. Thread and wait show medians.</p></article>
  #{table(%w[Mode p50 p95 Thread Wait],times)}</section>
  <section><article><small>03 / Frame pairs</small><h2>Same camera, same wind</h2>
  <p>Faster counts frames where the second mode beat the first. Change is the median of individual differences, in milliseconds. A and B count frames over 33.33 ms before and after each switch. Soft shadows are optional.</p></article>
  #{table(%w[Mode Faster Change A B],paired)}</section>
  <section><article><small>04 / Variability</small><h2>Every round</h2>
  <p>Two independent players alternate which renders first. Each round reverses the initial order and includes nine warm-up frames per player. A is Redraw, Separate or Fixed. B is the mode named in the table.</p>
  <p>Release build on #{CGI.escapeHTML(machine)}. #{CGI.escapeHTML(conditions)}</p></article>
  #{table(["Round","A p50","A p95","B p50","B p95"],trials)}</section>
  <footer>Windward dusk · 1440 × 900 offscreen · #{rounds*48} pairs per comparison · Raw samples and checks are in Reference.</footer>
HTML
write_study(out,version,"Lanterns at dusk",panels,measurements,zoom: true)

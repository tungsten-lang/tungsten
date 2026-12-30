# frozen_string_literal: true

require "csv"

def median(a)
  sorted = a.sort
  (sorted.fetch((a.size - 1) / 2) + sorted.fetch(a.size / 2)) / 2.0
end

def delta(a, b)
  return unless a && b

  ratios = a.zip(b).filter_map { |x, y| 100.0 * (x - y) / y if y.positive? }
  median(ratios) unless ratios.empty?
end

def percent(value)
  return "—" unless value
  return "0.00%" if value.abs < 0.005

  format(value < -99.995 ? "%+.6f%%" : "%+.2f%%", value)
end

def samples(file, rounds, count)
  rows = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  arithmetic = rows.headers.include?("w_ns")
  columns = if arithmetic
              %w[w_ns llvm_ns b_ns old_ns old_llvm_ns]
            else
              %w[cinder_ns clang_ns blood_ns old_cinder_ns old_clang_ns]
            end
  data = rows.group_by { |r| r.fetch("case") }
  raise "wrong case count in #{file}" if count && data.size != count

  data.sort.to_h do |name, group|
    raise "#{file} #{name} rounds" unless group.map { |r| Integer(r.fetch("round")) }.sort == (1..rounds).to_a
    group.group_by { |r| r["seed"] }.each_value do |subset|
      raise "#{file} #{name} checksum" unless subset.map { |r| Integer(r.fetch("checksum")) }.uniq.one?
    end
    unit, divisor = if name == "increment"
                      ["µs total", 1000]
                    elsif %w[buffer bytes lcg idiv].include?(name)
                      ["ns total", 1]
                    elsif arithmetic && !name.include?("-")
                      ["ms total", 1_000_000]
                    else
                      [file.end_with?("batches") ? "ns/batch" : "ns", nil]
                    end
    times = columns.map do |key|
      next if key == "blood_ns" && (!rows.headers.include?(key) || %w[mono alternating].include?(name))

      group.map { |r| Integer(r.fetch(key)).fdiv(divisor || Integer(r.fetch("iterations"))) }
    end
    [name, [unit, *times]]
  end
end

files = {
  "newtree" => [40, 5], "newtree-controls" => [30, 6], "newtree-recovery" => [40, 5],
  "newtree-current" => [40, 5], "rebuilt-short-loops" => [120, 2], "rebuilt-short" => [80, 3],
  "rebuilt-batches" => [100, 3], "rebuilt-long-batches" => [120, 3],
  "rebuilt-long" => [80, 3], "rebuilt-buffer" => [120, 2],
  "rebuilt-results" => [10, 120], "rebuilt-flow" => [20, 11], "rebuilt-append" => [20, 7],
  "rebuilt-pairs" => [20, 7], "rebuilt-alternating" => [20, 1], "rebuilt-close" => [20, 6],
  "replay" => [25, 5], "checkout" => [25, 5], "targets" => [40, 5],
  "recovery" => [40, 5], "current" => [40, 5],
  "results" => [10, 120], "flow" => [20, 11], "append" => [20, 7], "pairs" => [20, 7],
  "alternating" => [20, 1], "close" => [20, 5],
  "cold-recovery" => [240, 1], "cold-checkout" => [240, 1],
  "near-byteshift" => [30, 3], "near-checkout" => [30, 3],
  "short-loops" => [120, 3], "small-controls" => [30, 4],
  "shifts" => [35, 3], "confirm-shifts" => [30, 3], "shift-widths" => [12, 20],
  "xor" => [35, 3], "confirm-xor" => [35, 3], "controls" => [30, 6],
  "increment" => [100, 1], "confirm-increment" => [100, 1],
  "batches" => [100, 3], "long-batches" => [60, 3], "fresh-batches" => [5, 1],
  "buffer" => [120, 1], "wide-buffer" => [60, 1], "sieve" => [60, 1],
  "dispatch" => [20, 11], "byte-long" => [20, 3], "append-repeat" => [60, 15],
  "byte-repeat" => [60, 3], "byte-check" => [80, 3], "short-check" => [80, 3],
  "early-controls" => [30, 6], "outline16" => [12, 8], "inline" => [20, 8],
  "width" => [14, 8], "lane" => [14, 8]
}
runs = files.to_h { |file, shape| [file, samples(file, *shape)] }
puts <<~TEXT
  # Apple M3 Max release measurements

  [Analysis and reproduction](README.md)

  Each workload counts once per build. Receiver dispatch has no Blood
  equivalent. Repeats and placement experiments are excluded.

  | Build | Backend | Reference | Faster | Tied | Slower |
  |---|---|---|---:|---:|---:|
TEXT
names = %w[Unit Cinder Clang Blood]
{ "Rebuilt" => "rebuilt-", "Original" => "" }.each do |name, prefix|
  main = %w[results flow append pairs alternating].flat_map { |file| runs.fetch(prefix + file).values }
  [[1, 3], [2, 3], [1, 2]].each do |i, j|
    changes = main.filter_map { |row| delta(row[i], row[j]) }
    raise "incomplete comparison" unless changes.size == (j == 3 ? 144 : 146)

    counts = [changes.count(&:negative?), changes.count(&:zero?), changes.count(&:positive?)]
    puts "| #{name} | #{names[i]} | #{names[j]} | #{counts.join(' | ')} |"
  end
end

def pooled(runs, files, key, label = key)
  rows = files.map { |file| runs.fetch(file).fetch(key) }
  raise "unit mismatch" unless rows.map(&:first).uniq.one?

  w, llvm, b, before, before_llvm = rows.transpose.drop(1).map { |a| a.flatten.compact }
  fields = [label, rows.first.first, w.size]
  [[w, before], [llvm, before_llvm]].each do |now, old|
    fields << format("%.4f → %.4f", median(old), median(now))
    fields << percent(delta(now, old))
    fields << now.zip(old).count { |x, y| x < y }
  end
  fields << (b.empty? ? "—" : format("%.4f", median(b)))
  puts "| #{fields.join(' | ')} |"
end

puts <<~TEXT

  ## Rebuild, focused checks against byteshift

  Changes are paired medians. Wins count strictly faster rounds on the
  same backend. The final six rows give nanoseconds per byte at 400k and 4M bytes.

  | Workload | Unit | Rounds | Cinder before → after | Change | Wins | Clang before → after | Change | Wins | Blood |
  |---|---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
%w[newtree newtree-controls rebuilt-batches rebuilt-long-batches rebuilt-buffer rebuilt-flow].each do |file|
  runs.fetch(file).each_key do |key|
    next if file == "rebuilt-flow" && !%w[mono alternating].include?(key)
    next if file == "newtree-controls" && key == "buffer"
    next if file == "rebuilt-long-batches" && key != "fresh"

    label = file == "rebuilt-long-batches" ? "fresh, 8,192" : key
    pooled(runs, [file], key, label)
  end
end
%w[append pairs alternating].zip(%w[append-1 pair-1 alternating-1]).each do |file, key|
  pooled(runs, ["rebuilt-#{file}", "rebuilt-short"], key, "#{key}, 400k")
  pooled(runs, ["rebuilt-long"], key, "#{key}, 4M")
end

puts <<~TEXT

  ## Original build, focused checks against byteshift

  Each row uses paired rounds. Times are normalized before pooling. Wins
  count strictly faster rounds against the same backend. The 400k and 4M
  append rows measure nanoseconds per logical byte. Cold increment includes
  constructing the initial value and performing the folded addition.

  | Workload | Unit | Rounds | Cinder before → after | Change | Wins | Clang before → after | Change | Wins | Blood |
  |---|---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
pooled(runs, %w[targets], "square-256-256")
%w[xor shifts increment].each do |file|
  runs.fetch(file).each_key do |key|
    files_for_key = [file, "confirm-#{file}"]
    files_for_key << "targets" if runs.fetch("targets").key?(key)
    pooled(runs, files_for_key, key)
  end
end
%w[buffer wide-buffer sieve].each do |file|
  runs.fetch(file).each_key { |k| pooled(runs, [file], k, file == "wide-buffer" ? "buffer 64 KiB" : k) }
end
runs.fetch("batches").each_key { |k| pooled(runs, ["batches"], k, "#{k}, short") }
pooled(runs, ["long-batches"], "fresh", "fresh, 8,192")
pooled(runs, ["fresh-batches"], "fresh", "fresh, 128 with Blood")
runs.fetch("controls").each_key { |k| pooled(runs, %w[controls], k) unless k.start_with?("shl-") }
%w[mono alternating].each { |k| pooled(runs, %w[flow dispatch], k) }
%w[append pairs alternating].zip(%w[append-1 pair-1 alternating-1]).each do |file, k|
  pooled(runs, [file, "append-repeat", "short-check"], k, "#{k}, 400k")
  pooled(runs, %w[byte-long byte-repeat byte-check], k, "#{k}, 4M")
end

cold = CSV.read(File.join(__dir__, "cold.csv"), headers: true)
raise "cold rounds" unless cold.map { |row| Integer(row["round"]) } == (1..275).to_a

columns = cold.headers[3...-1]
cold.each do |row|
  raise "cold order" unless row["order"].split("/").sort == columns.sort
  raise "cold answer" unless Integer(row["checksum"]) == ((1 << 4096) + 500_000) % 1_000_000_007
end
puts <<~TEXT

  ## Cold increments across five builds

  [275 rounds](cold.csv) rotated all programs within each round. Each
  sample ran in a new process. Times are medians in µs per program.
  Changes compare the rebuild with each reference within each round.
  Blood took #{format("%.2f", median(cold["blood"].map(&:to_i)) / 1e6)} ms.

  | Backend | Earlier | Previous | Checkout | Original | Rebuilt | vs earlier | vs previous | vs checkout |
  |---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
%w[cinder clang].each do |backend|
  groups = %w[oddwidths byteshift checkout final rebuilt].map do |build|
    cold["#{build}_#{backend}"].map { |n| Integer(n) / 1000.0 }
  end
  times = groups.map { |a| format("%.4f", median(a)) }
  deltas = groups.take(3).map { |a| percent(delta(groups.last, a)) }
  puts "| #{[backend.capitalize, *times, *deltas].join(' | ')} |"
end

puts <<~TEXT

  ## Per-run tables

  Each percentage is the median of the elapsed-time changes within a round.
  Negative is faster. Rounds with a zero denominator are excluded from
  ratios. Links open raw measurements. Replay compares byteshift with
  oddwidths. Checkout compares this task's starting build with byteshift.
  Newtree and rebuilt tables use the rebuild. Newtree-recovery compares
  that rebuild with oddwidths. Recovery compares the
  original build of these changes with oddwidths, and current compares
  it with the starting checkout. Cold-recovery uses oddwidths, while
  cold-checkout, near-checkout and newtree-current use the starting checkout. The other
  tables use byteshift as the previous Tungsten release.
  The last five tables are development trials,
  described in the [placement study](PLACEMENT.md).
TEXT
runs.each do |file, data|
  base = case file
         when "replay", "recovery", "cold-recovery", "newtree-recovery" then "oddwidths"
         when "current", "cold-checkout", "near-checkout", "newtree-current" then "checkout"
         else "byteshift"
         end
  puts "\n### [#{file}](#{file}.csv) · #{files.fetch(file).first} rounds\n\n"
  puts "| Case | Unit | Cinder | vs #{base} | vs Clang | vs Blood | Clang | vs #{base} | vs Blood | Blood |"
  puts "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"
  data.each do |key, (unit, w, llvm, b, old, old_llvm)|
    time = ->(a) { a ? format("%.6g", median(a)) : "—" }
    cells = [key, unit, time.call(w), percent(delta(w, old)), percent(delta(w, llvm)), percent(delta(w, b)),
             time.call(llvm), percent(delta(llvm, old_llvm)), percent(delta(llvm, b)), time.call(b)]
    puts "| #{cells.join(' | ')} |"
  end
end

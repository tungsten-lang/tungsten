# frozen_string_literal: true

require "csv"

def median(items)
  a = items.sort
  (a.fetch((a.size - 1) / 2) + a.fetch(a.size / 2)) / 2.0
end

def delta(a, b)
  return unless b

  ratios = a.zip(b).filter_map { |x, y| 100.0 * (x - y) / y if y.positive? }
  median(ratios) unless ratios.empty?
end

def pct(v)
  v ? format("%+.2f%%", v) : "—"
end

def read_csv(file)
  CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
end

def cases(file, rounds, count)
  rows = read_csv(file)
  rows.group_by { |r| [r.fetch("case"), r["seed"]] }.each do |key, samples|
    checks = samples.map { |r| Integer(r.fetch("checksum")) }.uniq
    raise "#{file} mismatched checksums for #{key}" unless checks.one?
  end
  arith = rows.headers.include?("w_ns")
  names = if arith
            %w[w_ns llvm_ns b_ns old_ns old_llvm_ns]
          else
            %w[cinder_ns clang_ns blood_ns old_cinder_ns old_clang_ns]
          end
  groups = rows.group_by { |r| r.fetch("case") }
  raise "#{file} case count #{groups.size}" unless groups.size == count

  groups.sort.to_h do |key, samples|
    raise key unless samples.map { |r| Integer(r.fetch("round")) }.sort == (1..rounds).to_a
    raise key unless samples.map { |r| r.fetch("iterations") }.uniq.one?

    unit, divisor = if key == "increment"
                      ["µs total", 1_000]
                    elsif arith && !key.include?("-")
                      ["ms total", 1_000_000]
                    else
                      [file == "batches" ? "ns/batch" : "ns", Integer(samples.first.fetch("iterations"))]
                    end
    series = names.map do |name|
      next if name == "blood_ns" && (file == "batches" || %w[mono alternating].include?(key))

      samples.map { |r| Integer(r.fetch(name)).fdiv(divisor) }
    end
    [key, [unit, *series]]
  end
end

files = {
  "targets" => [25, 7], "confirm" => [40, 3],
  "pre-stack" => [30, 3], "pre-stack-busy" => [30, 3], "pre-stack-confirm" => [40, 3],
  "controls" => [30, 10], "parse" => [30, 2], "widths" => [15, 17], "neighbors" => [40, 2],
  "switch-4" => [20, 3], "switch-15" => [20, 11], "switch-25" => [20, 3],
  "repeat-4" => [20, 3], "repeat-15" => [20, 11], "repeat-25" => [20, 3],
  "recovery" => [24, 3], "recovery-switch" => [20, 3],
  "replay" => [20, 3], "replay-switch" => [20, 3],
  "replay-busy" => [18, 3], "replay-switch-busy" => [20, 3],
  "flow" => [20, 11], "append" => [20, 7], "pairs" => [20, 7], "alternating" => [20, 1],
  "byte-long" => [20, 3], "append-repeat" => [60, 15], "byte-repeat" => [60, 3], "byte-check" => [80, 3],
  "results" => [10, 120], "square" => [30, 1], "increment" => [100, 1], "batches" => [20, 3]
}
results = cases("results", *files.fetch("results"))
close = %w[format-256-256 parse-256-256 recursion collatz sieve]
results.each do |key, (_, cinder, clang, blood)|
  close << key if [cinder, clang].any? { |times| delta(times, blood) >= -5 }
end
close = close.uniq.sort
if ARGV.include?("--repeat-filter")
  puts "^(#{close.map { |key| Regexp.escape(key) }.join('|')})$"
  exit
end
files["close"] = [20, close.length]
runs = files.to_h { |file, shape| [file, file == "results" ? results : cases(file, *shape)] }
raise "unexpected repeat" unless runs.fetch("close").keys.sort == close
main = %w[results flow append pairs alternating].flat_map { |name| runs.fetch(name).values }
puts <<~TEXT
  # Apple M3 Max release measurements

  [Analysis and reproduction](README.md)

  The head-to-head comparison counts each main workload once, including
  small differences and loops that compile away. It excludes the two
  receiver cases without a Blood equivalent and the additional checks.

  | Backend | Faster than Blood | Tied | Slower |
  |---|---:|---:|---:|
TEXT
%w[Cinder Clang].each_with_index do |name, i|
  values = main.filter_map { |row| delta(row[1 + i], row[3]) }
  raise "expected 144 comparisons" unless values.size == 144

  puts "| #{name} | #{values.count(&:negative?)} | #{values.count(&:zero?)} | #{values.count(&:positive?)} |"
end

def pooled(runs, files, name, label = name)
  entries = files.map { |file| runs.fetch(file).fetch(name) }
  raise "unit mismatch" unless entries.map(&:first).uniq.one?

  cinder, clang, blood, old_cinder, old_clang = entries.transpose.drop(1).map { |x| x.flatten.compact }
  row = ["`#{label}`", entries.first.first, cinder.size]
  [[cinder, old_cinder], [clang, old_clang]].each do |now, old|
    row << format("%.4f → %.4f", median(old), median(now))
    row << pct(delta(now, old))
    row << now.zip(old).count { |x, y| x < y }
  end
  row << (blood.empty? ? "—" : format("%.4f", median(blood)))
  puts "| #{row.join(' | ')} |"
end

puts <<~TEXT

  ## Focused repeats

  Each sample is normalized before pooling. Wins count paired rounds
  with less time than the same backend at the start of this change.
  The main suite, historical releases and intermediate builds are
  excluded from this table.

  | Workload | Unit | Rounds | Cinder before → after | Change | Wins | Clang before → after | Change | Wins | Blood |
  |---|---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
runs.fetch("confirm").each_key { |key| pooled(runs, %w[targets confirm], key) }
%w[xor-960-960 xor-1088-1088].each { |key| pooled(runs, %w[widths neighbors], key) }
runs.fetch("controls").each_key do |key|
  series = %w[controls]
  series << "parse" if key.start_with?("parse-")
  series << "targets" if key.start_with?("format-") && runs.fetch("targets").key?(key)
  pooled(runs, series, key)
end
%w[mono alternating].each { |name| pooled(runs, %w[switch-15 repeat-15], name) }
%w[append-1 pair-1 alternating-1].zip(%w[append pairs alternating]).each do |name, file|
  pooled(runs, [file, "append-repeat"], name, "#{name}, 400k")
  pooled(runs, %w[byte-long byte-repeat byte-check], name, "#{name}, 4M")
end
[4, 15, 25].each do |k|
  pooled(runs, ["switch-#{k}", "repeat-#{k}"], "sparse", "sparse, bit #{k}")
end

puts <<~TEXT

  ## [Sparse layout trial](placement.csv)

  Each row gives median nanoseconds per transition and the paired
  time change versus the original layout. The trials use four seeds
  and four million transitions per sample.

  | First bit | Layout | ns | Change | Wins in 24 |
  |---|---|---:|---:|---:|
TEXT
placements = read_csv("placement")
groups = placements.group_by { |row| Integer(row.fetch("label")) }
raise "missing windows" unless groups.keys.sort == [4, 15, 25]

groups.sort.each do |k, rows|
  raise "placement rounds" unless rows.map { |r| Integer(r.fetch("round")) }.sort == (1..24).to_a
  labels = placements.headers.drop(3)
  raise "placement order" unless rows.all? { |r| r.fetch("order").split("/").sort == labels.sort }

  base = rows.map { |r| Float(r.fetch("base")) }
  labels.each do |label|
    v = rows.map { |r| Float(r.fetch(label)) }
    wins = v.zip(base).count { |a, b| a < b }
    puts "| #{k} | `#{label}` | #{format('%.4f', median(v))} | #{pct(delta(v, base))} | #{wins} |"
  end
end

puts <<~TEXT

  ## Paired comparisons

  Times are medians. Percentages are median changes in elapsed time
  within paired rounds. Negative means faster. A zero reference time
  is omitted from ratios. Appends are per logical byte. Other ns
  timings are per operation. Increment covers 500,000 source increments.

  Recovery compares the final build against the predecessor of
  addloops. Replay compares addloops against that same predecessor.
  The busy runs are separate. Pre-stack tables measure the intermediate
  build before the decimal scratch change. Other tables compare the
  final release against addloops.
TEXT
runs.each do |file, data|
  base = file.start_with?("replay", "recovery") ? "predecessor" : "addloops"
  puts "\n### [#{file}](#{file}.csv) · #{files.fetch(file).first} rounds\n\n"
  puts "| Case | Unit | Cinder | vs #{base} | vs Blood | Clang | vs #{base} | vs Blood | Blood |"
  puts "|---|---|---:|---:|---:|---:|---:|---:|---:|"
  data.each do |key, (unit, cinder, clang, blood, old_cinder, old_clang)|
    time = ->(a) { a ? format("%.6g", median(a)) : "—" }
    cells = ["`#{key}`", unit, time.call(cinder), pct(delta(cinder, old_cinder)), pct(delta(cinder, blood)),
             time.call(clang), pct(delta(clang, old_clang)), pct(delta(clang, blood)), time.call(blood)]
    puts "| #{cells.join(' | ')} |"
  end
end

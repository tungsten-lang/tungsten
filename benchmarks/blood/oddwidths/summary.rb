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
  dir = ARGV.first == "--repeat-filter" ? ARGV.fetch(1, __dir__) : __dir__
  CSV.read(File.join(dir, "#{file}.csv"), headers: true)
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
                    elsif %w[buffer lcg].include?(key)
                      ["ns total", 1]
                    elsif arith && !key.include?("-")
                      ["ms total", 1_000_000]
                    else
                      [file.end_with?("batches") ? "ns/batch" : "ns", Integer(samples.first.fetch("iterations"))]
                    end
    series = names.map do |name|
      next if name == "blood_ns" && (file.end_with?("batches") || %w[mono alternating].include?(key))

      samples.map { |r| Integer(r.fetch(name)).fdiv(divisor) }
    end
    [key, [unit, *series]]
  end
end

files = {
  "xor" => [35, 3], "confirm-xor" => [40, 3],
  "increment" => [100, 1], "confirm-increment" => [110, 1], "batches" => [100, 3],
  "long-batches" => [60, 3],
  "sieve" => [60, 1], "confirm-sieve" => [60, 1],
  "controls" => [30, 6], "dispatch" => [20, 11],
  "expanded" => [30, 6], "typed-shift" => [25, 2], "shift" => [25, 2],
  "buffer" => [120, 1], "wide-buffer" => [60, 1],
  "flow" => [20, 11], "append" => [20, 7], "pairs" => [20, 7], "alternating" => [20, 1],
  "byte-long" => [20, 3], "append-repeat" => [60, 15], "byte-repeat" => [60, 3], "byte-check" => [80, 3],
  "results" => [10, 120], "trial-xor" => [35, 3], "trial-sieve" => [60, 1]
}
%w[replay recovery].each do |group|
  files["#{group}-xor"] = [30, 3]
  files["#{group}-sieve"] = [35, 1]
  files["#{group}-increment"] = [100, 1]
end
results = cases("results", *files.fetch("results"))
close = %w[format-256-256 parse-256-256 recursion collatz sieve]
results.each do |key, (_, cinder, clang, blood, old_cinder, old_clang)|
  close << key if [cinder, clang].any? { |times| (delta(times, blood) || 0) >= -5 }
  [[cinder, old_cinder], [clang, old_clang]].each do |now, old|
    next unless (delta(now, old) || 0) >= 5

    close << key if now.zip(old).count { |a, b| a > b } >= 7
  end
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

  Each main workload counts once, including small differences and
  loops that compile away. The two receiver cases have no Blood
  equivalent. The additional checks are excluded from these totals.

  | Backend | Reference | Faster | Tied | Slower |
  |---|---|---:|---:|---:|
TEXT
names = %w[Case Cinder Clang Blood]
[[1, 3], [2, 3], [1, 2]].each do |i, j|
  values = main.filter_map { |row| delta(row[i], row[j]) }
  raise "expected 144 comparisons" if j == 3 && values.size != 144

  puts "| #{names[i]} | #{names[j]} | #{values.count(&:negative?)} | #{values.count(&:zero?)} | #{values.count(&:positive?)} |"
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
  The dispatch and append rows include the first round sets from
  the main suite. Arithmetic and sieve rows use focused runs only.

  | Workload | Unit | Rounds | Cinder before → after | Change | Wins | Clang before → after | Change | Wins | Blood |
  |---|---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
%w[xor increment sieve].each do |file|
  runs.fetch(file).each_key { |key| pooled(runs, [file, "confirm-#{file}"], key) }
end
runs.fetch("batches").each_key do |key|
  pooled(runs, ["batches"], key, key == "fresh" ? "fresh, 128" : key)
end
pooled(runs, ["long-batches"], "fresh", "fresh, 8,192")
runs.fetch("controls").each_key { |key| pooled(runs, ["controls"], key) }
%w[mono alternating].each { |key| pooled(runs, %w[flow dispatch], key) }
%w[append-1 pair-1 alternating-1].zip(%w[append pairs alternating]).each do |name, file|
  pooled(runs, [file, "append-repeat"], name, "#{name}, 400k")
  pooled(runs, %w[byte-long byte-repeat byte-check], name, "#{name}, 4M")
end

puts <<~TEXT

  ## Paired comparisons

  Times are medians. Percentages are median changes in elapsed time
  within paired rounds. Negative means faster. A zero reference time
  is omitted from ratios. Appends are per logical byte. Other ns
  timings are per operation. Increment covers 500,000 source increments.

  Replay compares codeplace against addloops. Recovery compares
  this release against addloops. Trial and expanded compare two
  intermediate builds against codeplace. Typed-shift compares this
  release against expanded, before the typed shift change. Other
  tables compare this release against codeplace. Links lead to
  the individual samples.
TEXT
runs.each do |file, data|
  base = file.start_with?("replay", "recovery") ? "addloops" : "codeplace"
  base = "expanded" if file == "typed-shift"
  puts "\n### [#{file}](#{file}.csv) · #{files.fetch(file).first} rounds\n\n"
  puts "| Case | Unit | Cinder | vs #{base} | vs Clang | vs Blood | Clang | vs #{base} | vs Blood | Blood |"
  puts "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"
  data.each do |key, (unit, cinder, clang, blood, old_cinder, old_clang)|
    time = ->(a) { a ? format("%.6g", median(a)) : "—" }
    cells = ["`#{key}`", unit, time.call(cinder), pct(delta(cinder, old_cinder)), pct(delta(cinder, clang)), pct(delta(cinder, blood)),
             time.call(clang), pct(delta(clang, old_clang)), pct(delta(clang, blood)), time.call(blood)]
    puts "| #{cells.join(' | ')} |"
  end
end

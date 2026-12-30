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

def offsets(file, n)
  groups = read_csv(file).group_by { |r| Integer(r.fetch("shift")) }
  raise file unless groups.keys.sort == [4, 15, 25]

  puts "\n### [#{file}](#{file}.csv) · #{n} rounds\n\n"
  puts "| First bit | 0 | 8 | 16 | 24 | 32 | 40 | 48 | 56 |"
  puts "|---|---:|---:|---:|---:|---:|---:|---:|---:|"
  groups.sort.each do |shift, samples|
    by_offset = samples.group_by { |r| Integer(r.fetch("offset")) }
    raise file unless by_offset.keys.sort == 0.step(56, 8).to_a

    samples.group_by { |r| r.fetch("seed") }.each_value do |s|
      raise file unless s.map { |r| r.fetch("checksum") }.uniq.one?
    end
    cells = by_offset.sort.map do |offset, data|
      raise file unless data.map { |r| r.fetch("round").to_i }.sort == (1..n).to_a
      raise file unless data.all? { |r| r.fetch("address").hex % 64 == offset && r.fetch("words") == "38" }

      format("%.3f", median(data.map { |r| r.fetch("elapsed_ns").to_f / Integer(r.fetch("iterations")) }))
    end
    puts "| #{shift} | #{cells.join(' | ')} |"
  end
  groups.transform_values do |samples|
    samples.group_by { |r| r.fetch("round") }.values.map do |round|
      raise file unless round.map { |r| [r.fetch("seed"), r.fetch("iterations")] }.uniq.one?

      round.to_h { |r| [Integer(r.fetch("offset")), Integer(r.fetch("elapsed_ns"))] }
    end
  end
end

files = {
  "add" => [30, 5], "increment" => [80, 1], "batches" => [20, 3], "widths" => [20, 9],
  "add-repeat" => [40, 3], "increment-repeat" => [120, 1], "confirm" => [40, 5],
  "controls" => [30, 6], "switch-4" => [20, 3], "switch-15" => [20, 11], "switch-25" => [20, 3],
  "flow" => [20, 11], "append" => [20, 7], "pairs" => [20, 7], "alternating" => [20, 1],
  "byte-long" => [20, 3], "append-repeat" => [60, 15], "byte-repeat" => [60, 3],
  "byte-check" => [80, 3],
  "loopgrid-add" => [25, 1], "loopgrid-inc" => [60, 1], "smallwords-add" => [25, 1], "smallwords-inc" => [60, 1],
  "early-flow" => [20, 11], "early-switch-15" => [20, 11], "early-switch-25" => [20, 3],
  "late-switch-15" => [20, 11], "late-switch-25" => [20, 3], "late-add" => [30, 5], "late-increment" => [80, 1],
  "replay-widths" => [30, 3], "replay-increment" => [40, 1], "replay-switch" => [20, 3],
  "starting-widths" => [25, 3], "starting-increment" => [40, 1], "starting-switch" => [20, 3],
  "results" => [10, 120], "arithmetic-repeat" => [20, 7]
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

def pooled(runs, files, name)
  entries = files.map { |file| runs.fetch(file).fetch(name) }
  raise "unit mismatch" unless entries.map(&:first).uniq.one?

  cinder, clang, blood, old_cinder, old_clang = entries.transpose.drop(1).map { |x| x.flatten.compact }
  row = ["`#{name}`", entries.first.first, cinder.size]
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
[256, 1536, 1600].each { |n| pooled(runs, %w[add widths add-repeat], "add-#{n}-#{n}") }
pooled(runs, %w[increment increment-repeat], "increment")
%w[fresh borrowed carry].each { |name| pooled(runs, %w[batches], name) }
%w[parse-256-256 parse-1024-1024 shl-256-256 square-256-256 xor-1024-1024].each do |name|
  pooled(runs, %w[controls confirm], name)
end
%w[mono alternating].each { |name| pooled(runs, %w[switch-15], name) }
%w[append-1 pair-1 alternating-1].each { |name| pooled(runs, %w[byte-long byte-repeat byte-check], name) }

def cold_times(file, labels)
  samples = read_csv(file)
  raise "cold rounds" unless samples.map { |row| Integer(row.fetch("round")) } == (1..200).to_a
  samples.each_slice(labels.size) do |block|
    orders = block.map { |row| row.fetch("order").split("/") }
    raise "unbalanced order" unless (orders + orders.transpose).all? { |order| order.sort == labels.sort }
  end
  labels.to_h do |label|
    series = samples.map do |row|
      n = Integer(row.fetch("iterations"))
      raise "cold result" unless n == 500_000 && Integer(row.fetch("checksum")) == ((1 << 4096) + n) % 1_000_000_007

      Integer(row.fetch(label)).fdiv(1_000)
    end
    raise "cold timer" unless series.all?(&:positive?)

    [label, series]
  end
end

times = cold_times("cold", %w[smallwords loopgrid before late final])
earlier = cold_times("cold-late", %w[smallwords loopgrid before early final])
puts <<~TEXT

  ## [Fresh Cinder processes](cold.csv)

  All five programs ran once in each round, with no intervening Blood or
  Clang process. Each occupied each position 40 times. The final column
  counts the rounds won by the final build against each reference.

  | Cinder build | µs total | Final vs reference | Wins in 200 |
  |---|---:|---:|---:|
TEXT
current = times.fetch("final")
times.each do |name, ref|
  comparison = name == "final" ? "— | —" : "#{pct(delta(current, ref))} | #{current.zip(ref).count { |a, b| a < b }}"
  puts "| #{name} | #{format('%.4f', median(ref))} | #{comparison} |"
end

puts <<~TEXT

  In the [intermediate run](cold-late.csv), folding after inlining
  (`final` in that file) changed the time by
  #{pct(delta(earlier.fetch("final"), earlier.fetch("early")))} compared
  with the arithmetic changes alone (`early`).

  ## Sparse switch placement

  Each cell shows median ns per transition. The column is the linked
  loop address modulo 64. Each row varies the placement of the same
  38 instructions with four initial states.
TEXT
grids = [offsets("offsets", 16), offsets("offsets-repeat", 24),
         offsets("offsets-early", 24), offsets("offsets-late", 24), offsets("offsets-final", 24)]
puts <<~TEXT

  ### Paired placement differences

  Each comparison uses the same round, build and initial state.
  Wins count the rounds faster than offset zero.

  | First bit | 32 vs 0 | Wins | 48 vs 0 | Wins |
  |---|---:|---:|---:|---:|
TEXT
[4, 15, 25].each do |shift|
  rounds = grids.flat_map { |grid| grid.fetch(shift) }
  cells = [32, 48].flat_map do |offset|
    a, b = rounds.map { |row| [row.fetch(offset), row.fetch(0)] }.transpose
    [pct(delta(a, b)), "#{a.zip(b).count { |x, y| x < y }}/#{rounds.size}"]
  end
  puts "| #{shift} | #{cells.join(' | ')} |"
end

puts <<~TEXT

  ## Paired comparisons

  Times are medians. Percentages are median changes in elapsed time
  within each paired round. Negative means faster. A zero reference
  time is omitted when calculating percentages. The increment row
  covers 500,000 source increments, including initialization. Each
  batch covers 500,000 to 500,003 source increments. Appends are
  per logical byte. Other ns timings are per operation.
TEXT
runs.each do |file, data|
  base = case file
         when /^loopgrid-/, /^starting-/ then "loopgrid"
         when /^smallwords-/, /^replay-/ then "smallwords"
         else "before"
         end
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

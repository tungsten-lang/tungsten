# frozen_string_literal: true

require "csv"

def median(a)
  values = a.sort
  (values.fetch((a.size - 1) / 2) + values.fetch(a.size / 2)) / 2.0
end

def delta(a, b)
  return unless b

  changes = a.zip(b).filter_map { |x, y| 100.0 * (x - y) / y if y.positive? }
  median(changes) unless changes.empty?
end

def percent(x)
  x ? format("%+.3f%%", x) : "—"
end

def measurements(name)
  csv = CSV.read(File.join(__dir__, "#{name}.csv"), headers: true)
  csv.group_by { |r| [r.fetch("case"), r["seed"]] }.each do |key, rows|
    checks = rows.map { |r| Integer(r.fetch("checksum")) }.uniq
    raise "#{name} inconsistent checksums for #{key}" unless checks.one?
  end
  csv
end

def read_cases(name, n, count)
  csv = measurements(name)
  general = csv.headers.include?("w_ns")
  columns = if general
              %w[w_ns llvm_ns b_ns old_ns old_llvm_ns]
            else
              %w[cinder_ns clang_ns blood_ns old_cinder_ns old_clang_ns]
            end
  grouped = csv.group_by { |r| r.fetch("case") }
  raise "#{name} case count" unless grouped.size == count

  grouped.sort.to_h do |key, rows|
    raise key unless rows.map { |r| Integer(r["round"]) }.sort == (1..n).to_a
    raise key unless rows.map { |r| r["iterations"] }.uniq.one?

    ms = general && !key.include?("-")
    divisor = ms ? 1_000_000 : Integer(rows.first.fetch("iterations"))
    times = columns.map do |col|
      next if col == "blood_ns" && %w[mono alternating].include?(key)

      rows.map { |r| Integer(r.fetch(col)) }
    end
    [key, [ms ? "ms" : "ns", divisor, *times]]
  end
end

files = {
  "reproduce" => [30, 3], "targets" => [30, 3], "recovery" => [25, 3],
  "followup" => [25, 8],
  "recheck" => [20, 15], "flow-long" => [20, 11], "byte-long" => [20, 3],
  "flow" => [20, 11], "flow-4" => [20, 3], "flow-25" => [20, 3],
  "append-repeat" => [60, 15], "byte-repeat" => [60, 3],
  "append" => [20, 7], "pairs" => [20, 7], "alternating" => [20, 1], "results" => [10, 120]
}
runs = files.to_h { |key, spec| [key, read_cases(key, *spec)] }
puts <<~TEXT
  # Release timings on Apple M3 Max

  [Findings and reproduction](README.md)

  Each workload counts once. Dynamic dispatch and the extra control and
  placement runs are excluded from the head-to-head totals. Wins use
  strictly lower paired time, including differences smaller than 1%.

  | Backend | Faster than Blood | Tied | Slower |
  |---|---:|---:|---:|
TEXT
main = %w[results flow append pairs alternating].flat_map { |key| runs.fetch(key).values }
%w[Cinder Clang].each_with_index do |backend, i|
  changes = main.filter_map { |row| delta(row[2 + i], row[4]) }
  raise "unmatched cases" unless changes.size == 144

  puts "| #{backend} | #{changes.count(&:negative?)} | #{changes.count(&:zero?)} | #{changes.count(&:positive?)} |"
end
puts <<~TEXT

  ## Loop placement

  Each cell shows median ns/op at one measured loop offset modulo 64
  [before](before.csv) and [after](after.csv) the changes.

  | Offset | 128-bit multiply | 256-bit multiply | 256-bit XOR |
  |---:|---:|---:|---:|
TEXT
def placement_grid(name, cases)
  rows = measurements(name)
  raise name unless rows.size == cases.size * 16 * 16

  rows.group_by { |r| [r["case"], Integer(r["offset"])] }.transform_values do |group|
    raise name unless group.map { |r| r["round"].to_i }.sort == (1..16).to_a
    raise name unless group.all? { |r| r["address"].hex % 64 == r["offset"].to_i }

    format("%.3f", median(group.map { |r| Float(r["elapsed_ns"]) / Integer(r["iterations"]) }))
  end
end

def placement_table(cases, prefix = "")
  grids = %w[before after].map { |run| placement_grid(prefix + run, cases) }
  16.times do |i|
    values = cases.map { |key| grids.map { |grid| grid.fetch([key, 4 * i]) }.join(" → ") }
    puts "| #{4 * i} | #{values.join(' | ')} |"
  end
end

placement_table(%w[mul-128 mul-256 xor-256])
puts <<~TEXT

  Secondary controls use the same executables
  [before](controls-before.csv) and [after](controls-after.csv).

  | Offset | 128-bit square | 256-bit square | 1,024-bit XOR | 4,096-bit XOR |
  |---:|---:|---:|---:|---:|
TEXT
placement_table(%w[square-128 square-256 xor-1024 xor-4096], "controls-")

puts <<~TEXT

  ## One-byte appends

  The following rows pool the original 20 paired rounds with 60 repeats.
  Timings are ns per logical byte. A folded loop can do many writes in a
  single operation.

  | Case | Bytes | Cinder | vs prior | Clang | vs prior | Blood |
  |---|---:|---:|---:|---:|---:|---:|
TEXT
{ "append-1" => "append", "pair-1" => "pairs", "alternating-1" => "alternating" }.each do |key, group|
  [[group, "append-repeat"], ["byte-long", "byte-repeat"]].each do |first, more|
    a = runs[first].fetch(key)
    b = runs[more].fetch(key)
    raise key unless a[0, 2] == b[0, 2]

    n = a[1]
    cinder, clang, blood, old_cinder, old_clang = a.drop(2).zip(b.drop(2)).map { |x, y| x + y }
    time = ->(times) { format("%.4f", median(times) / n) }
    cells = ["`#{key}`", n, time.call(cinder), percent(delta(cinder, old_cinder)),
             time.call(clang), percent(delta(clang, old_clang)), time.call(blood)]
    puts "| #{cells.join(' | ')} |"
  end
end

puts <<~TEXT

  ## Paired results

  Times are medians in ns per logical operation or ms for the complete
  workload. Percentages are the median within-round change in time.
  Negative values mean faster. Zero denominators are excluded from
  ratios. The reproduction and recovery runs use the earlier fast build
  as their reference. All other runs use the preceding build.
TEXT
runs.each do |file, rows|
  puts "\n### [#{file}](#{file}.csv) · #{files.fetch(file).first} rounds\n\n"
  puts "| Case | Unit | Cinder | vs prior | vs Blood | Clang | vs prior | vs Blood | Blood |"
  puts "|---|---|---:|---:|---:|---:|---:|---:|---:|"
  rows.each do |key, (unit, divisor, w, clang, blood, old_w, old_clang)|
    time = ->(a) { a ? format("%.6g", median(a) / divisor) : "—" }
    row = ["`#{key}`", unit, time.call(w), percent(delta(w, old_w)), percent(delta(w, blood)),
           time.call(clang), percent(delta(clang, old_clang)), percent(delta(clang, blood)), time.call(blood)]
    puts "| #{row.join(' | ')} |"
  end
end

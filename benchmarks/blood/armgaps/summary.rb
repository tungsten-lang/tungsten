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
                    elsif %w[buffer bytes lcg idiv inline callback].include?(name)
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

main = { "results" => [10, 120], "flow" => [20, 11], "append" => [20, 7],
         "pairs" => [20, 7], "alternating" => [20, 1] }
other = { "flow-4" => [20, 3], "flow-25" => [20, 3], "batches" => [100, 3], "long-batches" => [100, 3],
          "confirm" => [20, 25], "buffer" => [100, 2], "long" => [40, 3], "short" => [80, 15],
          "folded" => [100, 2] }
runs = main.merge(other).to_h { |file, shape| [file, samples(file, *shape)] }

puts <<~TEXT
  # Paired release results on Apple M3 Max

  [Assembly and findings](README.md)

  Every timing is a median. Each percentage is the median of the paired
  changes within the same round. Negative means faster. The gap compares
  Cinder to Clang, using Clang as the denominator. Each backend runs the
  same Tungsten source. The two receiver tests have no Blood analog.
  Append timings are per literal, including both writes in a pair as
  separate appends. The suffix gives the literal width in bytes.
  The main count excludes all repeat runs. Ties count as ties, even for
  tests where an optimizer removes a loop. Zero-time denominators are
  omitted from percentages, and raw measurements stay in the CSVs.

  | Comparison | Faster | Tied | Slower |
  |---|---:|---:|---:|
TEXT
rows = main.keys.flat_map { |file| runs.fetch(file).values }
[[1, 2, "Cinder vs Clang"], [1, 3, "Cinder vs Blood"], [2, 3, "Clang vs Blood"],
 [1, 4, "Cinder vs previous Cinder"], [2, 5, "Clang vs previous Clang"]].each do |i, j, label|
  changes = rows.filter_map { |row| delta(row[i], row[j]) }
  raise "incomplete comparison" unless changes.size == (j == 3 ? 144 : 146)
  puts "| #{label} | #{changes.count(&:negative?)} | #{changes.count(&:zero?)} | #{changes.count(&:positive?)} |"
end

def number(value)
  value ? format("%.5g", median(value)) : "—"
end

runs.each do |file, data|
  puts <<~TEXT

    ## [#{file}](#{file}.csv) · #{data.values.first[1].size} rounds

    | Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
    |---|---|---:|---:|---:|---:|---:|---:|---:|
  TEXT
  data.each do |name, (unit, cinder, clang, blood, old, old_llvm)|
    unit = "ns/append" if %w[append pairs alternating long short].include?(file)
    fields = [name, unit, number(cinder), percent(delta(cinder, old)), number(clang),
              percent(delta(clang, old_llvm)), number(blood), percent(delta(old, old_llvm)),
              percent(delta(cinder, clang))]
    puts "| #{fields.join(' | ')} |"
  end
end

controls = { "cold" => ["Cold increment", "Previous", 200],
             "cold-repeat" => ["Cold increment repeat", "Previous", 400],
             "latches" => ["Shared loop backedges", "Before sharing", 200] }
controls.each do |file, (title, prior, rounds)|
  cold = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise file unless cold["round"].map(&:to_i) == (1..rounds).to_a && cold["checksum"].uniq.one?

  puts "\n## [#{title}](#{file}.csv) · #{rounds} rounds\n\n"
  puts "| Backend | #{prior} µs | Current µs | Change | Blood µs |"
  puts "|---|---:|---:|---:|---:|"
  %w[cinder clang].each do |name|
    a, b, blood = ["start_#{name}", "final_#{name}", "blood"].map do |key|
      cold[key].map { |x| Integer(x) / 1000.0 }
    end
    puts "| #{name} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} | #{number(blood)} |"
  end
end

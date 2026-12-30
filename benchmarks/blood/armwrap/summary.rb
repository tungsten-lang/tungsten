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
          "confirm" => [20, 25], "sensitive" => [40, 14], "buffer" => [100, 2], "long" => [40, 3], "short" => [80, 15],
          "intermediate" => [20, 4], "workers" => [20, 4],
          "repeat-15" => [100, 5], "repeat-25" => [100, 3], "before-alignment" => [100, 3],
          "allocator-before" => [20, 3], "allocator" => [20, 3],
          "replay" => [20, 6], "recovery" => [30, 6], "folded" => [100, 2] }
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

  Most tables compare the new release with its immediate predecessor.
  Replay compares the immediate predecessor with the earlier release
  before the reported slowdowns. Recovery compares the new release
  with that same earlier release. The intermediate build still made
  two ordinary calls in the workers. Its first comparison uses the
  previous release as a control. The workers table measures the tail
  transfer change against that intermediate build. Allocator-before
  compares the workers build with the previous release. Allocator
  measures the change to the wide allocation path against the
  workers build. Before-alignment shows the bit-25 variant before
  aligning rotated sparse loops. The final build changed only the
  three Cinder flow binaries. [Hashes](binaries.csv) identify all
  six releases.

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
             "replay-cold" => ["Cold increment before changes", "Earlier", 150],
             "recovery-cold" => ["Cold increment recovery", "Earlier", 300] }
controls.each do |file, (title, prior, rounds)|
  cold = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise file unless cold["round"].map(&:to_i) == (1..rounds).to_a && cold["checksum"].uniq.one?

  raise file unless cold["iterations"].uniq == ["500000"]
  raise file unless cold["checksum"].uniq == [(((1 << 4096) + 500_000) % 1_000_000_007).to_s]
  puts "\n## [#{title}](#{file}.csv) · #{rounds} rounds\n\n"
  measured = file == "replay-cold" ? "Previous" : "Current"
  puts "| Backend | #{prior} µs | #{measured} µs | Change | Blood µs |"
  puts "|---|---:|---:|---:|---:|"
  %w[cinder clang].each do |name|
    a, b, blood = ["start_#{name}", "final_#{name}", "blood"].map do |key|
      cold[key].map { |x| Integer(x) / 1000.0 }
    end
    puts "| #{name} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} | #{number(blood)} |"
  end
end

# One clock tick can change the sign of a first-use comparison. Put
# all three releases in every round and balance all seven positions.
combined = CSV.read(File.join(__dir__, "cold-combined.csv"), headers: true)
raise "combined rounds" unless combined["round"].map(&:to_i) == (1..700).to_a
raise "combined iterations" unless combined["iterations"].uniq == ["500000"]
raise "combined checksum" unless combined["checksum"].uniq == [(((1 << 4096) + 500_000) % 1_000_000_007).to_s]
programs = combined.headers[3...-1]
raise "expected seven binaries" unless programs.size == 7
combined["order"].each_slice(7) do |cycle|
  cycle.map { |line| line.split("/") }.transpose.each do |column|
    raise "unbalanced order" unless column.sort == programs.sort
  end
end

puts <<~TEXT

  ## [All three releases and Blood](cold-combined.csv) · 700 rounds

  Each executable occupied each position 100 times. All times are µs
  for the complete cold increment batch.

  | Backend | Earlier | Previous | Current | Previous vs earlier | Current vs previous | Current vs earlier | Blood |
  |---|---:|---:|---:|---:|---:|---:|---:|
TEXT
%w[cinder clang].each do |name|
  early, start, final, blood = ["earlier_#{name}", "start_#{name}", "final_#{name}", "blood"].map do |key|
    combined[key].map { |sample| Integer(sample).fdiv(1000) }
  end
  row = [name, number(early), number(start), number(final), percent(delta(start, early)),
         percent(delta(final, start)), percent(delta(final, early)), number(blood)]
  puts "| #{row.join(' | ')} |"
end

positions = CSV.read(File.join(__dir__, "positions.csv"), headers: true)
raise "placement rounds" unless positions["round"].map(&:to_i) == (1..52).to_a
seeds = CSV.read(File.join(__dir__, "before-alignment.csv"), headers: true).select { |r| r["case"] == "sparse" }
oracle = seeds.to_h { |r| [r["seed"], r["checksum"]] }
variants = %w[old unaligned p0 p1 p2 p4 p6 p8 p10 p12 p14 p16]
positions.each do |row|
  raise "placement checksum" unless row["checksum"] == oracle.fetch(row["seed"])
  raise "placement order" unless row["order"].split("/").sort == variants.sort
end

puts <<~TEXT

  ## [Sparse switch placement](positions.csv) · 52 rounds

  The bit-25 driver uses two million iterations per process. Each trial
  inserts the indicated number of NOPs before the switch body label.
  The branch back to the loop skips the padding. Offset is the linked
  extraction address modulo 64. Each change compares the trial with
  the production build immediately before the alignment change.

  | Driver | Padding instructions | Offset | ns per operation | Change |
  |---|---:|---:|---:|---:|
TEXT
reference = positions["unaligned"].map { |x| Integer(x) }
variants.each do |driver|
  padding = driver.start_with?("p") ? Integer(driver.delete_prefix("p")) : 0
  offset = driver == "old" ? 40 : (56 + 4 * padding) % 64
  times = positions[driver].map { |x| Integer(x) }
  row = [driver, padding, offset, number(times.map { |x| x.fdiv(2_000_000) }), percent(delta(times, reference))]
  puts "| #{row.join(' | ')} |"
end

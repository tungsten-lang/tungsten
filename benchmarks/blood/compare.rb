# frozen_string_literal: true

require "csv"

def median(values)
  values = values.sort
  (values[(values.size - 1) / 2] + values[values.size / 2]) / 2.0
end

def table(*columns)
  puts "| #{columns.join(' | ')} |"
  puts "|---|#{'---:|' * (columns.size - 1)}"
end

def timings(data, title)
  puts "## #{title}", ""
  table("Case", "n", "Old", "New", "Clang", "Blood", "Old / new", "Middle 50%", "Clang / new", "Blood / new", "New wins vs old")
  data.sort_by { |name, _| name.split("-").map { |p| p.match?(/^\d+$/) ? p.to_i : p } }.each do |name, rows|
    raise name unless rows.map { |r| r["round"].to_i }.sort == (1..12).to_a
    raise name unless %w[iterations checksum].all? { |k| rows.map { |r| r[k] }.uniq.one? }

    n = rows.first.fetch("iterations").to_i
    units = name.include?("-") ? n : 1_000_000
    times = %w[old_ns w_ns llvm_ns b_ns].map do |key|
      format("%.3f", median(rows.map { |r| r.fetch(key).to_f / units }))
    end
    gain = rows.map { |r| r.fetch("old_ns").to_f / r.fetch("w_ns").to_f }.sort
    ratios = %w[llvm_ns b_ns].map do |key|
      format("%.2f", median(rows.map { |r| r.fetch(key).to_f / r.fetch("w_ns").to_f }))
    end
    spread = format("%.2f–%.2f", median(gain.first(6)), median(gain.last(6)))
    line = [name, n, *times, format("%.2f", median(gain)), spread, *ratios,
            "#{gain.count { |x| x > 1 }}/12"]
    puts "| #{line.join(' | ')} |"
  end
  puts
end

dir = ARGV.fetch(0, "#{__dir__}/after")
puts <<~MD
  # Paired release measurements

  Old and new are Cinder at the baseline and with the changes, respectively.
  Clang uses the changed Tungsten sources. Times are medians. A ratio above
  one favors new Cinder. Ratios use corresponding runs within each round.
  The middle 50% describes the old / new ratios. The final column counts
  rounds in which new Cinder was faster than the baseline.

  ## 1,024-bit memory check

  Eight samples per cell. Peak resident memory includes process startup and
  input parsing. None of the four programs manually release results.

MD
table("Case", "Iterations", "Program", "Median ns/op", "Median peak MiB")
memory = CSV.read("#{dir}/memory.csv", headers: true)
memory.group_by { |r| r.values_at("case", "iterations", "program") }.each do |(name, n, program), rows|
  raise name unless rows.size == 8
  time = median(rows.map { |r| r["ns"].to_f / n.to_i })
  rss = median(rows.map { |r| r["peak_bytes"].to_f / 1_048_576 })
  display = { "old" => "Old", "w" => "New", "llvm" => "Clang", "b" => "Blood" }.fetch(program)
  puts format("| %s | %s | %s | %.2f | %.2f |", name, n, display, time, rss)
end
puts
main = CSV.read("#{dir}/results.csv", headers: true).group_by { |r| r["case"] }
divisors = CSV.read("#{dir}/divisors.csv", headers: true).group_by { |r| r["case"] }
raise "incomplete dataset" unless main.size == 120 && divisors.size == 16
timings(main.reject { |name, _| name.include?("-") }, "Whole workloads, ms")
timings(main.select { |name, _| name.include?("-") }, "Big integers, ns per iteration")
timings(divisors, "Fixed and cycling divisors, ns per iteration")

# Newer runs vary the top word or how often the divisor changes.
{ "balanced" => ["Division by a divisor 32 bits shorter", 28],
  "equal" => ["Equal bit widths with a quotient of one", 28],
  "word" => ["Fixed and cycling one-word divisors", 48] }.each do |file, (title, count)|
  path = File.join(dir, "#{file}.csv")
  next unless File.file?(path)
  cases = CSV.read(path, headers: true).group_by { |r| r["case"] }
  raise "incomplete #{file} dataset" unless cases.size == count
  timings(cases, "#{title}, ns per iteration")
end

# Pair the compiler versions within rounds. A shared runtime change can
# improve both, so comparing only against today's Clang misses that effect.
backends = File.join(dir, "backends.csv")
if File.file?(backends)
  puts "## Both backends before and after", ""
  puts "All times are ns per operation. A Clang / Cinder ratio of one means equal time."
  puts "Change is the paired ratio of the new Clang / Cinder ratio to the old one."
  puts "Above one means Cinder gained ground relative to Clang.", ""
  table("Case", "Old Cinder", "Old Clang", "New Cinder", "New Clang", "Blood",
        "Old Clang / Cinder", "New Clang / Cinder", "Change")
  cases = CSV.read(backends, headers: true).group_by { |r| r.fetch("case") }
  cases.sort_by { |name, _| name.split("-").map { |p| p.match?(/^\d+$/) ? p.to_i : p } }.each do |name, rows|
    raise name unless rows.map { |r| r["round"].to_i }.sort == (1..rows.size).to_a
    raise name unless %w[iterations checksum].all? { |k| rows.map { |r| r[k] }.uniq.one? }

    n = rows.first.fetch("iterations").to_i
    times = %w[old_ns old_llvm_ns w_ns llvm_ns b_ns].map do |key|
      median(rows.map { |r| r.fetch(key).to_f / n })
    end
    old = rows.map { |r| r.fetch("old_llvm_ns").to_f / r.fetch("old_ns").to_f }
    current = rows.map { |r| r.fetch("llvm_ns").to_f / r.fetch("w_ns").to_f }
    change = current.zip(old).map { |after, before| after / before }
    values = [*times, median(old), median(current), median(change)]
    puts "| #{name} | #{values.map { |value| format("%.3f", value) }.join(' | ')} |"
  end
end

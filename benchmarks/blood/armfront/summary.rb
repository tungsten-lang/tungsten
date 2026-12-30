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
      next unless rows.headers.include?(key)
      next if key == "blood_ns" && %w[mono alternating].include?(name)

      group.map { |r| Integer(r.fetch(key)).fdiv(divisor || Integer(r.fetch("iterations"))) }
    end
    [name, [unit, *times]]
  end
end

main = { "results" => [10, 120], "flow" => [20, 11], "append" => [20, 7],
         "pairs" => [20, 7], "alternating" => [20, 1] }
other = { "confirm" => [30, 14], "earlier" => [50, 2], "rechecks" => [30, 9], "repeat-15" => [100, 5], "byte" => [100, 2],
          "long-byte" => [60, 2], "flow-4" => [20, 3], "flow-25" => [20, 3],
          "long-batches" => [60, 3], "divisors" => [10, 16] }
runs = main.merge(other).to_h { |file, shape| [file, samples(file, *shape)] }

puts <<~TEXT
  # Paired release results on Apple M3 Max

  [Performance report](README.md) · [Linked instructions](ASSEMBLY.md)

  Every timing is a median. Each percentage is the median of the paired
  changes within the same round. Negative means faster. The gap compares
  Cinder to Clang, using Clang as the denominator. Each backend runs the
  same Tungsten source. The two receiver tests have no Blood analog.
  Append timings are per literal, including both writes in a pair as
  separate appends. The suffix gives the literal width in bytes.
  The main count excludes all repeat runs. Ties count as ties, even for
  tests where an optimizer removes a loop. Zero-time denominators are
  omitted from percentages, and raw measurements stay in the CSVs.

  [Hashes](binaries.csv) identify the previous and current executables.
  The **earlier** comparison uses [armmir](../armmir/README.md), the release before the two division slowdowns.
  The other controls use [armreuse](../armreuse/README.md). Receiver tests and increment batches have no matching Blood run.
  Divisor controls use three programs without a previous release.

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
    unit = "ns/append" if %w[append pairs alternating byte long-byte].include?(file)
    fields = [name, unit, number(cinder), percent(delta(cinder, old)), number(clang),
              percent(delta(clang, old_llvm)), number(blood), percent(delta(old, old_llvm)),
              percent(delta(cinder, clang))]
    puts "| #{fields.join(' | ')} |"
  end
end

controls = { "cold-positions-before" => ["Cold increment before page fitting", "Previous", 320],
             "cold-positions" => ["Cold increment with equal launch names", "Previous", 320] }
controls.each do |file, (title, prior, rounds)|
  cold = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise file unless cold["round"].map(&:to_i) == (1..rounds).to_a && cold["checksum"].uniq.one?

  raise file unless cold["iterations"].uniq == ["500000"]
  raise file unless cold["checksum"].uniq == [(((1 << 4096) + 500_000) % 1_000_000_007).to_s]
  if cold.headers.include?("bytes")
    raise file unless cold["bytes"].map(&:to_i).uniq.sort == (4...1024).step(16).to_a
    programs = %w[blood final_cinder final_clang start_cinder start_clang]
    cold.group_by { |r| r["bytes"] }.each_value do |group|
      raise file unless group.map { |r| r["order"].split("/") }.transpose.all? { |col| col.sort == programs }
    end
  end
  puts "\n## [#{title}](#{file}.csv) · #{rounds} rounds\n\n"
  measured = file.end_with?("before") ? "Before page fitting" : "Current"
  puts "| Backend | #{prior} µs | #{measured} µs | Change | Blood µs |"
  puts "|---|---:|---:|---:|---:|"
  %w[cinder clang].each do |name|
    a, b, blood = ["start_#{name}", "final_#{name}", "blood"].map do |key|
      cold[key].map { |x| Integer(x) / 1000.0 }
    end
    puts "| #{name} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} | #{number(blood)} |"
  end
end

puts "\n## [Repeated fill into resident memory](resident.csv) · 120 rounds\n\n"
puts "Each time is ns per buffer clear, fill and size read. The buffer is reused."
puts "Both versions use the same source with two fill calls."
puts "Both versions call the guarded clear and size operations directly. [Hashes](resident-hashes.csv)\n\n"
puts "| Bytes | Backend | Before | After | Change |"
puts "|---:|---|---:|---:|---:|"
resident = CSV.read(File.join(__dir__, "resident.csv"), headers: true)
keys = %w[before_cinder before_clang after_cinder after_clang]
raise "resident sizes" unless resident["bytes"].uniq.map(&:to_i).sort == [64, 4096, 400_000]
resident.group_by { |row| Integer(row["bytes"]) }.sort.each do |bytes, group|
  raise bytes.to_s unless group.map { |row| Integer(row["round"]) } == (1..120).to_a
  raise bytes.to_s unless group.all? { |row| Integer(row["checksum"]) == bytes * Integer(row["iterations"]) }
  group.each_slice(4) do |block|
    raise bytes.to_s unless block.map { |row| row["order"].split("/") }.transpose.all? { |col| col.sort == keys.sort }
  end
  %w[cinder clang].each do |backend|
    before, after = %w[before after].map do |label|
      group.map { |row| Integer(row.fetch("#{label}_#{backend}")).fdiv(Integer(row["iterations"])) }
    end
    puts "| #{[bytes, backend, number(before), number(after), percent(delta(after, before))].join(' | ')} |"
  end
end

puts "\n## [Compiler edits](frontend.csv)\n\n"
puts "Each edit has distinct source. Both runs emit the same LLVM IR and symbol map."
puts "Cold and seed builds are excluded. The time through IR emission includes lowering.\n\n"
puts "| Median time | Whole library | Resume | Change |"
puts "|---|---:|---:|---:|"
edits = CSV.read(File.join(__dir__, "frontend.csv"), headers: true).group_by { |row| row["edit"] }
edits.each do |name, pair|
  raise name unless pair.size == 2 && pair.map { |r| r["mode"] }.sort == %w[resume whole]
  %w[ir_sha256 sidemap_sha256].each do |key|
    raise name unless pair.map { |r| r.fetch(key) }.uniq.one?
  end
end
edits = ("A".."F").map { |rev| edits.fetch(rev) }
{ "lowering_ms" => "Lowering", "wall_ms" => "Through IR emission" }.each do |column, title|
  whole, resume = %w[whole resume].map do |mode|
    edits.map { |pair| Float(pair.find { |r| r["mode"] == mode }.fetch(column)) }
  end
  puts "| #{title} | #{number(whole)} ms | #{number(resume)} ms | #{percent(delta(resume, whole))} |"
end

puts "\n## [Socket progress](fairness.csv)\n\n"
puts "Explicit yields observed by the receiver. Lower counts indicate earlier progress.\n\n"
puts "| Executable | Minimum | Median | Maximum |"
puts "|---|---:|---:|---:|"
sockets = CSV.read(File.join(__dir__, "fairness.csv"), headers: true)
raise "socket trials" unless sockets["round"].map(&:to_i) == (1..10).to_a
sockets.headers.drop(1).each do |label|
  yields = sockets[label].map { |n| Integer(n) }
  raise label unless label.end_with?("before") ? yields.all?(4096) : yields.max < 4096
  puts "| #{label.tr('_', ' ')} | #{yields.min} | #{number(yields)} | #{yields.max} |"
end

puts "\n## [Three Cinder releases in the same round](division.csv)\n\n"
puts "Each timing is ns per operation. The two changes compare current to the named release.\n\n"
puts "| Division | armmir | armreuse | Current | vs armmir | vs armreuse |"
puts "|---|---:|---:|---:|---:|---:|"
three = CSV.read(File.join(__dir__, "division.csv"), headers: true).group_by { |row| row.fetch("case") }
raise "division cases" unless three.keys.sort == %w[div-1024-512 div-16384-16352]
releases = %w[armmir armreuse current]
three.each do |label, rows|
  raise label unless rows.map { |row| Integer(row["round"]) } == (1..120).to_a
  raise label unless rows.map { |row| row["checksum"] }.uniq.one?
  rows.each_slice(6) do |block|
    raise label unless block.map { |row| row["order"].split("/") }.sort == releases.permutation.to_a.sort
  end
  a, b, c = releases.map { |key| rows.map { |row| Integer(row[key]).fdiv(Integer(row["iterations"])) } }
  puts "| #{label} | #{number(a)} | #{number(b)} | #{number(c)} | #{percent(delta(c, a))} | #{percent(delta(c, b))} |"
end

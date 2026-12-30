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
                    elsif name == "scan"
                      ["ns/row", nil]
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
other = { "confirm" => [30, 17], "recheck" => [30, 12], "large" => [30, 4], "repeat-15" => [100, 5], "byte" => [100, 2],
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
  The main comparisons use [armcopy](../armcopy/README.md) as the previous release.
  The three-release controls include [armspill](../armspill/README.md) as a second reference.
  Receiver tests and increment batches have no matching Blood run.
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

cold = CSV.read(File.join(__dir__, "cold-positions.csv"), headers: true)
raise "cold-positions" unless cold["round"].map(&:to_i) == (1..320).to_a && cold["checksum"].uniq.one?

raise "cold-positions" unless cold["iterations"].uniq == ["500000"]
raise "cold-positions" unless cold["checksum"].uniq == [(((1 << 4096) + 500_000) % 1_000_000_007).to_s]
raise "cold-positions" unless cold["bytes"].map(&:to_i).uniq.sort == (4...1024).step(16).to_a
programs = %w[blood final_cinder final_clang start_cinder start_clang]
cold.group_by { |r| r["bytes"] }.each_value do |group|
  raise "cold-positions" unless group.map { |r| r["order"].split("/") }.transpose.all? { |col| col.sort == programs }
end
puts "\n## [Cold increment with equal launch names](cold-positions.csv) · 320 rounds\n\n"
puts "| Backend | Previous µs | Current µs | Change | Blood µs |"
puts "|---|---:|---:|---:|---:|"
%w[cinder clang].each do |name|
  a, b, blood = ["start_#{name}", "final_#{name}", "blood"].map do |key|
    cold[key].map { |x| Integer(x) / 1000.0 }
  end
  puts "| #{name} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} | #{number(blood)} |"
end

{ "resident" => "Repeated fill into resident memory" }.each do |file, title|
  puts "\n## [#{title}](#{file}.csv) · 120 rounds\n\n"
  puts "Times are ns per clear, fill and size read on a reused buffer."
  puts "Both versions use the same source with two fill calls."
  puts "Both versions call the guarded clear and size operations directly. [Hashes](resident-hashes.csv)\n\n"
  puts "| Bytes | Backend | Before | After | Change |"
  puts "|---:|---|---:|---:|---:|"
  resident = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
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
end

releases = %w[armspill armcopy current]
puts <<~TEXT

  ## Three releases in the same round

  All times are ns per operation. Increment includes seed construction and
  the entire loop. Each set of six rounds used all program orders.
  All programs used Cinder except the Clang resident buffer check.

  | Workload | armspill | armcopy | Current | vs armspill | vs armcopy |
  |---|---:|---:|---:|---:|---:|
TEXT
{ "division" => %w[div-1024-512 div-16384-16352],
  "controls" => %w[add-1024 increment-zero increment resident-64-clang] }.each do |file, labels|
  groups = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true).group_by { |row| row.fetch("case") }
  raise file unless groups.keys.sort == labels.sort
  groups.each do |label, rows|
    raise label unless rows.map { |row| Integer(row["round"]) } == (1..120).to_a
    raise label unless rows.map { |row| row["checksum"] }.uniq.one?
    rows.each_slice(6) do |block|
      raise label unless block.map { |row| row["order"].split("/") }.sort == releases.permutation.to_a.sort
    end
    a, b, c = releases.map { |key| rows.map { |row| Integer(row[key]).fdiv(Integer(row["iterations"])) } }
    puts "| [#{label}](#{file}.csv) | #{number(a)} | #{number(b)} | #{number(c)} | #{percent(delta(c, a))} | #{percent(delta(c, b))} |"
  end
end

def controlled(file, labels, base: "armcopy", rounds: 72)
  rows = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  puts "\n## [#{file.capitalize} controls](#{file}.csv) · #{rounds} rounds\n\n"
  puts "Times are ns per operation or per logical scan row. Percentages compare to #{base}.\n\n"
  puts "| Case | #{labels.join(' | ')} | #{(labels - [base]).map { |k| k + ' change' }.join(' | ')} |"
  puts "|---|" + "---:|" * (2 * labels.size - 1)
  orders = labels.permutation.to_a.sort
  groups = rows.group_by { |r| r.fetch("case") }
  targets = if file == "allocator"
              %w[add-1024 div-16384-16352 mul-128 mul-256 shl-1024 shl-256 square-128 square-256 sub-256
                 sub-4096 xor-1024 xor-256 xor-4096]
            elsif file == "xor-layout"
              %w[xor-256 xor-1024 xor-4096]
            else
              %w[mul-128 mul-256 scan sub-256]
            end
  raise "missing targets" unless groups.keys.sort == targets.sort
  groups.sort.each do |label, data|
    raise label unless data.map { |r| r["round"].to_i } == (1..rounds).to_a
    raise label unless data.map { |r| r["checksum"] }.uniq.one?
    data.each_slice(orders.size) do |block|
      raise label unless block.map { |r| r.fetch("order").split("/") }.sort == orders
    end
    times = labels.to_h { |name| [name, data.map { |r| Integer(r[name]).fdiv(Integer(r["iterations"])) }] }
    changes = (labels - [base]).map { |name| percent(delta(times[name], times[base])) }
    puts "| #{[label, *times.values.map { |t| number(t) }, *changes].join(' | ')} |"
  end
end

controlled("allocator", %w[prior allocator final], base: "prior", rounds: 30)
puts "\nAll three Cinder builds use [identical IR and runtime](same-ir.csv)."
puts "Allocator keeps the previous page rule. Final enables multi-page fitting."
controlled("targets", %w[armspill armcopy current])
controlled("xor-layout", %w[armcopy old_moved updated new_moved], rounds: 48)
puts "\nBoth moved columns place the scan after the dispatch helpers on their respective release."
controlled("relink", %w[armcopy placed scanfirst])
controlled("placement", %w[armcopy placed updated both])
puts <<~TEXT

  Placed moves the two multiply wrappers after the dispatch helpers.
  Scanfirst moves only the scan function there. Updated uses the new
  code and the original link order. The last column group repeats
  wrapper placement with the updated code.

  ## [Cinder page placement](page.csv) · 192 fresh launches per case

  The interval includes seed construction. Times are nanoseconds per batch.

  | Increments | armcopy | Single-page policy | Extended policy | Extended vs single |
  |---|---:|---:|---:|---:|
TEXT
page = CSV.read(File.join(__dir__, "page.csv"), headers: true)
raise "trips" unless page["trips"].uniq.sort == %w[0 500000]
page.group_by { |r| r["trips"] }.sort.each do |n, group|
  raise n unless group.map { |r| Integer(r["round"]) } == (1..192).to_a
  times = %w[armcopy original_fit extended_fit].map { |k| group.map { |r| Integer(r[k]) } }
  puts "| #{n} | #{times.map { |t| number(t) }.join(' | ')} | #{percent(delta(times[2], times[1]))} |"
end

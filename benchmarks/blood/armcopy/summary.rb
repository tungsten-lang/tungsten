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
other = { "confirm" => [30, 14], "repeat-15" => [100, 5], "byte" => [100, 2],
          "long-byte" => [60, 2], "flow-4" => [20, 3], "flow-25" => [20, 3],
          "recheck" => [30, 7], "long-batches" => [60, 3], "divisors" => [10, 16] }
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
  The main comparisons use [armspill](../armspill/README.md) as the previous release.
  The three-release controls include [armfront](../armfront/README.md) as a second reference.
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

releases = %w[armfront armspill current]
puts <<~TEXT

  ## Three releases in the same round

  All times are ns per operation. Increment includes seed construction and
  the entire loop. Each set of six rounds used all program orders.
  All programs used Cinder except the Clang resident buffer check.

  | Workload | armfront | armspill | Current | vs armfront | vs armspill |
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

puts <<~TEXT

  ## [Three-release cold sweep](cold-all.csv)

  The same 64 launch name lengths and six program orders were used three times.
  Each sample is ns for the entire timed section in a new process.

  | Workload | armfront | armspill | Current | vs armfront | vs armspill |
  |---|---:|---:|---:|---:|---:|
TEXT
groups = CSV.read(File.join(__dir__, "cold-all.csv"), headers: true).group_by { |row| row.fetch("case") }
raise "cold cases" unless groups.keys.sort == %w[increment increment-zero]
groups.each do |name, group|
  raise name unless group.map { |r| Integer(r["round"]) }.sort == (1..1152).to_a
  steps = name == "increment" ? 500_000 : 0
  raise name unless group.map { |r| Integer(r["checksum"]) }.uniq == [((1 << 4096) + steps) % 1_000_000_007]
  sets = group.group_by { |r| Integer(r["argv_bytes"]) }
  raise name unless sets.keys.sort == (4...1024).step(16).to_a
  sets.each_value do |block|
    raise name unless block.map { |row| row["order"].split("/") }.sort == (releases.permutation.to_a * 3).sort
  end
  a, b, c = releases.map { |key| group.map { |r| Integer(r[key]) } }
  puts "| #{name} | #{number(a)} | #{number(b)} | #{number(c)} | #{percent(delta(c, a))} | #{percent(delta(c, b))} |"
end

def matched_increment(file, first, title, label)
  puts <<~TEXT

    ## [#{title}](#{file}.csv)

    Nanoseconds per timed section over 256 matched rounds. Both links
    used the final LLVM module. Each launch name is sampled in both orders.

    | Steps | #{label} | Current | Change |
    |---|---:|---:|---:|
  TEXT
  layout = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true).group_by { |row| Integer(row["trips"]) }
  raise file unless layout.keys.sort == [0, 500_000]

  layout.sort.each do |steps, group|
    raise "rounds" unless group.map { |r| Integer(r["round"]) }.sort == (1..256).to_a
    raise "answer" unless group.map { |r| Integer(r["checksum"]) }.uniq == [((1 << 4096) + steps) % 1_000_000_007]
    lengths = group.group_by { |r| Integer(r["bytes"]) }
    raise "lengths" unless lengths.keys.sort == (4...1024).step(16).to_a
    lengths.each_value do |block|
      orders = block.map { |r| r["order"] }.tally
      raise "order" unless orders == { "current/#{first}" => 2, "#{first}/current" => 2 }
    end
    a, b = [first, "current"].map { |k| group.map { |r| Integer(r[k]) } }
    puts "| #{steps} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} |"
  end
end

matched_increment("layout", "large_only", "Final module placement", "Large functions only")
matched_increment("increment-guard", "runtime", "Counted increment lowering", "Runtime call")

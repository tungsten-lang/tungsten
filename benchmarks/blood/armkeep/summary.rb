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
other = { "confirm" => [30, 17], "recheck" => [30, 12], "repeat-15" => [100, 5], "byte" => [100, 2],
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
  The previous release is [armpath](../armpath/README.md).
  The three-release controls include `armcopy` as a second reference.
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
  puts "Both versions compile the same source with two fill sites."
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

releases = %w[armcopy armpath current]
puts <<~TEXT

  ## Three releases in the same round

  All times are ns per operation. Increment includes seed construction and
  the entire loop. Each set of six rounds used all program orders.
  All programs used Cinder except the Clang resident buffer check.

  | Workload | armcopy | armpath | Current | vs armcopy | vs armpath |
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

def probes(file, keys, labels, rounds)
  data = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise file unless data.headers.drop(5) == keys
  groups = data.group_by { |row| row.fetch("case") }
  raise file unless groups.keys.sort == labels.sort

  orders = keys.permutation.to_a.sort
  groups.sort.to_h do |label, rows|
    raise label unless rows.map { |row| Integer(row["round"]) } == (1..rounds).to_a
    raise label unless rows.map { |row| row["checksum"] }.uniq.one? && rows.map { |row| row["iterations"] }.uniq.one?

    rows.each_slice(orders.size) do |block|
      raise label unless block.map { |row| row["order"].split("/") }.sort == orders
    end
    [label, keys.map { |key| rows.map { |row| Integer(row[key]).fdiv(Integer(row["iterations"])) } }]
  end
end

puts <<~TEXT

  ## Four releases in balanced order

  Times are ns per quotient, timed increment batch or appended byte.
  Each block of 24 rounds used every program order. Short and long
  appends use the Clang backend. Division and increment use Cinder.
  The clean merge is 2143d96c6. The last column counts rounds where
  the current release took less time than armpath.

  | Case | armpath | armcopy | Merge | Current | vs armpath | vs armcopy | vs merge | Faster rounds |
  |---|---:|---:|---:|---:|---:|---:|---:|---:|
TEXT
controls = []
{ "div" => [%w[div-1024-512 div-16384-16352], 120],
  "inc" => [%w[inc-0 inc-500000], 480],
  "byte" => [%w[append-400000 append-4000000], 480] }.each do |name, (labels, rounds)|
  file = "check-#{name}"
  probes(file, %w[armpath armcopy merge current], labels, rounds).each do |label, times|
    now = times.last
    faster = now.zip(times.first).count { |a, b| a < b }
    cells = times.map { |a| number(a) } + times.take(3).map { |a| percent(delta(now, a)) }
    puts "| [#{label}](#{file}.csv) | #{cells.join(' | ')} | #{faster}/#{rounds} |"
    changes = now.each_slice(24).zip(times.first.each_slice(24)).map { |a, b| delta(a, b) }
    controls << [label, changes]
  end
end
puts <<~TEXT

  ### Variation across complete order blocks

  Each block gives one median change against armpath across all
  24 orders. The range shows variation over the run. This matters
  especially when the gain is small relative to first-write costs.

  | Case | Fastest block | Slowest block | Faster blocks |
  |---|---:|---:|---:|
TEXT
controls.each do |label, changes|
  puts "| #{label} | #{percent(changes.min)} | #{percent(changes.max)} | #{changes.count(&:negative?)}/#{changes.size} |"
end

puts <<~TEXT

  ## Intermediate Cinder builds

  The 120 rounds used every program order once. Entries are ns per
  operation. The final column compares current to armpath.

  | Case | armpath | Tail guard | Word registers | Address sinking | Current | Change |
  |---|---:|---:|---:|---:|---:|---:|
TEXT
probes("parse", %w[armpath guard cross sink current], %w[parse-256 render], 120).each do |label, times|
  puts "| [#{label}](parse.csv) | #{times.map { |a| number(a) }.join(' | ')} | #{percent(delta(times.last, times.first))} |"
end

puts <<~TEXT

  ## Two runs of the same Clang executable

  The first 480-round comparison preceded the Cinder accumulator change.
  All four Clang executables are byte-identical across the two runs.
  The table pools their paired changes with equal weight per round.

  | Appended bytes | First vs armpath | Final vs armpath | Combined vs armpath | Combined vs merge | Faster than armpath |
  |---|---:|---:|---:|---:|---:|
TEXT
first, last = %w[replicate-byte check-byte].map do |file|
  probes(file, %w[armpath armcopy merge current], %w[append-400000 append-4000000], 480)
end
first.each do |label, a|
  b = last.fetch(label)
  previous, _, merged, current = a.zip(b).map { |x, y| x + y }
  effects = [delta(a.last, a.first), delta(b.last, b.first), delta(current, previous), delta(current, merged)]
  faster = current.zip(previous).count { |x, y| x < y }
  puts "| #{label.delete_prefix('append-')} | #{effects.map { |x| percent(x) }.join(' | ')} | #{faster}/#{current.size} |"
end

puts <<~TEXT

  ## [Short append, 1,200 rounds](short.csv)

  Each block contains every order of the five programs exactly once.
  Times are µs for all 400,000 appends. The last column compares each
  program with the previous Clang backend in the same round.

  | Backend | µs per batch | vs previous Clang |
  |---|---:|---:|
TEXT
names = %w[armpath merge current cinder blood]
rows = probes("short", names, ["append-400000"], 1200).fetch("append-400000")
["Previous Clang", "Merge Clang", "Current Clang", "Current Cinder", "Blood"].zip(rows) do |name, samples|
  puts "| #{name} | #{number(samples.map { |x| x * 400 })} | #{percent(delta(samples, rows.first))} |"
end
effects = rows[2].each_slice(120).zip(rows.first.each_slice(120)).map { |a, b| delta(a, b) }
puts "\nCurrent Clang changed by #{percent(delta(rows[2], rows[1]))} against the merge."
puts "It beat the previous Clang release in #{rows[2].zip(rows.first).count { |x, y| x < y }} of 1,200 rounds."
puts "Changes across the ten permutation blocks ranged from #{percent(effects.min)} to #{percent(effects.max)}."

puts <<~TEXT

  ## [Sparse switch alignment experiment](sparse.csv)

  Times are ns per transition. Relative means the body was aligned
  within its function. Aligned preserves that boundary in the executable.
  All changes are relative to the same-round times.

  | Case | Relative | armpath | Aligned | Clang | vs relative | vs armpath |
  |---|---:|---:|---:|---:|---:|---:|
TEXT
keys = %w[relative armpath aligned clang]
groups = CSV.read(File.join(__dir__, "sparse.csv"), headers: true).group_by { |row| row.fetch("case") }
raise "switch inputs" unless groups.size == 6
groups.sort.each do |label, group|
  count = label.start_with?("sparse") ? 96 : 48
  raise label unless group.map { |r| Integer(r["round"]) } == (1..count).to_a
  group.each_slice(24) do |block|
    raise label unless block.map { |r| r["order"].split("/") }.sort == keys.permutation.to_a.sort
  end
  group.group_by { |r| r["seed"] }.each_value do |rows|
    raise label unless rows.map { |r| r["checksum"] }.uniq.one?
  end
  values = keys.map { |key| group.map { |r| Integer(r.fetch(key)).fdiv(Integer(r["iterations"])) } }
  changes = values.take(2).map { |before| percent(delta(values[2], before)) }
  puts "| #{[label, *values.map { |x| number(x) }, *changes].join(' | ')} |"
end

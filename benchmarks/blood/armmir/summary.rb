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
other = { "confirm" => [30, 23], "repeat-15" => [100, 5], "byte" => [100, 2],
          "long-byte" => [60, 2],
          "flow-4" => [20, 3], "flow-25" => [20, 3],
          "batches" => [100, 3], "long-batches" => [100, 3], "buffer" => [60, 2],
          "replay" => [16, 23], "replay-batches" => [60, 3], "recovery" => [25, 11] }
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
  The replay tables compare the previous release to the one before it.
  Recovery uses that earlier control with the current executables.
  The remaining paired runs use the previous release. The receiver
  tests and increment batches have no matching Blood run.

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

controls = { "cold" => ["Cold increment", "Previous", 200],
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
  measured = "Current"
  puts "| Backend | #{prior} µs | #{measured} µs | Change | Blood µs |"
  puts "|---|---:|---:|---:|---:|"
  %w[cinder clang].each do |name|
    a, b, blood = ["start_#{name}", "final_#{name}", "blood"].map do |key|
      cold[key].map { |x| Integer(x) / 1000.0 }
    end
    puts "| #{name} | #{number(a)} | #{number(b)} | #{percent(delta(b, a))} | #{number(blood)} |"
  end
end

placements = [["", "Earlier release, four entries together", 4, 4],
              ["dispatch-", "Intermediate Cinder, multiply dispatcher only", 1, 6],
              ["caller-", "Intermediate Cinder, arithmetic caller only", 1, 5]]
placements.each do |prefix, name, targets, expected_cases|
  positions = CSV.read(File.join(__dir__, "#{prefix}positions.csv"), headers: true)
  variants = positions.headers.grep(/\Ap[0-9]+\z/)
  raise "placement variants" unless variants == (0..56).step(8).map { |i| "p#{i}" }
  puts "\n## [#{name}](#{prefix}positions.csv)\n\n"
  puts "Medians in ns per operation. Each column moves the [entry points](#{prefix}offsets.csv) by the given number of bytes.\n\n"
  puts "| Case | " + variants.map { |i| i.delete_prefix("p") }.join(" | ") + " |"
  puts "|---|" + "---:|" * variants.size
  cases = positions.group_by { |r| r["case"] }
  raise name unless cases.size == expected_cases

  cases.sort.each do |name, group|
    raise name unless group.map { |r| Integer(r["round"]) }.sort == (1..24).to_a
    raise name unless group.map { |r| r["checksum"] }.uniq.one?
    raise name unless group.all? { |r| r["order"].split("/").sort == variants.sort }
    times = variants.map { |key| number(group.map { |r| Integer(r[key]).fdiv(Integer(r["n"])) }) }
    puts "| #{name} | #{times.join(' | ')} |"
  end

  offsets = CSV.read(File.join(__dir__, "#{prefix}offsets.csv"), headers: true)
  raise "missing offsets" unless offsets.size == targets * 8
  offsets.group_by { |r| r["function"] }.each do |name, group|
    raise name unless group.map { |r| Integer(r["padding"]) } == (0..56).step(8).to_a
    raise name unless group.map { |r| Integer(r["entry"]) - Integer(r["padding"]) }.uniq.one?
    raise name unless group.all? { |r| Integer(r["mod_64"]) == Integer(r["entry"]) % 64 && r["other_entries_moved"] == "0" }
  end
end

puts "\n## [Division and launch position](launch.csv) · 1,024 positions\n\n"
puts "Timings are ns per 1,024-by-512-bit division. The first median covers the scan."
puts "For each binary, repeat the length of argv[0] with the highest single time and its"
puts "two neighbors ten times. The last three columns are medians of those repeats."
puts "Previous is armwrap. Before is armnext. Current passes eight arguments.\n\n"
puts "| Binary | Scan | Peak length | Peak time | −16 bytes | Same length | +16 bytes |"
puts "|---|---:|---:|---:|---:|---:|---:|"
launch = CSV.read(File.join(__dir__, "launch.csv"), headers: true)
keys = %w[previous_llvm previous_w before_llvm before_w current_llvm current_w]
raise "launch order" unless launch.all? { |row| row["order"].split("/").sort == keys.sort }
raise "launch inputs" unless launch["iterations"].uniq == ["32000"] && launch["checksum"].uniq == ["340842496000"]

scan, repeats = launch.partition { |row| row["phase"] == "scan" }
raise "launch scan" unless scan.map { |row| Integer(row["bytes"]) }.sort == (4...16_384).step(16).to_a
raise "launch phase" unless repeats.all? { |row| row["phase"] == "repeat" }

by_length = repeats.group_by { |row| Integer(row["bytes"]) }
expected = []
keys.each do |key|
  time = lambda do |row|
    elapsed = Integer(row.fetch(key))
    raise key unless elapsed.positive?

    elapsed.fdiv(Integer(row["iterations"]))
  end
  peak = scan.max_by(&time)
  length = Integer(peak["bytes"])
  samples = [-16, 0, 16].map do |offset|
    target = (length + offset) % 16_384
    expected << target
    rows = by_length.fetch(target)
    raise "launch repeats" unless rows.size == 10

    number(rows.map(&time))
  end
  label = key.sub("_llvm", " Clang").sub(/_w\z/, " Cinder")
  puts "| #{[label, number(scan.map(&time)), length, number([time.call(peak)]), *samples].join(' | ')} |"
end
raise "unexpected launch repeats" unless expected.uniq.sort == by_length.keys.sort

puts "\n## [Repeated fill into resident memory](resident.csv) · 120 rounds\n\n"
puts "Each time is ns per buffer clear, fill and size read. The buffer is reused."
puts "Both versions use the same source with two fill calls."
puts "The new IR calls the guarded clear and size operations directly. [Hashes](resident-hashes.csv)\n\n"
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

puts "\n## [Cinder machine IR on and off](machine.csv) · 30 rounds\n\n"
puts "Both direct links use the same input and target. The control is the normal Cinder release build."
puts "Change compares enabled with disabled, one operation in ns. All five versions agreed on the results.\n\n"
puts "| Operation | Disabled | Enabled | Change | Control | Clang | Blood |"
puts "|---|---:|---:|---:|---:|---:|---:|"
def compare_machine(file, display)
  data = CSV.read(File.join(__dir__, file), headers: true).group_by { |r| r["case"] }
  raise "missing inputs" unless data.size == 10

  keys = %w[off on w llvm b]
  changes = {}
  data.sort.each do |name, group|
    raise name unless group.map { |r| Integer(r["round"]) } == (1..30).to_a
    raise name unless group.map { |r| r["checksum"] }.uniq.one?
    group.each_slice(5) do |block|
      raise name unless block.map { |row| row["order"].split("/") }.transpose.all? { |col| col.sort == keys.sort }
    end
    off, on, control, clang, blood = keys.map do |setting|
      group.map { |r| Integer(r.fetch("#{setting}_ns")).fdiv(Integer(r.fetch("iterations"))) }
    end
    changes[name] = delta(on, off)
    if display
      puts "| #{[name, number(off), number(on), percent(changes[name]), number(control), number(clang), number(blood)].join(' | ')} |"
    end
  end
  changes
end

current = compare_machine("machine.csv", true)
first = compare_machine("unfused.csv", false)
puts "\nIn [the initial experiment](unfused.csv) the machine pass missed paired shift extractions."
puts "Both columns below use each build's own disabled pass as the baseline.\n\n"
puts "| Operation | Initial change | Final change |"
puts "|---|---:|---:|"
current.each { |name, value| puts "| #{name} | #{percent(first.fetch(name))} | #{percent(value)} |" }

puts "\n## [Compiling the edited compiler module](compile.csv) · 8 rounds\n\n"
puts "Direct Cinder object builds use the same release IR and skip shard reuse."
puts "The worker timers are summed over threads. The wall column includes process startup.\n\n"
puts "| Machine IR | Wall ms | Worker interval ms | Parsing ms | Optimization ms | ARM64 ms | Object bytes |"
puts "|---|---:|---:|---:|---:|---:|---:|"
compile = CSV.read(File.join(__dir__, "compile.csv"), headers: true)
raise "build rounds" unless compile.size == 16
compile.each_slice(2).with_index do |pair, i|
  raise "build order" unless pair.map { |r| r["setting"] } == %w[off on].rotate(i + 1)
end
measure = %w[wall_ms worker_wall_ms ir_parse ir_opt a64_codegen]
builds = %w[off on].map do |setting|
  selected = compile.select { |r| r["setting"] == setting }
  raise setting unless selected.map { |r| r["round"].to_i } == (1..8).to_a
  raise setting unless selected.map { |r| r["object_sha256"] }.uniq.one?
  measures = measure.map { |m| selected.map { |r| Float(r[m]) } }
  puts "| #{[setting, *measures.map { |v| number(v) }, selected[0]['bytes']].join(' | ')} |"
  measures.first
end
puts "\nThe median paired change in wall time was #{percent(delta(builds.last, builds.first))}."

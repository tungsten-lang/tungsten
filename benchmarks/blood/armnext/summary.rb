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
other = { "confirm" => [20, 30], "sensitive" => [40, 11], "preservation" => [32, 16], "repeat-15" => [100, 5],
          "flow-4" => [20, 3], "flow-25" => [20, 3],
          "batches" => [100, 3], "long-batches" => [100, 3], "buffer" => [100, 2], "folded" => [100, 2],
          "short" => [80, 15], "long" => [40, 3],
          "replay" => [16, 14], "replay-byte" => [80, 2], "replay-flow" => [20, 5],
          "recovery" => [30, 6], "recovery-byte" => [100, 2], "division-before" => [10, 1] }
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
  tests and increment batches have no matching Blood run. Division-before
  uses an intermediate build before changing the helper’s stack arguments.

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


puts "\n## Arithmetic repeated across three runs\n\n"
puts "These 11 workloads appear in all three focused comparisons against the same previous release."
puts "The table uses all 92 rounds per case from confirm, sensitive and preservation, with equal weight"
puts "per round. Times are median ns per operation. The other tables keep the runs separate.\n\n"
puts "| Workload | Cinder | Change | Clang | Change | Blood | Old gap | New gap |"
puts "|---|---:|---:|---:|---:|---:|---:|---:|"
runs.fetch("sensitive").each_key do |name|
  blocks = %w[confirm sensitive preservation].map { |file| runs.fetch(file).fetch(name).drop(1) }
  cinder, clang, blood, old, old_llvm = blocks.transpose.map { |series| series.flatten(1) }
  raise name unless cinder.length == 92
  fields = [name, number(cinder), percent(delta(cinder, old)), number(clang), percent(delta(clang, old_llvm)),
            number(blood), percent(delta(old, old_llvm)), percent(delta(cinder, clang))]
  puts "| #{fields.join(' | ')} |"
end

runs.each do |file, data|
  puts <<~TEXT

    ## [#{file}](#{file}.csv) · #{data.values.first[1].size} rounds

    | Workload | Unit | Cinder | Change | Clang | Change | Blood | Old gap | New gap |
    |---|---|---:|---:|---:|---:|---:|---:|---:|
  TEXT
  data.each do |name, (unit, cinder, clang, blood, old, old_llvm)|
    unit = "ns/append" if %w[append pairs alternating long short recovery-byte replay-byte].include?(file)
    fields = [name, unit, number(cinder), percent(delta(cinder, old)), number(clang),
              percent(delta(clang, old_llvm)), number(blood), percent(delta(old, old_llvm)),
              percent(delta(cinder, clang))]
    puts "| #{fields.join(' | ')} |"
  end
end

controls = { "cold" => ["Cold increment", "Previous", 200],
             "cold-repeat" => ["Cold increment repeat", "Previous", 400] }
controls.each do |file, (title, prior, rounds)|
  cold = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise file unless cold["round"].map(&:to_i) == (1..rounds).to_a && cold["checksum"].uniq.one?

  raise file unless cold["iterations"].uniq == ["500000"]
  raise file unless cold["checksum"].uniq == [(((1 << 4096) + 500_000) % 1_000_000_007).to_s]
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

positions = CSV.read(File.join(__dir__, "positions.csv"), headers: true)
variants = positions.headers.grep(/\Ap[0-9]+\z/)
raise "placement variants" unless variants == (0..56).step(8).map { |i| "p#{i}" }
puts "## [Controlled placement](positions.csv)\n\n"
puts "Medians in ns per operation. Each column moves the function by the given number of bytes.\n\n"
puts "| Case | " + variants.map { |i| i.delete_prefix("p") }.join(" | ") + " |"
puts "|---|" + "---:|" * variants.size
positions.group_by { |r| r["case"] }.sort.each do |name, group|
  raise name unless group.map { |r| Integer(r["round"]) }.sort == (1..24).to_a
  raise name unless group.map { |r| r["checksum"] }.uniq.one?
  raise name unless group.all? { |r| r["order"].split("/").sort == variants.sort }
  times = variants.map { |key| number(group.map { |r| Integer(r[key]).fdiv(Integer(r["n"])) }) }
  puts "| #{name} | #{times.join(' | ')} |"
end

offsets = CSV.read(File.join(__dir__, "offsets.csv"), headers: true)
raise "missing offsets" unless offsets.size == 16
offsets.group_by { |r| r["function"] }.each do |name, group|
  raise name unless group.map { |r| Integer(r["padding"]) } == (0..56).step(8).to_a
  raise name unless group.map { |r| Integer(r["entry"]) - Integer(r["padding"]) }.uniq.one?
  raise name unless group.all? { |r| Integer(r["mod_64"]) == Integer(r["entry"]) % 64 && r["same_stream"] == "True" }
end

puts "\n## [XOR inlining and shift controls](variants.csv) · 24 rounds\n\n"
puts "Times are in ns per operation. Fixed uses the original 16-limb entry alongside the other optimizations."
puts "Inline and outlined extend the entry to cover 9 through 16 limbs. Each round rotates all eight binaries.\n\n"
puts "| Case | Backend | Previous | Fixed | Inline | Outlined |"
puts "|---|---|---:|---:|---:|---:|"
trials = CSV.read(File.join(__dir__, "variants.csv"), headers: true)
keys = trials.headers.grep(/_(cinder|clang)\z/)
raise "incomplete trials" unless keys.size == 8 && trials.size == 7 * 24
trials.group_by { |r| r["case"] }.sort.each do |name, group|
  raise name unless group.map { |r| Integer(r["round"]) }.sort == (1..24).to_a
  raise name unless group.map { |r| r["checksum"] }.uniq.one?
  orders = group.map { |r| r["order"].split("/") }
  raise name unless orders.transpose.all? { |column| column.sort == (keys * 3).sort }
  %w[cinder clang].each do |backend|
    times = %w[previous fixed inline outlined].map do |label|
      number(group.map { |r| Integer(r.fetch("#{label}_#{backend}")).fdiv(Integer(r["iterations"])) })
    end
    puts "| #{name} | #{backend} | #{times.join(' | ')} |"
  end
end

puts "\n## [Short appends across three releases](combined-bytes.csv) · 350 rounds\n\n"
puts "Median ns per append for 400,000 writes. Each group of seven rounds uses a new starting order"
puts "and all seven rotations. The final column counts how many of those 50 groups have a negative"
puts "median paired change from the previous release.\n\n"
puts "| Case | Backend | Earlier | Previous | Current | Blood | vs earlier | vs previous | Faster groups |"
puts "|---|---|---:|---:|---:|---:|---:|---:|---:|"
byte_runs = CSV.read(File.join(__dir__, "combined-bytes.csv"), headers: true)
programs = byte_runs.headers.grep(/_(cinder|clang)\z|\Ablood\z/)
raise "short samples" unless byte_runs.size == 700 && programs.size == 7
byte_runs.group_by { |r| r["case"] }.sort.each do |name, group|
  raise name unless group.map { |r| Integer(r["round"]) } == (1..350).to_a
  raise name unless group.all? { |r| r.fetch("iterations") == "400000" && r.fetch("checksum") == "400291" }
  group.each_slice(7) do |block|
    raise name unless block.map { |r| r["order"].split("/") }.transpose.all? { |col| col.sort == programs.sort }
  end
  %w[cinder clang].each do |backend|
    keys = %w[earlier previous current].map { |k| "#{k}_#{backend}" } + ["blood"]
    early, previous, current, blood = keys.map do |key|
      group.map { |r| Integer(r.fetch(key)).fdiv(Integer(r["iterations"])) }
    end
    wins = current.zip(previous).each_slice(7).count { |pairs| delta(*pairs.transpose).negative? }
    values = [early, previous, current, blood].map { |a| number(a) }
    changes = [early, previous].map { |a| percent(delta(current, a)) }
    puts "| #{[name, backend, *values, *changes, "#{wins}/50"].join(' | ')} |"
  end
end

puts "\n## [Division and launch position](launch.csv) · 1,024 positions\n\n"
puts "Timings are ns per 1,024-by-512-bit division. The first median covers the scan."
puts "For each binary, repeat the length of argv[0] with the highest single time and its"
puts "two neighbors ten times. The last three columns are medians of those repeats."
puts "Before means the intermediate build with three stack arguments. Current uses two.\n\n"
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

puts "\nUse the same two troublesome launch positions for every executable.\n\n"
puts "| Length | Previous Clang | Previous Cinder | Before Clang | Before Cinder | Current Clang | Current Cinder |"
puts "|---:|---:|---:|---:|---:|---:|---:|"
%w[previous_llvm before_llvm].each do |key|
  length = Integer(scan.max_by { |row| Integer(row[key]) }["bytes"])
  medians = keys.map do |k|
    number(by_length.fetch(length).map { |row| Integer(row[k]).fdiv(Integer(row["iterations"])) })
  end
  puts "| #{[length, *medians].join(' | ')} |"
end

puts "\n## [Quotient argument variants](digits.csv) · 160 rounds\n\n"
puts "Median ns per operation and median paired changes from the previous build."
puts "Eight derives the initial flag and skip count in the worker."
puts "Register passes the scratch pointer in x2, with the reciprocal and flag on the stack."
puts "Current leaves the reciprocal in x7, with the flag and pointer on the stack."
puts "Each execution used a 20-byte program name.\n\n"
puts "| Bits | Backend | Previous | Eight | Change | Register | Change | Current | Change |"
puts "|---|---|---:|---:|---:|---:|---:|---:|---:|"
digits = CSV.read(File.join(__dir__, "digits.csv"), headers: true)
labels = %w[previous eight register current]
programs = labels.product(%w[llvm w]).map { |pair| pair.join("_") }
raise "quotient sizes" unless digits["bits"].uniq == %w[1024 4096]

digits.group_by { |row| Integer(row["bits"]) }.each do |bits, group|
  raise bits.to_s unless group.map { |row| Integer(row["round"]) } == (1..160).to_a
  raise bits.to_s unless group.map { |row| row["checksum"] }.uniq.one?
  raise bits.to_s unless group.map { |row| row["iterations"] }.uniq == [bits == 1024 ? "80000" : "28000"]

  group.each_slice(8) do |block|
    raise bits.to_s unless block.map { |row| row["order"].split("/") }.transpose.all? { |col| col.sort == programs.sort }
  end
  { "w" => "Cinder", "llvm" => "Clang" }.each do |key, backend|
    previous, *changes = labels.map do |label|
      group.map { |row| Integer(row.fetch("#{label}_#{key}")).fdiv(Integer(row["iterations"])) }
    end
    values = changes.flat_map { |times| [number(times), percent(delta(times, previous))] }
    puts "| #{[bits, backend, number(previous), *values].join(' | ')} |"
  end
end

puts "\n## [Repeated fill into resident memory](resident.csv) · 200 rounds\n\n"
puts "Each time is ns per buffer clear, fill and size read. The buffer is reused."
puts "Both executables for each backend have identical benchmark IR."
puts "The only runtime source change is the short inline fill in strings.w. [Hashes](resident-hashes.csv)\n\n"
puts "| Bytes | Backend | Before | After | Change |"
puts "|---:|---|---:|---:|---:|"
resident = CSV.read(File.join(__dir__, "resident.csv"), headers: true)
keys = %w[before_cinder before_clang after_cinder after_clang]
raise "resident sizes" unless resident["bytes"].uniq.map(&:to_i).sort == [64, 4096, 400_000]
resident.group_by { |row| Integer(row["bytes"]) }.sort.each do |bytes, group|
  raise bytes.to_s unless group.map { |row| Integer(row["round"]) } == (1..200).to_a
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

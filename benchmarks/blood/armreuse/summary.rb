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
other = { "confirm" => [30, 23], "recheck" => [30, 11], "repeat-15" => [100, 5], "byte" => [100, 2],
          "long-byte" => [60, 2], "five" => [60, 2], "wider" => [100, 8],
          "flow-4" => [20, 3], "flow-25" => [20, 3],
          "batches" => [100, 3], "long-batches" => [100, 3], "buffer" => [60, 2] }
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
  Controls use the prior release. The receiver tests and increment batches have no matching Blood run.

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
    unit = "ns/append" if %w[append pairs alternating byte long-byte five wider].include?(file)
    fields = [name, unit, number(cinder), percent(delta(cinder, old)), number(clang),
              percent(delta(clang, old_llvm)), number(blood), percent(delta(old, old_llvm)),
              percent(delta(cinder, clang))]
    puts "| #{fields.join(' | ')} |"
  end
end

controls = { "cold" => ["Cold increment", "Previous", 200],
             "cold-positions" => ["Cold increment with equal launch names", "Previous", 320],
             "cold-repeat" => ["Matched launch repeat", "Previous", 320] }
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

def resident_control(file, bytes, iterations, pilot)
  puts "\n## [Long resident #{bytes}-byte fill](#{file}.csv) · 200 rounds\n\n"
  puts "Times in ns per clear, fill and size read over #{iterations} iterations per launch."
  puts "The pilot is the [#{pilot}](#{file}-hashes.csv).\n\n"
  puts "| Backend | Previous | Current | Change | Slower rounds |"
  puts "|---|---:|---:|---:|---:|"
  fills = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  raise "fill rounds" unless fills["round"].map(&:to_i) == (1..200).to_a
  raise "fill length" unless fills["iterations"].uniq == [iterations.to_s]
  raise "fill checksum" unless fills["checksum"].uniq == [(iterations * bytes).to_s]
  entries = %w[before_cinder before_clang after_cinder after_clang pilot_cinder]
  fills.each_slice(5) do |group|
    raise "fill order" unless group.map { |r| r["order"].split("/") }.transpose.all? { |col| col.sort == entries.sort }
  end
  %w[after_cinder after_clang pilot_cinder].each do |key|
    before, after = ["before_#{key.split("_").last}", key].map { |name| fills[name].map { |v| Integer(v).fdiv(iterations) } }
    slower = after.zip(before).count { |a, b| a > b }
    puts "| #{key} | #{number(before)} | #{number(after)} | #{percent(delta(after, before))} | #{slower} |"
  end
  fills
end

fills = resident_control("fill", 4096, 200_000, "build before extra large-function alignment")
small = resident_control("fill-small", 64, 1_000_000, "16 KiB alignment threshold experiment")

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

final = compare_machine("machine.csv", true)
pilot = compare_machine("machine-before.csv", false)
puts "\n## [Placement pilot](machine-before.csv) and final machine pass\n\n"
puts "Each change compares the machine pass enabled with disabled using the same layout policy.\n\n"
puts "| Case | Pilot | Final |"
puts "|---|---:|---:|"
final.each { |name, value| puts "| #{name} | #{percent(pilot.fetch(name))} | #{percent(value)} |" }

def layout_grid(file, title)
  grid = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  variants = grid.headers[4...-1]
  puts "\n## [#{title}](#{file}.csv) · 14 rounds\n\n"
  puts "Threshold and alignment in bytes. Time in ns per operation. [Analysis](ASSEMBLY.md#moving-one-caller)\n\n"
  puts "| Case | #{variants.join(' | ')} |"
  puts "|---|" + "---:|" * variants.length
  grid.group_by { |r| r.fetch("case") }.sort.each do |name, group|
    raise name unless group.map { |r| Integer(r["round"]) } == (1..14).to_a && group.map { |r| r["checksum"] }.uniq.one?
    raise name unless group.all? { |r| r["order"].split("/").sort == variants.sort }

    times = variants.map { |v| number(group.map { |r| Integer(r[v]).fdiv(Integer(r["n"])) }) }
    puts "| #{name} | #{times.join(' | ')} |"
  end
end

layout_grid("alignment-grid", "Size and alignment sweep")
layout_grid("thresholds", "Size thresholds including the resident buffer")

puts "\n## Compiling an edit with Cinder\n\n"
builds = CSV.read(File.join(__dir__, "rebuild.csv"), headers: true)
pairs = builds.group_by { |r| Integer(r["round"]) }
raise "missing edits" unless pairs.keys.sort == (1..8).to_a
pairs.each_value do |group|
  raise "incomplete pair" unless group.map { |r| r["mode"] }.sort == %w[full reuse]
  %w[object executable emitted].each do |key|
    raise "different #{key}" unless group.map { |r| r.fetch(key) }.uniq.one?
  end
  group.each do |row|
    built, reused, emitted = %w[compiled reused emitted].map { |key| Integer(row.fetch(key)) }
    raise "wrong function count" unless built + reused == emitted && (row["mode"] == "full") == reused.zero?
  end
end
puts "The object and executable matched in all eight [pairs](rebuild.csv). [Method](COMPILER.md)\n\n"
puts "| Measure | Full | Reuse | Change |"
puts "|---|---:|---:|---:|"
{ "wall_ms" => "Wall time, ms", "workers_ms" => "Worker wall time, ms", "build_bytes_ms" => "Object generation, ms",
  "link_ms" => "Link and sign, ms", "compiled" => "Recompiled functions" }.each do |key, title|
  full, reuse = %w[full reuse].map do |mode|
    pairs.values.map { |group| Float(group.find { |r| r["mode"] == mode }.fetch(key)) }
  end
  puts "| #{title} | #{number(full)} | #{number(reuse)} | #{percent(delta(reuse, full))} |"
end

puts <<~TEXT

  ## Control comparisons

  Each row below has a positive paired Cinder overhead outside the main count.
  Repeats use the same [case sites](regions.csv) and [instructions](instructions.txt).
  The switch controls have separate binaries for the two additional spacings.
  The 960-bit and 1,088-bit XOR controls use the same caller as 1,024 bits,
  with the different kernels shown below. A dash in a result table means
  that the control had no corresponding program.

  | Sample | Case | Gap | Clang wins | Suite and function |
  |---|---|---:|---:|---|
TEXT

def control(file, name, cinder, clang, site)
  gap = delta(cinder, clang)
  return unless gap&.positive?

  paired = cinder.zip(clang).select { |_, y| y.positive? }
  wins = paired.count { |x, y| x > y }
  desc = gap < 0.005 ? "<0.01%" : percent(gap)
  puts "| [#{file}](#{file}.csv) | #{name} | #{desc} | #{wins}/#{paired.size} | `#{site}` |"
end

sites = CSV.read(File.join(__dir__, "regions.csv"), headers: true).to_h do |r|
  [r["case"], "#{r['suite']} #{r['caller']} #{r['cinder_site']} / #{r['clang_site']}"]
end
other.each_key do |file|
  runs.fetch(file).each do |name, (_, cinder, clang, *)|
    site = case file
           when "flow-4", "flow-25" then sites.fetch(name).sub("flow", file)
           when "batches", "long-batches" then name == "fresh" ? "increment _w:fresh" : "increment _w:borrowed"
           else
             { "xor-960-960" => "results __bigint_bw_xor16", "xor-1088-1088" => "results __bigint_bw_xor24" }
               .fetch(name) { sites.fetch(name) }
           end
    control(file, name, cinder, clang, site)
  end
end
controls.each_key do |file|
  cold = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  control(file, "increment", cold["final_cinder"].map(&:to_i), cold["final_clang"].map(&:to_i), sites.fetch("increment"))
end
resident.group_by { |r| Integer(r["bytes"]) }.sort.each do |bytes, group|
  control("resident", bytes, group.map { |r| Integer(r["after_cinder"]) },
          group.map { |r| Integer(r["after_clang"]) }, "resident _w:measure 0x80 / 0x124")
end
control("fill", 4096, fills["after_cinder"].map(&:to_i), fills["after_clang"].map(&:to_i), "resident _w:measure 0x80 / 0x124")
control("fill-small", 64, small["after_cinder"].map(&:to_i), small["after_clang"].map(&:to_i), "resident _w:measure 0x80 / 0x124")
machine = CSV.read(File.join(__dir__, "machine.csv"), headers: true)
machine.group_by { |r| r["case"] }.sort.each do |name, group|
  control("machine", name, group.map { |r| Integer(r["w_ns"]) },
          group.map { |r| Integer(r["llvm_ns"]) }, sites.fetch(name))
end

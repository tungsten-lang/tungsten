# frozen_string_literal: true

require "csv"

def median(xs)
  ordered = xs.sort
  (ordered[(xs.size - 1) / 2] + ordered[xs.size / 2]) / 2.0
end

def ratios(left, right)
  left.zip(right).map { |a, b| a / b }
end

def read_series(file, rounds)
  rows = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  columns = if rows.headers.include?("w_ns")
              %w[old_ns w_ns old_llvm_ns llvm_ns b_ns]
            else
              %w[old_cinder_ns cinder_ns old_clang_ns clang_ns blood_ns]
            end
  groups = rows.group_by { |row| row.fetch("case") }
  groups.transform_values do |samples|
    name = samples.first.fetch("case")
    raise "Incomplete rounds in #{file}/#{name}" unless samples.map { |r| Integer(r.fetch("round")) }.sort == (1..rounds).to_a

    raise "Invalid checksum in #{file}/#{name}" if samples.any? { |r| r["checksum"].to_s.empty? }

    ms = columns.first == "old_ns" && !name.include?("-")
    raise "Inconsistent iterations in #{file}/#{name}" unless samples.map { |r| r["iterations"] }.uniq.one?
    raise "Nonpositive iterations in #{file}/#{name}" unless Integer(samples.first.fetch("iterations")).positive?
    columns.map do |column|
      next if column == "blood_ns" && %w[mono alternating].include?(name)
      next unless rows.headers.include?(column)

      samples.map do |sample|
        ns = Float(sample.fetch(column))
        raise "Invalid time in #{file}/#{name}" unless ns.positive?

        ns / (ms ? 1_000_000 : Integer(sample.fetch("iterations")))
      end
    end
  end
end

def timings(file, cases, title)
  labels = case file
           when "before-parse", "before-shift" then %w[Earlier Start]
           when "recovery-parse", "recovery-shift" then %w[Earlier Final]
           else %w[Start Final]
           end
  puts "\n## [#{title}](#{file}.csv)\n\n"
  puts "| Case | Cinder #{labels[0]} | Cinder #{labels[1]} | Gain | Wins | Clang #{labels[0]} | Clang #{labels[1]} | Gain | Wins | Blood |"
  puts "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
  ordered = cases.sort_by do |name, _|
    op, *widths = name.split("-")
    [op, *widths.map(&:to_i)]
  end
  ordered.each do |name, values|
    row = ["`#{name}`"]
    [0, 2].each do |i|
      a, b = values[i, 2]
      unless a
        row.concat(%w[— — — —])
        next
      end
      speedups = ratios(a, b)
      row.concat([format("%.3f", median(a)), format("%.3f", median(b)), format("%.3f×", median(speedups)),
                  speedups.count { |speedup| speedup > 1 }])
    end
    row << (values[4] ? format("%.3f", median(values[4])) : "—")
    puts "| #{row.join(' | ')} |"
  end
end

def tally(group, results)
  counts = results.transpose.flat_map do |values|
    wins = values.count { |v| v > 1.05 }
    losses = values.count { |v| v < 1.0 / 1.05 }
    [wins, values.size - wins - losses, losses]
  end
  puts "| #{[group, results.size, *counts].join(' | ')} |"
end

series = {
  "results" => [10, 120], "flow" => [20, 11], "append" => [20, 7],
  "pairs" => [20, 7], "alternating" => [20, 1], "recheck" => [20, 18],
  "before-parse" => [18, 3], "before-shift" => [18, 3],
  "recovery-parse" => [25, 3], "recovery-shift" => [25, 3],
  "widths" => [10, 40], "byte-long" => [20, 3]
}
repeats = {
  "shift-repeat" => [7, "Left shifts near the vector boundary"],
  "flow-repeat" => [11, "Calls and control flow, second run"],
  "alternating-repeat" => [1, "Alternating bytes, second run"],
  "append-repeat" => [7, "Repeated literal, second run"],
  "pairs-repeat" => [7, "Adjacent appends, second run"],
  "byte-repeat" => [3, "Four million one-byte appends, second run"]
}
repeats.each do |file, (count, _)|
  series[file] = [20, count] if File.exist?(File.join(__dir__, "#{file}.csv"))
end
runs = series.to_h do |file, (rounds, count)|
  data = read_series(file, rounds)
  raise "Expected #{count} cases in #{file}" unless data.size == count

  [file, data]
end
large = %w[format-65536-65536 mul-65536-65536 square-65536-65536]
{
  "controls" => [20, large + %w[append parse-256-256 parse-1024-1024 shl-256-256 shl-1024-1024 shl-4096-4096]],
  "large" => [30, large],
  "boundary" => [30, %w[shl-256-256 shl-576-576 shl-1024-1024]]
}.each do |file, (rounds, expected)|
  next unless File.exist?(File.join(__dir__, "#{file}.csv"))

  runs[file] = read_series(file, rounds)
  raise "Unexpected cases in #{file}" unless runs.fetch(file).keys.sort == expected.sort
end

puts <<~TEXT
  # Paired release measurements

  [Findings and reproduction](README.md)

  ## Comparisons with Blood

  For each case, take the median within-round ratio of Blood time to
  Tungsten time. Count a win above 1.05 and a loss below 1/1.05.
  The middle column includes everything in between. Omit the two
  dynamic receiver tests, repeats and historical comparisons.

  | Work | Cases | Cinder wins | Close | Losses | Clang wins | Close | Losses |
  |---|---:|---:|---:|---:|---:|---:|---:|
TEXT
groups = Hash.new { |h, k| h[k] = [] }
%w[results flow append pairs alternating].each do |file|
  runs[file].each do |name, values|
    next unless values[4]

    group = case file
            when "results" then name.include?("-") ? "Integer size sweep" : "General workloads"
            when "flow" then "Calls and control flow"
            when "append" then "One literal per iteration"
            when "pairs" then "Two adjacent literals"
            else "Alternating bytes"
            end
    groups[group] << [1, 3].map { |idx| median(ratios(values[4], values[idx])) }
  end
end
groups.each { |group, rows| tally(group, rows) }
tally("General workloads plus calls and control flow", groups.values_at("General workloads", "Calls and control flow").flatten(1))
tally("Outside the size sweep", groups.except("Integer size sweep").values.flatten(1))
tally("All comparable cases", groups.values.flatten(1))

puts <<~TEXT

  Each table heading links to its raw rounds. Times are medians. Gain is
  the median within-round ratio of the left time to the right time. Wins
  count rounds in which the right time was lower. Dashes mark unmeasured
  combinations. Blood has no equivalent receiver test. General workloads use total
  milliseconds. All other rows use nanoseconds per logical operation.
  Integer suffixes give operand widths in bits. Read tests include loading
  a value, converting its low word and accumulating a checksum.

  Start is the saved working tree before this change. Earlier for the
  parser is the build before the short decimal optimization. Earlier for
  shifts is the build from before the preceding 256-bit shift optimization.
  Both earlier builds are compared with Start over 18 rounds, then with
  Final over 25 rounds. The full suite and width controls use 10 rounds.
  The longer 65,536-bit and shift checks use 30 rounds. The other
  tables use 20 rounds each.
TEXT
timings("before-parse", runs["before-parse"], "Parser before the change")
timings("recovery-parse", runs["recovery-parse"], "Parser against its earlier baseline")
timings("before-shift", runs["before-shift"], "Left shift before the change")
timings("recovery-shift", runs["recovery-shift"], "Left shift against its earlier baseline")
timings("widths", runs["widths"], "Additional widths, with and without shift carry")
timings("flow", runs["flow"], "Calls and control flow")
timings("append", runs["append"], "Repeated literal")
timings("pairs", runs["pairs"], "Adjacent appends")
timings("alternating", runs["alternating"], "Alternating bytes")
timings("byte-long", runs["byte-long"], "Four million one-byte appends")
repeats.each do |file, (_, title)|
  timings(file, runs.fetch(file), title) if runs.key?(file)
end
timings("large", runs["large"], "Longer 65,536-bit checks") if runs.key?("large")
timings("boundary", runs["boundary"], "Longer shift checks") if runs.key?("boundary")
{ "recheck" => "Focused repeat of", "controls" => "Follow-up on", "results" => "Full suite of" }.each do |file, prefix|
  next unless runs.key?(file)

  general, integers = runs[file].partition { |name, _| !name.include?("-") }
  timings(file, general, "#{prefix} general workloads (ms)")
  timings(file, integers, "#{prefix} integer operations")
end

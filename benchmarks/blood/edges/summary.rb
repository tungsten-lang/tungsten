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
  labels = if file == "before-product"
             %w[Start Intermediate]
           elsif file == "before-shift"
             %w[Earlier Start]
           elsif file.start_with?("recovery")
             %w[Earlier Final]
           else
             %w[Start Final]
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
  "shift-long" => [25, 1], "recovery-long" => [25, 1],
  "results" => [10, 120], "flow" => [20, 11], "append" => [20, 7],
  "pairs" => [20, 7], "alternating" => [20, 1], "recheck" => [20, 17],
  "before-shift" => [12, 3], "recovery-shift" => [12, 3],
  "flow-4" => [12, 3], "flow-25" => [12, 3],
  "pairs-repeat" => [20, 7], "arithmetic-repeat" => [20, 7], "before-product" => [20, 7]
}
runs = series.to_h do |file, (rounds, count)|
  data = read_series(file, rounds)
  raise "Expected #{count} cases in #{file}" unless data.size == count

  [file, data]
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

  Start is the working tree before these changes. Earlier is the saved
  build from before the previous dispatch and arithmetic work.
  Intermediate includes all changes except the product sign fix. The size
  sweep and general workloads have 10 rounds each, with 20 for the focused
  repeat, calls and append tests. The two historical shift comparisons
  and the two additional switch inputs have 12 rounds each. Only the
  final binaries ran the additional switch inputs. The longer runs for
  the 256-bit shift have 25 rounds per comparison.
TEXT
timings("flow", runs["flow"], "Calls and control flow")
timings("append", runs["append"], "Repeated literal")
timings("pairs", runs["pairs"], "Adjacent appends")
timings("alternating", runs["alternating"], "Alternating bytes")
%w[results recheck].each do |file|
  prefix = file == "results" ? "" : "Repeat of "
  general, integers = runs[file].partition { |name, _| !name.include?("-") }
  timings(file, general, "#{prefix}general workloads (ms)".capitalize)
  timings(file, integers, "#{prefix}integer operations".capitalize)
end
timings("before-shift", runs["before-shift"], "Earlier left shifts compared with start")
timings("recovery-shift", runs["recovery-shift"], "Earlier left shifts compared with final")
timings("shift-long", runs["shift-long"], "Longer 256-bit left shift run against start")
timings("recovery-long", runs["recovery-long"], "Longer 256-bit left shift run against earlier")
timings("before-product", runs["before-product"], "Arithmetic before changing the product sign calculation")
timings("arithmetic-repeat", runs["arithmetic-repeat"], "Additional arithmetic controls")
timings("pairs-repeat", runs["pairs-repeat"], "Repeat of adjacent appends")

%w[4 25].each do |shift|
  puts "\n## [Switch inputs shifted by #{shift}](flow-#{shift}.csv)\n\n"
  puts "| Case | Cinder | Clang | Blood |"
  puts "|---|---:|---:|---:|"
  runs["flow-#{shift}"].each do |name, values|
    times = values.compact.map { |series| format("%.3f", median(series)) }
    puts "| #{name} | #{times.join(' | ')} |"
  end
end

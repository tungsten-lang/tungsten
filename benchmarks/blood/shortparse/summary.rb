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
  labels = case file
           when "before" then %w[Earlier Start]
           when "recovery", "recovery-long" then %w[Earlier Final]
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
  "before" => [15, 7], "recovery" => [20, 7], "widths" => [12, 18]
}
series["byte-long"] = [20, 3] if File.exist?(File.join(__dir__, "byte-long.csv"))
series["pairs-repeat"] = [20, 7] if File.exist?(File.join(__dir__, "pairs-repeat.csv"))
series["recovery-long"] = [25, 5] if File.exist?(File.join(__dir__, "recovery-long.csv"))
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

  Start is the working tree at the beginning of this round. Earlier
  is the saved build from before the preceding decimal and array work.
  The full suite uses 10 rounds, the fixed-width controls use 12 and
  the comparison of Earlier with Start uses 15. The extended comparison
  with Earlier uses 25 rounds. The other tables use 20 rounds each.
TEXT
timings("flow", runs["flow"], "Calls and control flow")
timings("append", runs["append"], "Repeated literal")
timings("pairs", runs["pairs"], "Adjacent appends")
timings("pairs-repeat", runs["pairs-repeat"], "Repeat of adjacent appends") if runs.key?("pairs-repeat")
timings("alternating", runs["alternating"], "Alternating bytes")
timings("byte-long", runs["byte-long"], "Four million one-byte appends") if runs.key?("byte-long")
timings("before", runs["before"], "Earlier build compared with start")
timings("recovery", runs["recovery"], "Earlier build compared with final")
timings("recovery-long", runs["recovery-long"], "Extended comparison with the earlier build") if runs.key?("recovery-long")
timings("widths", runs["widths"], "Additional fixed-width controls")
%w[recheck results].each do |file|
  prefix = file == "results" ? "Full suite of" : "Focused repeat of"
  general, integers = runs[file].partition { |name, _| !name.include?("-") }
  timings(file, general, "#{prefix} general workloads (ms)")
  timings(file, integers, "#{prefix} integer operations")
end

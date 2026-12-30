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
    columns.map do |column|
      next if column == "blood_ns" && %w[mono alternating].include?(name)
      next if file == "scalar" && column.end_with?("clang_ns")

      samples.map do |sample|
        ns = Float(sample.fetch(column))
        raise "Invalid time in #{file}/#{name}" unless ns.positive?

        ns / (ms ? 1_000_000 : Integer(sample.fetch("iterations")))
      end
    end
  end
end

def timings(file, cases, title)
  labels = if file.start_with?("before")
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

runs = {}
runs["scalar"] = read_series("scalar", 30)
%w[flow append pairs alternating results recheck controls recheck-append before-flow before-pairs before recovery-flow recovery].each do |file|
  runs[file] = read_series(file, file == "results" ? 10 : 20)
end

puts <<~TEXT
  # Paired release measurements

  [Findings and reproduction](README.md) · [Linked code](code.md)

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

  The size sweep and general workloads have 10 rounds each. The forced
  scalar control has 30. The remaining tables have 20. Earlier denotes
  the saved binaries from before two-way
  dispatch. Start denotes the working tree immediately before this change.
TEXT
timings("flow", runs["flow"], "Calls and control flow")
timings("append", runs["append"], "Repeated literal")
timings("pairs", runs["pairs"], "Adjacent appends")
timings("alternating", runs["alternating"], "Alternating bytes")
timings("scalar", runs["scalar"], "Adjacent bytes with bulk fill disabled in Cinder IR")
%w[results recheck].each do |file|
  prefix = file == "results" ? "" : "Repeat of "
  general, integers = runs[file].partition { |name, _| !name.include?("-") }
  timings(file, general, "#{prefix}general workloads (ms)".capitalize)
  timings(file, integers, "#{prefix}integer operations".capitalize)
end
timings("controls", runs["controls"], "Additional shift and multiplication controls")
timings("recheck-append", runs["recheck-append"], "Repeat of single literal fills")
timings("before-flow", runs["before-flow"], "Earlier calls compared with start")
timings("before-pairs", runs["before-pairs"], "Earlier adjacent appends compared with start")
timings("before", runs["before"], "Earlier integer operations compared with start")
timings("recovery-flow", runs["recovery-flow"], "Earlier calls compared with final")
timings("recovery", runs["recovery"], "Earlier integer operations compared with final")

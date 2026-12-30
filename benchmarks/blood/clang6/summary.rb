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
           when /\Abefore-/ then %w[Earlier Start]
           when "recovery" then %w[Earlier Final]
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
        row.concat(["—", format("%.3f", median(b)), "—", "—"])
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
  "before-shift" => [20, 3, "Earlier shifts vs starting build"],
  "before-read" => [20, 5, "Starting reads and parsing"],
  "before-flow" => [20, 11, "Starting calls and control flow"],
  "before-pairs" => [20, 7, "Starting adjacent writes"],
  "before-alternating" => [20, 1, "Starting alternating bytes, four million writes"],
  "shifts" => [30, 4, "Left shifts by 13"],
  "recovery" => [25, 3, "Shifts against the earlier build"],
  "recheck" => [20, 9, "Reads, parsing and shifts"],
  "flow" => [20, 11, "Calls and control flow"],
  "flow-4" => [12, 3, "Switch keys from bit 4, final builds"],
  "flow-25" => [12, 3, "Switch keys from bit 25, final builds"],
  "alternating" => [20, 1, "Alternating bytes"],
  "pairs" => [20, 7, "Adjacent literal writes"],
  "append" => [20, 7, "One literal per iteration"],
  "byte-long" => [20, 3, "Four million one-byte appends"],
  "widths" => [10, 40, "Parse and shift boundaries"],
  "results" => [10, 120, "Full suite"],
  "controls" => [50, 3, "Left shifts, independent repeat"],
  "products" => [30, 2, "Small multiplication, independent repeat"],
  "byte-repeat" => [80, 3, "Four million one-byte appends, four repeat runs"],
  "pairs-repeat" => [80, 7, "Adjacent literal writes, four repeat runs"],
  "append-repeat" => [80, 7, "One literal per iteration, four repeat runs"]
}
runs = series.to_h do |file, (rounds, count, _)|
  data = read_series(file, rounds)
  raise "Expected #{count} cases in #{file}" unless data.size == count

  [file, data]
end

puts <<~TEXT
  # Paired release measurements

  [Findings and reproduction](README.md) · [One-byte inlining experiment](code.md#keeping-single-byte-appends-fast)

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

  The individual runs below link to their raw rounds. Times are medians. Gain is
  the median within-round ratio of the left time to the right time. Wins
  count rounds in which the right time was lower. Dashes mark unmeasured
  combinations. Blood has no equivalent receiver test. General workloads use total
  milliseconds. All other rows use nanoseconds per logical operation.
  Integer suffixes give operand widths in bits. Read tests include loading
  a value, converting its low word and accumulating a checksum.

  Start is the saved working tree before this change. Earlier predates
  the [previous work on 1,024-bit shifts and parsing](../wide1024/README.md).
  Final includes this change. The first five tables repeat the earlier
  comparison. Only the main suite, calls and control flow and three
  short append runs contribute to the counts above.

  ## Pooled controls

  Pool the rounds that compare the same starting and final builds.
  Each round has equal weight, including shorter runs. Change is the
  median percentage change in time within a round. Negative means
  faster. The last columns give the number of wins against the starting
  build for each backend.

  | Case | Runs | Rounds | Cinder change | Clang change | Cinder wins | Clang wins |
  |---|---|---:|---:|---:|---:|---:|
TEXT
def pooled(runs, name, sources)
  links = sources.map { |s| "[#{s}](#{s}.csv)" }
  values = sources.map { |file| runs.fetch(file).fetch(name) }
  changes = [1, 3].map do |i|
    values.flat_map { |v| ratios(v[i], v[i - 1]) }
  end
  row = ["`#{name}`", links.join(", "), changes.first.size]
  row.concat(changes.map { |ts| format("%+.2f%%", (median(ts) - 1) * 100) })
  row.concat(changes.map { |ts| ts.count { |t| t < 1 } })
  puts "| #{row.join(' | ')} |"
end

[256, 576, 1024].each do |bits|
  sources = %w[shifts widths controls]
  sources += %w[recheck results] unless bits == 576
  pooled(runs, "shl-#{bits}-#{bits}", sources)
end
pooled(runs, "append-1", %w[append append-repeat])
pooled(runs, "pair-1", %w[pairs pairs-repeat])
%w[append-1 pair-1 alternating-1].each do |name|
  pooled(runs, name, %w[byte-long byte-repeat])
end

series.each do |name, (rounds, _, title)|
  timings(name, runs.fetch(name), "#{title}, #{rounds} rounds")
end

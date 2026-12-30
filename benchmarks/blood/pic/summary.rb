# frozen_string_literal: true

# Run after recording the paired CSV files. Emits MEASUREMENTS.md on stdout.
require "csv"

def median(values)
  sorted = values.sort
  (sorted[sorted.length / 2] + sorted[(sorted.length - 1) / 2]) * 0.5
end

def table(file, title, unit, rounds, previous: "Before", current: "Now")
  puts "\n## #{title} (#{unit})\n\n[#{rounds} rounds](#{file}.csv)\n\n"
  puts "| Work | Cinder #{previous} | Cinder #{current} | Gain | Wins | Clang #{previous} | Clang #{current} | Gain | Wins | Blood |"
  puts "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
  csv = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  columns = if csv.headers.include?("w_ns")
              %w[old_ns w_ns old_llvm_ns llvm_ns b_ns]
            else
              %w[old_cinder_ns cinder_ns old_clang_ns clang_ns blood_ns]
            end
  cases = csv.group_by { |row| row.fetch("case") }
  if %w[results recheck].include?(file)
    cases.select! { |name, _| name.include?("-") == (unit == "ns/op") }
  end
  sorted = cases.sort_by do |key, _|
    op, *sizes = key.split("-")
    [op, *sizes.map(&:to_i)]
  end
  sorted.each do |key, samples|
    raise "Missing or duplicate rounds in #{key}" unless samples.map { |s| s["round"].to_i }.sort == (1..rounds).to_a

    values = columns.map do |column|
      next if samples.all? { |s| s.fetch(column).nil? }

      samples.map { |s| Float(s.fetch(column)) / (unit == "ms" ? 1_000_000 : Integer(s["iterations"])) }
    end
    row = ["`#{key}`"]
    [0, 2].each do |idx|
      before, after = values[idx, 2]
      ratios = before.zip(after).map { |a, b| a / b }
      row.concat([format("%.3f", median(before)), format("%.3f", median(after)),
                  format("%.3f×", median(ratios)), ratios.count { |r| r > 1 }])
    end
    row << (values.last ? format("%.3f", median(values.last)) : "—")
    puts "| #{row.join(" | ")} |"
  end
end

puts <<~TEXT
  # Paired release measurements

  [Method and conclusions](README.md) · [LLVM IR and machine code](code.md)

  Times are medians. Gain is the median of the old time divided by the new
  time within each round. Above 1 is faster. Wins count rounds where the new
  binary ran faster. The ratio of two medians can differ from the paired gain.
  A dash marks a dynamic receiver test with no matching Blood workload.

  The flow loops use dependent transitions. Both append tests reserve space
  before timing. The general workload table gives total milliseconds for
  [each timed region](../run.rb). Integer suffixes give operand widths in
  bits. The read control measures indexing and observing a value.
TEXT

table("flow", "Calls and control flow", "ns/transition", 20)
table("append", "Repeated literal fills", "ns/append", 20)
table("pairs", "Two appends per iteration", "ns/append", 20)
table("results", "General workloads", "ms", 10)
table("results", "Integer operations", "ns/op", 10)
table("recheck", "Repeated workloads", "ms", 15)
table("recheck", "Repeated integer operations", "ns/op", 15)
table("xor", "Short XOR repeat", "ns/op", 45)

puts <<~TEXT

  ## Earlier baseline

  Both comparisons below use the same [pre-specialization binaries](../specialize/README.md).
  The first compares them with this round's starting point. The second compares
  them directly with the final build. Each has its own Blood timings.
TEXT

table("before", "Original regressions", "ns/op", 15, previous: "Earlier", current: "Start")
table("recovery", "Recovery check", "ns/op", 15, previous: "Earlier")

# frozen_string_literal: true

require "csv"

def median(values)
  a = values.sort
  (a[(a.size - 1) / 2] + a[a.size / 2]) / 2.0
end

def number(x)
  format("%.3f", x)
end

def table(headings)
  puts "| #{headings.join(' | ')} |"
  puts "|---|#{'---:|' * (headings.length - 1)}"
end

def timings(file, whole)
  cases = CSV.read(file, headers: true).group_by { |r| r["case"] }
  cases.select! { |label, _| label.include?("-") != whole }
  table(["Case", "n", "Cinder", "Clang", "Blood", "B / C", "Middle 50%", "C faster", "B allocs"])
  cases.sort_by { |label, _| label.split("-").map { |s| s.match?(/\A\d+\z/) ? s.to_i : s } }.each do |label, rows|
    raise label unless %w[iterations checksum].all? { |key| rows.map { |r| r[key] }.uniq.one? }
    n = rows.first["iterations"].to_i
    unit = whole ? 1_000_000 : n
    times = %w[w_ns llvm_ns b_ns].map { |key| median(rows.map { |r| r[key].to_f / unit }) }
    ratios = rows.map { |r| r["b_ns"].to_f / r["w_ns"].to_f }.sort
    half = [rows.size / 2, 1].max
    spread = "#{number(median(ratios.first(half)))}–#{number(median(ratios.last(half)))}"
    wins = ratios.count { |x| x > 1 }
    allocations = median(rows.map { |r| r["b_heap_allocs"].to_f }) / (whole ? 1 : n)
    values = [label, n, *times.map { |t| number(t) }, number(median(ratios)), spread, "#{wins}/#{rows.size}",
              format("%g", allocations)]
    puts "| #{values.join(' | ')} |"
  end
  puts
end

dir = ARGV.fetch(0, __dir__)
puts <<~MD
  # Tungsten and Blood measurements

  Each time is a median. **B / C** is the median of the paired Blood time divided by
  the Tungsten Cinder time. Above 1 favors Tungsten. Below 1 favors Blood. The next
  columns give the lower and upper quartiles of this ratio, how often Cinder was
  faster, and the median number of heap allocations Blood reported in the timed
  section. Quartiles use the medians of the two halves. See [method and interpretation](README.md).

  ## Whole workloads

  Times in milliseconds per workload. Allocations are totals. The meaning of n varies by workload.

MD
timings("#{dir}/results.csv", true)
puts <<~MD
  ## Big integers

  Times in nanoseconds and allocations per iteration, including operand access and observation.
  Labels give operation, left width and right width in bits. Unary cases ignore the right width.
  Read measures the checksum loop alone. Division and remainder here use a fixed divisor.

MD
timings("#{dir}/results.csv", false)
puts <<~MD
  ## Divisor reuse

  Nanoseconds and allocations per iteration. Each pair uses identical code and trip counts.
  Fixed reads four copies of the same divisor. Cycle reads four different divisors in turn.

MD
timings("#{dir}/divisors.csv", false)
puts <<~MD
  ## Temporary lifetime diagnostic

  Positive 1,024-bit operands. Median nanoseconds per operation and peak resident MiB
  of the whole process, including parsing. Eight fresh processes per cell. Reuse is a
  modified Cinder benchmark with an explicit release after the last read.

MD
table(["Case", "n", "Program", "ns/op", "MiB"])
groups = CSV.read("#{dir}/memory.csv", headers: true).group_by { |r| r.values_at("case", "iterations", "program") }
groups.each do |(op, n, program), rows|
  ns = median(rows.map { |r| r["ns"].to_f }) / n.to_i
  rss = median(rows.map { |r| r["peak_bytes"].to_f }) / (1024**2)
  label = { "w" => "Cinder", "llvm" => "Clang", "b" => "Blood", "reuse" => "Reuse" }.fetch(program)
  puts "| #{op} | #{n} | #{label} | #{number(ns)} | #{number(rss)} |"
end

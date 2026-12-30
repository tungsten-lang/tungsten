# frozen_string_literal: true

# Inspect paired M3 Max builds. Recreate the tables with paths.py and
# ../armcopy/copies.py first. These checks have no wall-clock threshold.
require "csv"

dir = ARGV.fetch(0)
tables = ARGV.fetch(1, __dir__)
%w[match.ll clang.ll].each do |file|
  ir = File.read(File.join(dir, file))
  calls = ir.scan(/call i64 @w_bigint_sub_ordered_raw\([^\n]+/)
  raise "missing ordered paths in #{file}" unless calls.size >= 3
  raise "missing operand order in #{file}" unless [0, 1].all? { |n| calls.any? { |s| s.end_with?("i64 #{n})") } }
  raise "unreduced scan in #{file}" unless ir.include?("call i64 @w_array_range_bit_sum(")
end

def load_counts(dir, file)
  CSV.read(File.join(dir, file), headers: true).to_h { |row| [[row.fetch("build"), row.fetch("symbol")], row] }
end

def transfers(row)
  Integer(row.fetch("ldr_sp")) + Integer(row.fetch("str_sp"))
end

counts = load_counts(tables, "same-ir.csv")
%w[_w:big_ops all].each do |symbol|
  before, allocated, final = %w[prior allocator final].map { |build| counts.fetch([build, symbol]) }
  raise "missing spill reduction in #{symbol}" unless transfers(allocated) < transfers(before)
  %w[ldr_sp str_sp mov_x mov_w].each do |key|
    raise "page fitting changed #{key} in #{symbol}" unless allocated[key] == final[key]
  end
end
paths = load_counts(tables, "paths.csv")
sub = paths.fetch(["current-clang", "_w:BigInt#-__ovl_BigInt"])
raise "fixed subtraction acquired a frame" unless sub["stack"] == "0" && sub["calls"] == "0"
%w[_w:__bigint_mul2_raw _w:__bigint_mul4_raw].each do |name|
  previous, current = %w[previous-clang current-clang].map { |build| paths.fetch([build, name]) }
  %w[calls stack].each do |key|
    raise "extra #{key} in #{name}" if Integer(current[key]) > Integer(previous[key])
  end
end
puts "Verified ordered subtraction, scan reduction, short multiplies and Cinder spill reductions"

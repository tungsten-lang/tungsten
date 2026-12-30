# frozen_string_literal: true

# After tuned/guard.rb, keep the three LLVM-IR objects unchanged and
# vary only the input in the C driver. Every array word is checksummed.
require "open3"

dir = File.expand_path("../../../build/blood/guard", __dir__)
driver = File.read("#{__dir__}/../tuned/guard.c")
programs = %w[old cinder clang]
driver.sub!("argc != 3", "argc != 5")
driver.sub!("uint64_t *data", "uint64_t mask = strtoull(argv[3], NULL, 10), fill = strtoull(argv[4], NULL, 10);\n  uint64_t *data")
abort "driver changed" unless driver.sub!("state ^ (state >> 27);", "((state ^ (state >> 27)) & mask) | fill;")
source = "#{dir}/distribution.c"
File.write(source, driver)
programs.each do |name|
  system(ENV.fetch("CC", "clang"), "-O3", "-mcpu=native", source, "#{dir}/#{name}.o",
         "-o", "#{dir}/distribution-#{name}", exception: true)
end
# All three patterns touch every page before the timer. With v == 0,
# a remains 3 and b alternates between 7 and 4.
full = (1 << 64) - 1
patterns = [["never", 0, full], ["always", 0, 0], ["random", full, 0]]
n = 4_194_304
puts "case,round,iterations,old_ns,cinder_ns,clang_ns,checksum"
(0..12).each do |round|
  patterns.rotate(round).each do |pattern, mask, fill|
    order = programs.rotate(round)
    order.reverse! if ((round - 1) / programs.size).odd?
    expected = nil
    times = order.to_h do |name|
      result, status = Open3.capture2("#{dir}/distribution-#{name}", n.to_s, (131 + round).to_s, mask.to_s, fill.to_s)
      time, check = result.split.map { |s| Integer(s) }
      expected ||= check
      raise "incorrect #{pattern} #{name}" unless status.success? && time.positive? && check && expected == check
      [name, time]
    end
    puts [pattern, round, n, *times.values_at(*programs), expected].join(",") if round.positive?
  end
end

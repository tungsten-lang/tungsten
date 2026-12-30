# frozen_string_literal: true

# Instrument a separate copy of the matched release source. Read the
# counters before formatting stdout. Keep input parsing outside the span.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
base = "#{root}/build/blood"
dir = "#{base}/counters"
FileUtils.mkdir_p(dir)
FileUtils.cp("#{base}/match/package.blood", dir)
src = File.read("#{base}/match/main.blood")
src.gsub!(/^( *)(let )?before = std.perf.heap_allocs\(\)/) do
  prefix = "#{Regexp.last_match(1)}#{Regexp.last_match(2)}"
  %w[heap_bytes buffer_copies].map { |key| "#{prefix}prev_#{key} = std.perf.#{key}()\n" }.join + Regexp.last_match(0)
end
src.gsub!(/^( *)let allocs = std.perf.heap_allocs\(\) - before/) do
  space = Regexp.last_match(1)
  Regexp.last_match(0) + %w[heap_bytes buffer_copies].map { |key| "\n#{space}let delta_#{key} = std.perf.#{key}() - prev_#{key}" }.join
end
src.gsub!("$allocs\\n", "$allocs $delta_heap_bytes $delta_buffer_copies\\n")
File.write("#{dir}/main.blood", src)
Dir.chdir(dir) do
  system(ENV.fetch("BLOOD", "#{base}/toolchain/blood"), "build", "--release", "--opt", "3", "--lto", "full",
         "-o", "#{dir}/instrumented", out: "build.log", err: [:child, :out], exception: true)
end

xs = Array.new(4) { |i| (3 << 1022) + 313 * i }
y = (2 << 1022) + 77
puts "case,nocache,iterations,allocations,heap_bytes,copies,checksum"
%w[read add sub xor mul square shl parse format map render scan].each do |op|
  args = %w[map render scan].include?(op) ? [131, "a"] : [y, *xs]
  n = op == "scan" ? 500 : 10_000
  params = [op, n, *args].map(&:to_s)
  _, expected, expected_allocs = Open3.capture2("#{base}/b", *params).first.split
  [nil, "1"].each do |nocache|
    data, status = Open3.capture2({ "BLOOD_RT_NOCACHE" => nocache }, "#{dir}/instrumented", *params)
    _, total, allocs, bytes, copies = data.split
    raise "mismatch in #{op}" unless status.success? && total == expected && copies && (nocache || allocs == expected_allocs)
    puts [op, nocache || 0, n, allocs, bytes, copies, total].join(",")
  end
end

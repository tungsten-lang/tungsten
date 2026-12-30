# frozen_string_literal: true

# Include the whole construction pass in the timer. Build outside
# the comparison so all four programs can run without compiler load.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
dir = "#{root}/build/blood/tables"
unless ARGV.include?("--run-only")
  FileUtils.mkdir_p(dir)
  FileUtils.cp("#{root}/build/blood/match/package.blood", dir)
  FileUtils.cp("#{__dir__}/build_tables.blood", "#{dir}/main.blood")
  blood = ENV.fetch("BLOOD", "#{root}/build/blood/toolchain/blood")
  system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/blood",
         chdir: dir, out: $stderr, exception: true)
  %w[cinder clang].each do |backend|
    system({ "TUNGSTEN_BACKEND" => backend }, "#{root}/bin/tungsten", "--release", "-o", "#{dir}/#{backend}",
           "#{root}/benchmarks/blood/buckets/build_tables.w", out: $stderr, exception: true)
  end
end
exit if ARGV.include?("--build-only")

programs = { "cinder" => "#{dir}/cinder", "clang" => "#{dir}/clang",
             "blood" => "#{dir}/blood", "old" => "#{ENV.fetch('BASELINE')}/tables" }
orders = [programs.keys, programs.keys.reverse, %w[blood cinder old clang]].flat_map { |a| 4.times.map { |i| a.rotate(i) } }
n = 128
puts "case,round,order,iterations,cinder_ns,clang_ns,blood_ns,checksum,old_ns"
[programs.keys, *orders].each_with_index do |order, round|
  [0, 1].rotate(round).each do |squared|
    expected = n * (squared.zero? ? 5120 : 4096) + 2048 * n * (n + 1) / 2
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), n.to_s, squared.to_s)
      ns, checksum = out.split.map(&:to_i)
      raise "#{name} #{squared} got #{out}" unless status.success? && ns.positive? && checksum == expected

      [name, ns]
    end
    next if round.zero?

    label = squared.zero? ? "alias1024" : "scattered"
    puts [label, round, order.join("/"), n, *times.values_at("cinder", "clang", "blood"), expected, times["old"]].join(",")
  end
end

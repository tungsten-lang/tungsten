# frozen_string_literal: true

# Run after lanes/tables.rb --build-only. Keep the two workloads
# identical and give Blood the final entry count at creation.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
dir = "#{root}/build/blood/reserve"
tables = "#{root}/build/blood/tables"
FileUtils.mkdir_p(dir)
FileUtils.cp("#{__dir__}/package.blood", dir)
source = File.read("#{__dir__}/../lanes/build_tables.blood")
source.sub!("Map.new()", "Map.with_capacity(if squared == 0 { 5120 } else { 4096 })") or abort "constructor changed"
File.write("#{dir}/main.blood", source)
blood = ENV.fetch("BLOOD", "#{root}/build/blood/toolchain/blood")
%w[check lint].each { |cmd| system(blood, cmd, chdir: dir, out: $stderr, exception: true) }
system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/reserved",
       chdir: dir, out: $stderr, exception: true)
programs = { "cinder" => "#{tables}/cinder", "clang" => "#{tables}/clang",
             "blood" => "#{tables}/blood", "reserved" => "#{dir}/reserved" }
orders = [programs.keys, programs.keys.reverse, %w[blood cinder reserved clang]].flat_map { |a| 4.times.map { |i| a.rotate(i) } }
n = 256
puts "case,round,order,iterations,cinder_ns,clang_ns,blood_ns,reserved_ns,checksum"
[programs.keys, *orders].each_with_index do |order, round|
  [0, 1].rotate(round).each do |square|
    expected = n * (square.zero? ? 5120 : 4096) + 2048 * n * (n + 1) / 2
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), n.to_s, square.to_s)
      ns, check = out.split.map { |field| Integer(field) }
      raise "#{name} #{square} got #{out}" unless status.success? && ns.positive? && check == expected

      [name, ns]
    end
    next if round.zero?

    puts [square.zero? ? "alias1024" : "scattered", round, order.join("/"), n,
          *times.values_at(*programs.keys), expected].join(",")
  end
end

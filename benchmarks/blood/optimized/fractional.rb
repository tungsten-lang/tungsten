# frozen_string_literal: true

# Complement the integral-valued f64 dot product with rounded products.
# Use a saved executable when the old assembler cannot read current
# Core. Otherwise give both Cinder versions the same release IR.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
build = "#{root}/build/blood"
dir = "#{build}/fractional"
baseline = ENV.fetch("BASELINE")
saved = File.join(baseline, "fractional", "cinder")
unless ARGV.include?("--run-only")
  FileUtils.mkdir_p(dir)
  FileUtils.cp("#{build}/match/package.blood", dir)
  %w[w blood].each do |language|
    source = File.read("#{__dir__}/../kernels.#{language}")
    prefix = language == "w" ? "~" : ""
    raise "dot template drift" unless source.sub!(/^( *y\[j\] = )(.*255.*)$/, "\\1(\\2) + #{prefix}0.1")
    File.write("#{dir}/main.#{language}", source)
  end
  blood = ENV.fetch("BLOOD", "#{build}/toolchain/blood")
  system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/blood", chdir: dir,
         exception: true)
  %w[clang cinder].each do |backend|
    env = { "TUNGSTEN_BACKEND" => backend, "TUNGSTEN_LL_DIR" => dir, "TUNGSTEN_INCREMENTAL" => "0" }
    system(env, "#{root}/bin/tungsten", "--release", "-o", "#{dir}/#{backend}", "#{dir}/main.w",
           out: "#{dir}/#{backend}.log", err: [:child, :out], exception: true)
  end
  unless File.executable?(saved)
    old = File.join(baseline, "bin", "cinder")
    system({ "TUNGSTEN_ROOT" => root, "TUNGSTEN_SHARD_CACHE" => "0" }, old, "compile", "-mcpu=native",
           "-O3", "--no-debug", "--lto", "#{dir}/main.ll", "-o", "#{dir}/old", exception: true)
  end
end
exit if ARGV.include?("--build-only")

programs = %w[old cinder clang blood]
n = 5000
x = Array.new(4096) { |i| ((i + 131) & 255).to_f }
y = Array.new(4096) { |i| ((i * 131) & 255) + 0.1 }
sum = 0.0
n.times do |i|
  x[i & 4095] += 1.0
  4096.times { |j| sum += x[j] * y[j] }
end
puts "round,iterations,old_ns,cinder_ns,clang_ns,blood_ns,checksum"
(0..12).each do |round|
  order = programs.rotate(round)
  order.reverse! if ((round - 1) / programs.size).odd?
  times = order.to_h do |backend|
    program = backend == "old" && File.executable?(saved) ? saved : "#{dir}/#{backend}"
    out, status = Open3.capture2(program, "dot", n.to_s, "131", "a")
    elapsed, total = out.split.map(&:to_i)
    raise "#{backend} #{out} expected #{sum.to_i}" unless status.success? && total == sum.to_i
    [backend, elapsed]
  end
  puts [round, n, *times.values_at(*programs), sum.to_i].join(",") if round.positive?
end

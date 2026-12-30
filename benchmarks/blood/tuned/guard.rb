# frozen_string_literal: true

# Cinder and Clang consume identical LLVM IR. Blood compiles the same
# algorithm over a Vec. The C reference in scalar.c checks every store.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
build = "#{root}/build/blood"
dir = "#{build}/guard"
bit = "#{root}/bits/tungsten-cinder"
cc = ENV.fetch("CC", "clang")
programs = %w[old cinder clang blood]

unless ARGV.include?("--run-only")
  FileUtils.mkdir_p(dir)
  source = File.read("#{bit}/spec/fixtures/scalar.ll")
  ir = source.match(/^define i64 @guarded_update\(.*?^\}/m)[0]
  File.write("#{dir}/guard.ll", ir + "\n" + source.lines.grep(/^!3141/).join)
  compilers = { "old" => "#{ENV.fetch('BASELINE')}/bin/cinder", "cinder" => "#{bit}/bin/cinder" }
  compilers.each do |name, compiler|
    system(compiler, "compile", "-mcpu=native", "-O3", "--no-debug", "-c", "#{dir}/guard.ll",
           "-o", "#{dir}/#{name}.o", exception: true)
  end
  system(cc, "-O3", "-mcpu=native", "-c", "#{dir}/guard.ll", "-o", "#{dir}/clang.o", exception: true)
  %w[old cinder clang].each do |name|
    system(cc, "-O3", "-mcpu=native", "#{__dir__}/guard.c", "#{dir}/#{name}.o", "-o", "#{dir}/#{name}", exception: true)
  end
  FileUtils.cp("#{build}/match/package.blood", dir)
  FileUtils.cp("#{__dir__}/guard.blood", "#{dir}/main.blood")
  system(ENV.fetch("BLOOD", "#{build}/toolchain/blood"), "build", "--release", "--opt", "3", "--lto", "full",
         "-o", "#{dir}/blood", chdir: dir, out: $stderr, exception: true)
end
exit if ARGV.include?("--build-only")

n = 4_194_304
puts ["case", "round", "iterations", *programs.map { |k| "#{k}_ns" }, "checksum"].join(",")
(0..12).each do |round|
  order = programs.rotate(round)
  order.reverse! if ((round - 1) / programs.size).odd?
  expected = nil
  times = order.to_h do |program|
    out, status = Open3.capture2("#{dir}/#{program}", n.to_s, (131 + round).to_s)
    elapsed, result = out.split.map { |v| Integer(v) }
    expected ||= result
    raise "#{program} #{out} expected #{expected}" unless status.success? && result && result == expected
    [program, elapsed]
  end
  puts ["guard", round, n, *times.values_at(*programs), expected].join(",") if round.positive?
end

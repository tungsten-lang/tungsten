# frozen_string_literal: true

# Run from a source checkout. JSON on stdout, progress on stderr.
require "digest"
require "json"
require "open3"
require "optparse"
require "tmpdir"

Dir.chdir(File.expand_path("../../..", __dir__))
PROGRAMS = {
  "collatz" => ["collatz/collatz"],
  "gcd" => ["gcd/gcd"],
  "mandelbrot" => ["suite/mandelbrot"],
  "float_mul" => ["primitives/float_mul", "60000000"],
  "array_get" => ["primitives/array_get", "200000000"],
  "array_fill" => ["suite/array_fill"],
  "popcount" => ["bit_ops/count_ones", nil, %w[u32 mixed bitops 100000000]],
  "array_sort" => ["suite/array_sort"],
  "fib" => ["fib/fib"]
}.freeze
ADDITIONAL = {
  "int_mul" => ["primitives/int_mul", "100000000"],
  "int_bitops" => ["primitives/int_bitops", "100000000"],
  "hash_get" => ["primitives/hash_get", "8000000"],
  "method_call" => ["primitives/method_call", "10000000"],
  "array_get_heap" => ["primitives/array_get_heap", "200000000"],
  "julia" => ["suite/julia"],
  "nbody" => ["suite/nbody"],
  "string_scan" => ["suite/string_scan"],
  "suite_collatz" => ["suite/collatz"],
  "decimal_e" => ["suite/decimal_e"],
  "string_build" => ["suite/string_build"],
  "bigint_fib" => ["suite/bigint_fib"],
  "rational_harmonic" => ["suite/rational_harmonic"],
  "linalg_matmul" => ["suite/linalg_matmul"],
  "levenshtein" => ["levenshtein/levenshtein"]
}.freeze
ALL_PROGRAMS = PROGRAMS.merge(ADDITIONAL).freeze
BACKENDS = %w[cinder clang].freeze
CINDER = "bits/tungsten-cinder/bin/cinder"

def timed(*command, env: {})
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, err, status = Open3.capture3(env, *command)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  abort "#{command.join(' ')} failed (#{status})\n#{out}#{err}" unless status.success?
  [elapsed * 1000, out]
end

# Preserve the operation count and checksum. Discard only the time the
# program itself measured, since this runner times the whole process.
def result(name, output)
  if name == "popcount"
    match = /\ARESULT\|(u32\.mixed\.bitops)\|[^|\n]+\|(\d+)\z/.match(output.strip)
    abort "Unexpected popcount output #{output.inspect}" unless match
    match.captures.join("|")
  else
    output.lines.reject { |line| line.start_with?("elapsed: ") }.join.strip
  end
end

def median(values)
  sorted = values.sort
  (sorted[(values.size - 1) / 2] + sorted[values.size / 2]) / 2.0
end

def measure(name, phase, samples)
  times = BACKENDS.to_h { |backend| [backend, []] }
  # Untimed warmup for this phase, then alternate which compiler goes first.
  (0..samples).each do |i|
    (i.even? ? BACKENDS : BACKENDS.reverse).each do |backend|
      ms = yield backend
      times[backend] << ms if i.positive?
    end
  end
  a, b = BACKENDS.map { |backend| times.fetch(backend) }
  wins = a.zip(b).count { |x, y| x < y }
  warn format("%-12s %-10s %8.2f / %8.2f ms   %d/%d", name, phase, median(a), median(b), wins, samples)
  { ms: times, cinder_wins: wins, median_ratio: median(a) / median(b) }
end

samples = 6
run_samples = nil
all = false
options = OptionParser.new do |opts|
  opts.banner = "Usage: ruby #{__FILE__} [options] [#{ALL_PROGRAMS.keys.join(' ')}]"
  opts.on("--all", "Include all #{ALL_PROGRAMS.size} programs (default #{PROGRAMS.size})") { all = true }
  opts.on("--run-samples N", Integer, "Override the sample count for binary execution") { |n| run_samples = n }
  opts.on("--samples N", Integer, "Measured pairs per phase (default 6)") { |n| samples = n }
end
options.parse!
run_samples ||= samples
abort "Expected positive sample counts" unless samples.positive? && run_samples.positive?
abort options.to_s if all && !ARGV.empty?
names = all ? ALL_PROGRAMS.keys : (ARGV.empty? ? PROGRAMS.keys : ARGV.uniq)
abort options.to_s unless (names - ALL_PROGRAMS.keys).empty?

ENV.update("TUNGSTEN_ROOT" => Dir.pwd, "BIT_HOME" => File.expand_path("bits"),
           "TUNGSTEN_INCREMENTAL" => "0", "TUNGSTEN_LINK_CACHE" => "0")
%w[TUNGSTEN_BACKEND TUNGSTEN_SHARD_CACHE TUNGSTEN_CLANG_OPT TUNGSTEN_LL_DIR TUNGSTEN_LL_PATH
   CINDER_OPT_FLAGS BENCH_ITERS].each { |key| ENV.delete(key) }
cc = timed("bin/commands/toolchain.sh", "cc").last.strip
timed("bin/cinder", "info")
report = { clang: timed(cc, "--version").last.lines.first.strip, cinder_sha256: Digest::SHA256.file(CINDER).hexdigest,
           compiler_sha256: Digest::SHA256.file("bin/tungsten-compiler").hexdigest,
           host: RUBY_PLATFORM, samples: samples, run_samples: run_samples, programs: {} }
warn "Medians in Cinder / Clang order, followed by pairs won by Cinder"
Dir.mktmpdir("cinder-compare-") do |dir|
  names.each do |name|
    path, iterations, args = ALL_PROGRAMS.fetch(name)
    source = "benchmarks/#{path}.w"
    ir = File.join(dir, "#{name}.ll")
    File.binwrite(ir, timed("bin/tungsten", "--release", "--ll", source).last)
    record = report[:programs][name] = {
      source: source, iterations: iterations, args: args || [], ir_sha256: Digest::SHA256.file(ir).hexdigest
    }
    record[:object] = measure(name, "object", samples) do |backend|
      command = backend == "cinder" ? [CINDER, "compile", "-O3", "--no-lto", "--no-debug"] :
                                     [cc, "-O3", "-fmerge-all-constants"]
      timed(*command, "-c", ir, "-o", File.join(dir, "#{backend}.o")).first
    end
    binaries = BACKENDS.to_h { |backend| [backend, File.join(dir, "#{name}-#{backend}")] }
    run = lambda do |backend|
      ms, output = timed(binaries.fetch(backend), *args, env: { "BENCH_ITERS" => iterations })
      observed = result(name, output)
      record[:result] ||= observed
      if observed.empty? || observed != record[:result]
        abort "#{name} (#{backend}) produced #{observed.inspect}, expected #{record[:result].inspect}"
      end
      ms
    end
    %i[no_reuse warm].each do |phase|
      env = { "TUNGSTEN_SHARD_CACHE" => phase == :warm ? nil : "0" }
      record[phase] = measure(name, phase, samples) do |backend|
        timed("bin/tungsten", "--release", "--#{backend}", "-o", binaries.fetch(backend), source, env: env).first
      end
      BACKENDS.each { |backend| run.call(backend) }
    end
    record[:size_bytes] = binaries.transform_values { |file| File.size(file) }
    record[:run] = measure(name, "run", run_samples, &run)
  end
end
# Give programs equal weight so a single slow compilation cannot dominate.
report[:summary] = %i[object no_reuse warm run].to_h do |phase|
  rows = report[:programs].values.map { |program| program.fetch(phase) }
  pairs = rows.sum { |row| row[:ms].fetch("cinder").size }
  wins = rows.sum { |row| row[:cinder_wins] }
  faster = rows.count { |row| row[:median_ratio] < 1 }
  ratio = Math.exp(rows.sum { |row| Math.log(row[:median_ratio]) } / rows.size)
  warn format("%-10s ratio %.3f, Cinder faster on %d/%d medians and %d/%d pairs", phase, ratio, faster, rows.size, wins, pairs)
  [phase, { geometric_mean_ratio: ratio, faster_medians: faster, cinder_wins: wins, pairs: pairs }]
end
puts JSON.pretty_generate(report)

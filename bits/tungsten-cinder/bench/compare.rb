# frozen_string_literal: true

# Run from a source checkout. JSON on stdout, progress on stderr.
require "digest"
require "json"
require "open3"
require "optparse"
require "tmpdir"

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

def measure(name, phase, samples, order: BACKENDS)
  times = BACKENDS.to_h { |backend| [backend, []] }
  # Untimed warmup for this phase, then alternate which compiler goes first.
  (0..samples).each do |i|
    (i.even? ? order : order.reverse).each do |backend|
      ms = yield backend
      times[backend] << ms if i.positive?
    end
  end
  a, b = BACKENDS.map { |backend| times.fetch(backend) }
  wins = a.zip(b).count { |x, y| x < y }
  warn format("%-12s %-10s %8.2f / %8.2f ms   %d/%d", name, phase, median(a), median(b), wins, samples)
  { ms: times, first_measured: order.last, cinder_wins: wins, median_ratio: median(a) / median(b) }
end

# Require the same lead in both orders. A tie counts for neither side.
def consistent_winner(first, second)
  counts = [first, second].flat_map { |batch| batch[:ms].values.map(&:size) }
  return "insufficient" if counts.min < 16 || counts.uniq.size != 1

  BACKENDS.each do |backend|
    other = (BACKENDS - [backend]).first
    ahead = [first, second].all? do |batch|
      a, b = batch[:ms].values_at(backend, other)
      median(a) < 0.99 * median(b) && a.zip(b).count { |x, y| x < y } * 16 >= 13 * a.size
    end
    return backend if ahead
  end
  "mixed"
end

# A cold front-end cache can change the set of definitions emitted into a
# module. Only retry on input mismatch, before either executable is timed.
def matched_release_ir(name, source)
  first = nil
  2.times do
    hashes = BACKENDS.to_h do |backend|
      Dir.mktmpdir("cinder-ir-") do |dir|
        yield backend, dir
        path = File.join(dir, "#{File.basename(source, ".w")}.ll")
        abort "#{name}: #{backend} emitted no IR" unless File.size?(path)
        [backend, Digest::SHA256.file(path).hexdigest]
      end
    end
    if hashes.values.uniq.one?
      result = { ir_sha256: hashes.values.first }
      result[:initial_ir_mismatch] = first if first
      return result
    end
    abort "#{name}: mismatched release IR after retry #{hashes}" if first
    first = hashes
    warn "#{name}: different release IR, rebuilding both backends before timing"
  end
end

def reference_result(programs, name, input)
  matches = programs.select do |row|
    row["source"] == input[:source] && row["iterations"] == input[:iterations] && row["args"] == input[:args]
  end
  abort "Expected one reference for #{name} with matching inputs" unless matches.size == 1
  row = matches.first
  if row["source_sha256"] && row["source_sha256"] != input[:source_sha256]
    abort "Benchmark source changed for #{name}"
  end
  value = row["result"]
  abort "Missing reference output for #{name}" unless value.is_a?(String) && !value.empty?
  value
end

return unless $PROGRAM_NAME == __FILE__

samples = 6
run_samples = nil
run_only = false
reference = nil
all = false
options = OptionParser.new do |opts|
  opts.banner = "Usage: ruby #{__FILE__} [options] [#{ALL_PROGRAMS.keys.join(' ')}]"
  opts.on("--all", "Include all #{ALL_PROGRAMS.size} programs (default #{PROGRAMS.size})") { all = true }
  opts.on("--run-only", "Build once, then time two opposite-order batches (default 16 pairs each)") { run_only = true }
  opts.on("--reference FILE", "Check outputs against an earlier JSON report") { |file| reference = file }
  opts.on("--run-samples N", Integer, "Override the sample count for binary execution") { |n| run_samples = n }
  opts.on("--samples N", Integer, "Measured pairs per phase (default 6)") { |n| samples = n }
end
options.parse!
run_samples ||= run_only ? 16 : samples
abort "Expected positive sample counts" unless samples.positive? && run_samples.positive?
abort options.to_s if all && !ARGV.empty?
names = all ? ALL_PROGRAMS.keys : (ARGV.empty? ? PROGRAMS.keys : ARGV.uniq)
abort options.to_s unless (names - ALL_PROGRAMS.keys).empty?

# Resolve the reference relative to the caller, benchmark paths relative to the checkout.
if reference
  begin
    reference_data = File.binread(reference)
    document = JSON.parse(reference_data)
    rows = document["programs"] if document.is_a?(Hash)
    abort "Invalid reference report #{reference}" unless rows.is_a?(Hash) && rows.values.all?(Hash)
    expected = rows.values
  rescue JSON::ParserError, SystemCallError => e
    abort "Cannot read reference #{reference}: #{e.message}"
  end
end
Dir.chdir(File.expand_path("../../..", __dir__))
ENV.update("TUNGSTEN_ROOT" => Dir.pwd, "BIT_HOME" => File.expand_path("bits"),
           "TUNGSTEN_INCREMENTAL" => "0", "TUNGSTEN_LINK_CACHE" => "0")
%w[TUNGSTEN_BACKEND TUNGSTEN_SHARD_CACHE TUNGSTEN_CLANG_OPT TUNGSTEN_LL_DIR TUNGSTEN_LL_PATH
   CINDER_OPT_FLAGS BENCH_ITERS].each { |key| ENV.delete(key) }
cc = timed("bin/commands/toolchain.sh", "cc").last.strip
timed("bin/cinder", "info")
report = { clang: timed(cc, "--version").last.lines.first.strip, cinder_sha256: Digest::SHA256.file(CINDER).hexdigest,
           compiler_sha256: Digest::SHA256.file("bin/tungsten-compiler").hexdigest,
           host: RUBY_PLATFORM, samples: run_only ? 0 : samples, run_samples: run_samples, programs: {} }
report[:reference_sha256] = Digest::SHA256.hexdigest(reference_data) if reference
warn "Medians in Cinder / Clang order, followed by pairs won by Cinder"
Dir.mktmpdir("cinder-compare-") do |dir|
  runners = {}
  names.each do |name|
    path, iterations, args = ALL_PROGRAMS.fetch(name)
    source = "benchmarks/#{path}.w"
    record = report[:programs][name] = {
      source: source, iterations: iterations, args: args || [], source_sha256: Digest::SHA256.file(source).hexdigest
    }
    record[:result] = reference_result(expected, name, record) if expected
    unless run_only
      ir = File.join(dir, "#{name}.ll")
      File.binwrite(ir, timed("bin/tungsten", "--release", "--ll", source).last)
      record[:ir_sha256] = Digest::SHA256.file(ir).hexdigest
      record[:object] = measure(name, "object", samples) do |backend|
        command = backend == "cinder" ? [CINDER, "compile", "-O3", "--no-lto", "--no-debug"] :
                                       [cc, "-O3", "-fmerge-all-constants"]
        timed(*command, "-c", ir, "-o", File.join(dir, "#{backend}.o")).first
      end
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
    build = lambda do |backend, shard_cache, ir_dir = nil|
      timed("bin/tungsten", "--release", "--#{backend}", "-o", binaries.fetch(backend), source,
            env: { "TUNGSTEN_SHARD_CACHE" => shard_cache, "TUNGSTEN_LL_DIR" => ir_dir }).first
    end
    if run_only
      record.merge!(matched_release_ir(name, source) do |backend, ir_dir|
        build.call(backend, "0", ir_dir)
      end)
      runners[name] = run
    else
      %i[no_reuse warm].each do |phase|
        record[phase] = measure(name, phase, samples) { |backend| build.call(backend, phase == :warm ? nil : "0") }
        BACKENDS.each { |backend| run.call(backend) }
      end
      record[:run] = measure(name, "run", run_samples, &run)
    end
    record[:size_bytes] = binaries.transform_values { |file| File.size(file) }
    record[:binary_sha256] = binaries.transform_values { |file| Digest::SHA256.file(file).hexdigest }
  end
  # Finish all builds before timing either batch. The same executables, arguments
  # and reference outputs are used for both, including the warmup pairs.
  if run_only
    { run: BACKENDS, run_reversed: BACKENDS.reverse }.each do |phase, order|
      runners.each do |name, run|
        report[:programs][name][phase] = measure(name, phase, run_samples, order: order, &run)
      end
    end
    report[:consistency] = report[:programs].transform_values do |row|
      consistent_winner(row[:run], row[:run_reversed])
    end
    warn "Consistent leads across both orders #{report[:consistency].values.tally}"
  end
end
# Give programs equal weight so a single slow compilation cannot dominate.
phases = run_only ? %i[run run_reversed] : %i[object no_reuse warm run]
report[:summary] = phases.to_h do |phase|
  rows = report[:programs].values.map { |program| program.fetch(phase) }
  pairs = rows.sum { |row| row[:ms].fetch("cinder").size }
  wins = rows.sum { |row| row[:cinder_wins] }
  faster = rows.count { |row| row[:median_ratio] < 1 }
  ratio = Math.exp(rows.sum { |row| Math.log(row[:median_ratio]) } / rows.size)
  warn format("%-10s ratio %.3f, Cinder faster on %d/%d medians and %d/%d pairs", phase, ratio, faster, rows.size, wins, pairs)
  [phase, { geometric_mean_ratio: ratio, faster_medians: faster, cinder_wins: wins, pairs: pairs }]
end
puts JSON.pretty_generate(report)

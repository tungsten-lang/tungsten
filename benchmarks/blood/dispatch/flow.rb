# frozen_string_literal: true

require "fileutils"
require "open3"
require_relative "paired"

root = File.expand_path("../../..", __dir__)
CASE_SHIFT = Integer(ENV.fetch("CASE_SHIFT", 15))
abort "CASE_SHIFT must be between 1 and 25" unless (1..25).cover?(CASE_SHIFT)
variant = CASE_SHIFT != 15
dir = "#{root}/build/blood/flow" + (variant ? "-#{CASE_SHIFT}" : "")
unless ARGV.include?("--run-only")
  FileUtils.mkdir_p(dir)
  FileUtils.cp("#{__dir__}/package.blood", dir)
  # Keep the shift a compile-time constant in both programs. Changing
  # which bits drive the choice changes the period of the key stream.
  { "flow.blood" => "main.blood", "flow.w" => "flow.w" }.each do |src, dest|
    next if !variant && src == "flow.w"

    code = File.read("#{__dir__}/#{src}")
    abort "case expressions changed" unless code.scan("x >> 15").size == 3
    File.write("#{dir}/#{dest}", code.gsub("x >> 15", "x >> #{CASE_SHIFT}"))
  end
  blood = ENV.fetch("BLOOD", "#{root}/build/blood/toolchain/blood")
  %w[check lint].each { |cmd| system(blood, cmd, chdir: dir, out: $stderr, exception: true) }
  %w[exe ir].each do |mode|
    out = mode == "exe" ? "blood" : "blood.ll"
    opts = mode == "exe" ? %w[--opt 3 --lto full] : []
    system(blood, "build", "--release", *opts, "--emit", mode, "-o", "#{dir}/#{out}",
           chdir: dir, out: $stderr, exception: true)
  end
  %w[cinder clang].each do |backend|
    env = { "TUNGSTEN_BACKEND" => backend, "TUNGSTEN_LL_DIR" => dir, "TUNGSTEN_INCREMENTAL" => "0",
            "CINDER_SYMBOL_MAP" => ("#{dir}/cinder.map" if backend == "cinder") }
    system(env, "#{root}/bin/tungsten", "--release", "-o", "#{dir}/#{backend}",
           "#{variant ? dir : __dir__}/flow.w", out: $stderr, exception: true)
  end
end
exit if ARGV.include?("--build-only")

# An independent integer oracle runs before timing. Every program
# receives the same seed and iteration count for a given round.
def reference(kind, n, seed)
  x = seed
  values = [17, 233, 47, 313, 7, 199, 139, 83]
  sparse = Array.new(64, 83)
  [0, 7, 12, 23, 37, 45, 61].each_with_index { |k, i| sparse[k] = values[i] }
  mask = (1 << 31) - 1
  case kind
  when "dense", "table"
    n.times { x = (x * 1_664_525 + values[(x >> CASE_SHIFT) & 7]) & mask }
  when "sparse"
    n.times { x = (x * 1_664_525 + sparse[(x >> CASE_SHIFT) & 63]) & mask }
  when "select"
    n.times { x = (x * 1_664_525 + (x[16].zero? ? 4129 : 131_071)) & mask }
  when "capture"
    n.times { x = ((x * 1_664_525 + 1_013_904_223) & mask) ^ (seed & 1023) }
  when "alternating", "closed"
    n.times { |i| x = ((x * 1_664_525 + 1_013_904_223) & mask) ^ (i.odd? ? 37 : 0) }
  else
    n.times { x = (x * 1_664_525 + 1_013_904_223) & mask }
  end
  x
end

cases = %w[inline call callback capture select dense table sparse closed mono alternating]
cases = %w[dense table sparse] if variant
programs = DispatchPrograms.new(dir)
backends = programs.names
n = Integer(ENV.fetch("TRANSITIONS", "2000000"))
seeds = [91, 7429, 31_337, 818_281]
expected = cases.product(seeds).to_h { |kind, seed| [[kind, seed], reference(kind, n, seed)] }
puts "case,round,order,iterations,seed,#{backends.join("_ns,")}_ns,checksum"
programs.rounds.each do |round|
  cases.rotate(round).each do |kind|
    seed = seeds[round % seeds.size]
    order = programs.order(round, receivers: %w[mono alternating].include?(kind))
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), kind, n.to_s, seed.to_s)
      ns, check = out.split.map { |field| Integer(field) }
      correct = expected.fetch([kind, seed])
      # A folded recurrence can fit within one clock tick. Retain zero
      # samples verbatim, and still require a full independent checksum.
      timed = ns && (ns.positive? || (ns.zero? && %w[inline callback].include?(kind)))
      raise "#{name} #{kind} seed #{seed} expected #{correct}, got #{out}" unless status.success? && timed && check == correct

      [name, ns]
    end
    next if round.zero?

    puts [kind, round, order.join("/"), n, seed, *times.values_at(*backends), expected[[kind, seed]]].join(",")
  end
end

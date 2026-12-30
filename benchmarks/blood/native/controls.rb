# frozen_string_literal: true

# Keep the primary suite byte-for-byte comparable. Compile these controls
# separately so no changes to dispatch or code layout enter that comparison.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
scattered = ENV["SCATTERED"] == "1"
aliases = Integer(ENV.fetch("ALIASES", ENV["ALIASED"] == "1" ? 1 : 0))
abort "ALIASES must be between 0 and 1024" unless (0..1024).cover?(aliases)
aliased = aliases.positive?
abort "select only one collision control" if scattered && aliased
colliding = scattered || aliased || ENV["COLLIDING"] == "1"
permuted = colliding || ENV["PERMUTED"] == "1"
scenario = colliding ? "colliding" : (permuted ? "permuted" : "controls")
scenario = "scattered" if scattered
scenario = "aliased" if aliased
scenario = "alias#{aliases}" if aliases > 1
dir = "#{root}/build/blood/#{scenario}"
baseline = File.join(ENV["BASELINE"], scenario, "cinder") if ENV["BASELINE"]
FileUtils.mkdir_p(dir)
blood = ENV.fetch("BLOOD", "#{root}/build/blood/toolchain/blood")
FileUtils.cp("#{root}/build/blood/match/package.blood", dir)
%w[w blood].each do |language|
  src = File.read("#{__dir__}/../kernels.#{language}")
  native = language == "w"
  # Offsets keep every lookup outside the dense ordinal range. Odd keys are
  # present, even keys are absent. The second stream has about half misses.
  if native
    src.sub!('op == "map"', 'op == "sparse" || op == "mixed"')
    src.sub!("h[j] = j * seed\n      j += 1", "h[8193 + 2 * j] = j * seed\n      j += 1\n    shift = (op == \"sparse\" ? 1 : 0) ## i64")
    src.sub!("h[state >> 19]", "h[8193 + ((state >> 19) << shift)]")
    src.sub!('op == "render"', "op == \"emit\"\n    sink = StringBuffer(6000000)\n    start = clock()")
    src.sub!("total += decimal.size() + decimal.byte_at(0)\n      i += 1",
             "sink << decimal\n      i += 1\n    total = sink.size()")
  else
    src.sub!('op == "map"', 'op == "sparse" || op == "mixed"')
    src.sub!("h.insert(j, j * seed) }", "h.insert(8193 + 2 * j, j * seed) }\n        let shift: u64 = if op == \"sparse\" { 1 } else { 0 }")
    src.sub!("h.get(state >> 19)", "h.get(8193 + ((state >> 19) << shift))")
    src.sub!('op == "render" {', "op == \"emit\" {\n        let sink = std.bytes.Bytes.with_capacity(6000000)\n        start = std.perf.now_ns()")
    src.sub!("total += decimal.len() + decimal.byte(0).to_u64()\n            i += 1\n        }",
             "sink.push_str(decimal)\n            i += 1\n        }\n        total = sink.len()")
  end
  raise "control template drift" unless src.include?("8193 + ((") && src.include?("total = sink.")
  # Keep identical keys, values and lookup order. Gray code permutes
  # insertion order, revoking the regular-stride proof.
  if permuted
    pair = native ? "8193 + 2 * j] = j * seed" : "8193 + 2 * j, j * seed"
    raise "insertion template drift" unless src.sub!(pair, pair.gsub("j", "(j ^ (j >> 1))"))
  end
  if colliding
    # Preserve the stream of values and hit rate while forcing every
    # key into the same low-bit slot. Full hashes are still dispersed.
    raise "key template drift" unless src.sub!("8193 + 2 * ", "8193 + 16384 * ")
    pattern, shift = native ? ["? 1 : 0) ## i64", "? 14 : 13) ## i64"] : ["{ 1 } else { 0 }", "{ 14 } else { 13 }"]
    if scattered
      # Squaring also collides after discarding the 14 common bits.
      # In the mixed stream (2k)^2 << 12 is k^2 << 14, and odd inputs miss.
      gray = "(j ^ (j >> 1))"
      raise "square key template drift" unless src.sub!("16384 * #{gray}", "16384 * #{gray} * #{gray}")
      raise "square probe template drift" unless src.sub!("(state >> 19) << shift", "((state >> 19) * (state >> 19)) << shift")
      shift = shift.sub("13", "12")
    end
    raise "shift template drift" unless src.sub!("op == \"sparse\" #{pattern}", "op == \"sparse\" #{shift}")
    if aliased
      # Unqueried rows alias the first slots after the shift. Keep the
      # timed loop and the entire hit/miss stream byte-for-byte identical.
      anchor = native ? "    shift = (op" : "        let shift: u64 = if op"
      insert = native ? "    h[8193 + 16384 * 8192] = seed" : "        h.insert(8193 + 16384 * 8192, seed)"
      if aliases > 1
        insert = if native
                   "    j = 8192\n    while j < #{8192 + aliases}\n      h[8193 + 16384 * j] = seed\n      j += 1"
                 else
                   "        for j in 8192..#{8192 + aliases} { h.insert(8193 + 16384 * j, seed) }"
                 end
      end
      raise "alias template drift" unless src.sub!(anchor, "#{insert}\n#{anchor}")
    end
  end
  File.write("#{dir}/main.#{language}", src)
end
exit if ARGV.include?("--generate-only")
unless ARGV.include?("--run-only")
  Dir.chdir(dir) do
    system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/blood",
           out: $stderr, exception: true)
  end
  %w[cinder clang].each do |backend|
    env = { "TUNGSTEN_BACKEND" => backend }
    if permuted && backend == "cinder"
      env["TUNGSTEN_LL_DIR"] = dir
      env["TUNGSTEN_INCREMENTAL"] = "0"
    end
    system(env, "#{root}/bin/tungsten", "--release", "-o", "#{dir}/#{backend}",
           "#{dir}/main.w", out: "#{dir}/#{backend}.log", err: [:child, :out], exception: true)
  end
  if permuted && baseline && !File.executable?(baseline)
    old = File.join(ENV.fetch("BASELINE"), "bin", "cinder")
    system({ "TUNGSTEN_ROOT" => root, "TUNGSTEN_SHARD_CACHE" => "0" }, old, "compile", "-mcpu=native",
           "-O3", "--no-debug", "--lto", "#{dir}/main.ll", "-o", "#{dir}/old", exception: true)
  end
end
exit if ARGV.include?("--build-only")

programs = %w[cinder clang blood].to_h { |name| [name, "#{dir}/#{name}"] }
if ENV["BASELINE"]
  programs["old"] = File.executable?(baseline) ? baseline : "#{dir}/old"
end
puts ["case", "round", "iterations", *programs.keys.map { |name| "#{name}_ns" }, "checksum"].join(",")
# Use every starting position equally often in the twelve measured rounds.
orders = programs.keys.size.times.map { |i| programs.keys.rotate(i) }
{ "sparse" => 2_000_000, "mixed" => 2_000_000, "emit" => 800_000 }.each do |op, n|
  next if permuted && op == "emit"
  state = 131
  expected = n.times.sum do |i|
    next (i + 131).to_s.size if op == "emit"
    state = (state * 1_664_525 + 1_013_904_223) & 2_147_483_647
    k = state >> 19
    131 * (op == "sparse" ? k : k.even? ? k / 2 : 0)
  end
  (0..12).each do |round|
    order = orders[round % orders.size]
    order = order.reverse if ((round - 1) / orders.size).odd?
    times = order.to_h do |backend|
      out, status = Open3.capture2(programs.fetch(backend), op, n.to_s, "131", "a")
      elapsed, total = out.split.map(&:to_i)
      raise "#{op} #{backend} #{out} expected #{expected}" unless status.success? && total == expected
      [backend, elapsed]
    end
    puts [op, round, n, *times.values_at(*programs.keys), expected].join(",") if round.positive?
  end
end

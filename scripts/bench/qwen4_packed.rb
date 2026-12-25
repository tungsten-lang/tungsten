# frozen_string_literal: true

# Replay the December 24 measurements without a GPU, or prepare the two
# independent release drivers for qwen4_power.rb --packed.
require_relative "qwen4_power"

ROOT = File.expand_path("../..", __dir__)
EVIDENCE = File.join(ROOT, "bits/tungsten-llama/docs/qwen4-packed-2026-12-24.json")
REVISIONS = { "previous" => "4b7e6dc5ef12d8774945b6b4748682827d701999",
              "current" => "a2f667d5b7f13c35e4ab44b65fb4f6456f1b4174" }.freeze

def prepare(pack, reference)
  Dir.mkdir(pack)
  pack = File.realpath(pack)
  File.binwrite(File.join(pack, "previous-ids.u32le"), reference.flatten.pack("V*"))
  REVISIONS.each do |name, revision|
    # model.w resolves Metal files via __DIR__ at run time. Each binary
    # must keep its own source tree for the lifetime of the comparison.
    src = File.join(pack, "#{name}-src")
    Dir.mkdir(src)
    status = Open3.pipeline(["git", "-C", ROOT, "archive", revision, "bits/tungsten-llama", "scripts/bench/qwen4_bench.w"],
                            ["tar", "-xf", "-", "-C", src])
    raise "Cannot extract #{revision}" unless status.all?(&:success?)

    # BIT_HOME alone can resolve an installed copy of the model in both
    # drivers. Pin the import and verify the runtime kernel lookup path.
    driver = File.join(src, "bench.w")
    code = File.read(File.join(src, "scripts/bench/qwen4_bench.w"))
    import = "use ./bits/tungsten-llama/lib/models/qwen4/model"
    raise "Missing Qwen 4 driver import" unless code.sub!(%r{^use tungsten-llama/models/qwen4/model$}, import)
    File.write(driver, code)
    binary = File.join(pack, name)
    system({ "BIT_HOME" => File.join(src, "bits") }, File.join(ROOT, "bin/tungsten"),
           "-o", binary, "--release", driver, chdir: ROOT, exception: true)
    model_dir = File.join(src, "bits/tungsten-llama/lib/models/qwen4")
    raise "Wrong kernel directory for #{name}" unless File.binread(binary).include?(model_dir.b)
  end
  files = Dir.glob("**/*", base: pack).map { |path| File.join(pack, path) }.select { |path| File.file?(path) }
  files.concat([__FILE__, EVIDENCE, "#{__dir__}/qwen4_power.rb", "#{__dir__}/qwen4_compare.rb"])
  File.open(File.join(pack, "checksums"), "w") do |out|
    files.each { |path| out.puts "#{Digest::SHA256.file(path)}  #{File.expand_path(path)}" }
  end
end

def read_order(dir, order)
  log = File.read(File.join(dir, "activity.txt"))
  unless log.end_with?(" Complete\n") && log.scan(/ Starting (\w+)$/).flatten == order
    raise "Incomplete or unexpected run order in #{dir}"
  end
  raise "Different prompts in #{dir}" unless File.read(File.join(dir, "prompts.json")) == JSON.generate(SCENARIOS)

  order.to_h { |name| [name, JSON.parse(File.read(File.join(dir, "#{name}.json")))] }
end

def summarize(runs, reference, archived:)
  counts = nil
  runs.to_h do |name, rows|
    raise "Unexpected row count" unless rows.size == SCENARIOS.size
    counts ||= rows.map { |r| r.fetch("prompt_tokens") }
    raise "Prompt counts differ" unless rows.map { |r| r.fetch("prompt_tokens") } == counts
    rows.each_with_index do |r, i|
      raise "Invalid timing" unless r.fetch("first_ms") >= 0 && r.fetch("decode_ms").positive?
      if name == "ollama"
        raise "Wrong output length" unless r.fetch("eval_count") == SCENARIOS[i].fetch(:limit)
      elsif !archived && r.fetch("ids") != reference[i]
        raise "#{name} request #{i} differs from reference"
      end
    end
    timed = rows.values_at(*PowerComparison::TIMED)
    rate = median(timed.map { |r| 127_000.0 / r.fetch("decode_ms") })
    first = median(timed.map { |r| r.fetch("first_ms") })
    total = median(timed.map { |r| (r.fetch("first_ms") + r.fetch("decode_ms")) / 1000.0 })
    line = format("%-15s %6.2f tok/s  %5.1f ms first  %.3f s total", name, rate, first, total)
    unless name == "ollama"
      line << "  #{timed.sum { |r| r.fetch('accepted') }}/#{timed.sum { |r| r.fetch('proposed') }} accepted"
    end
    puts line
    [name, rate]
  end
end

if $PROGRAM_NAME == __FILE__
  data = JSON.parse(File.read(EVIDENCE))
  raise "Benchmark prompts changed" unless Digest::SHA256.hexdigest(JSON.generate(SCENARIOS)) == data.fetch("scenarios_sha256")
  reference = data.fetch("reference_ids")
  raise "Wrong reference lengths" unless reference.map(&:size) == SCENARIOS.map { |r| r.fetch(:limit) }
  raise "Reference IDs changed" unless Digest::SHA256.hexdigest(reference.flatten.pack("V*")) == PowerComparison::REFERENCE_SHA256

  if ARGV.length == 2 && ARGV.first == "--prepare"
    prepare(File.expand_path(ARGV.last), reference)
    exit
  end
  abort "usage: qwen4_packed.rb [--prepare PACK | NORMAL REVERSE]" unless [0, 2].include?(ARGV.size)
  %w[normal reverse].each_with_index do |key, i|
    order = PowerComparison::PACKED_MODES.keys
    order.reverse! if i == 1
    runs = ARGV.empty? ? data.fetch(key) : read_order(ARGV[i], order)
    raise "Wrong #{key} order" unless runs.keys == order
    puts key
    rates = summarize(runs, reference, archived: ARGV.empty?)
    %w[previous_short ollama].each do |base|
      puts format("  packed vs %s  %+.2f%%", base, 100 * (rates.fetch("short") / rates.fetch(base) - 1))
    end
  end
end

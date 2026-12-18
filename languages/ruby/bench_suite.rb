# Run under CRuby. See BENCHMARKS.md for the full comparison and environment.
require "fileutils"
require "json"
require "open3"
require "shellwords"

COMMON = %w[calls fib sum histogram append transform forward affine squares masks stride locals
            caller append_value index sizes parse decimal fields trees mandelbrot factorial rescue words orders sort]
EXTRA = %w[backtrace regexp json]

def capture(*args)
  out, err, status = Open3.capture3(*args)
  abort "#{args.first} failed (#{status})\n#{err}\n#{out.lines.last}" unless status.success?
  [out, err]
end

def collect(dir, commands)
  runs = Integer(ENV.fetch("RUNS", "3"))
  samples = Integer(ENV.fetch("SAMPLES", "21"))
  warmup = Integer(ENV.fetch("WARMUP", "100"))
  starts = Integer(ENV.fetch("STARTS", "5"))
  abort "Invalid counts" if [runs, samples, starts].min < 1 || warmup < 0
  abort "Supply a new output directory and label=command arguments" if commands.empty? || File.exist?(dir)
  FileUtils.mkdir_p(dir)
  program = File.join(dir, "bench_runtime.rb")
  FileUtils.cp(File.join(__dir__, "bench_runtime.rb"), program)
  %w[RUBY_YJIT_ENABLE RUBY_ZJIT_ENABLE RUBYOPT BUNDLE_GEMFILE GEM_HOME GEM_PATH BUNDLE_PATH JRUBY_OPTS
     TRUFFLERUBYOPT JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS].each { |k| ENV.delete(k) }
  engines = {}
  commands.each do |arg|
    label, command = arg.split("=", 2)
    abort "Invalid or duplicate engine #{arg}" unless label.match?(/\A[\w-]+\z/) && !engines.key?(label) && command
    args = Shellwords.split(command)
    abort "Empty command for #{label}" if args.empty?
    version = capture(*args, "--version").join.strip
    warn "#{label} #{version}"
    groups = {common: COMMON}
    groups[:extra] = EXTRA unless version.start_with?("mruby ")
    engines[label] = {args: args, version: version, groups: groups}
  end
  rng = Random.new(42)
  order = Array.new(runs) do |i|
    case i
    when 0 then engines.keys
    when 1 then engines.keys.reverse
    else engines.keys.shuffle(random: rng)
    end
  end
  darwin = RUBY_PLATFORM.include?("darwin")
  config = {engines: engines, order: order, warmup: warmup, samples: samples, starts: starts, platform: RUBY_PLATFORM}
  File.write("#{dir}/config.json", JSON.pretty_generate(config) + "\n")
  # Measure spawn through exit independently of the resource monitor.
  File.open("#{dir}/startup.tsv", "w") do |file|
    starts.times do |i|
      engines.keys.shuffle(random: rng).each do |label|
        args = engines.fetch(label)[:args]
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
        out, err = capture(*args, "-e", "puts 42")
        ns = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - start
        abort "#{label} startup failed: #{out} #{err}" unless out.strip == "42"
        file.puts [label, i + 1, ns].join("\t")
      end
      file.flush
      warn "startup #{i + 1}/#{starts}"
    end
  end
  order.each_with_index do |labels, i|
    labels.each do |label|
      engine = engines.fetch(label)
      engine[:groups].each do |group, names|
        warn "#{Time.now} pass #{i + 1}/#{runs} #{label} #{group}"
        path = "#{dir}/#{i + 1}-#{label}-#{group}"
        # Keep warmup samples for examining JIT ramp-up. Exclude them in the report.
        out, err = capture("/usr/bin/time", darwin ? "-l" : "-v", *engine[:args], program,
                           (samples + warmup).to_s, "0", *names)
        File.write("#{path}.time", err)
        File.write("#{path}.tsv", out)
        abort "Incomplete #{path}" unless out.lines.size == names.size * (samples + warmup)
      end
    end
  end
end

def median(values)
  sorted = values.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

# Each engine runs once per pass. Compare the timings collected in the
# same pass before taking a median, so a faster or slower pass carries
# the same weight as the others.
def write_paired_ratios(dir, times, reference)
  engines = times.values.first.keys - [reference]
  File.open(File.join(dir, "paired.tsv"), "w") do |file|
    file.puts ["workload", *engines.map { |key| "#{key}_over_#{reference}" }].join("\t")
    times.each do |job, timings|
      base = timings.fetch(reference)
      ratios = engines.map do |key|
        values = timings.fetch(key)
        abort "Unpaired results for #{job}, #{key}" unless values.size == base.size
        median(values.zip(base).map { |a, b| a.fdiv(b) })
      end
      file.puts [Array(job).join("-"), *ratios].join("\t")
    end
  end
end

def peak_mib(path)
  text = File.read(path)
  bytes = text[/(\d+)\s+maximum resident set size/, 1].to_i
  bytes = text[/Maximum resident set size \(kbytes\):\s+(\d+)/, 1].to_i * 1024 if bytes.zero?
  abort "Missing peak RSS in #{path}" unless bytes.positive?
  bytes / 1048576.0
end

def read_samples(path, names, config, answers)
  rows = File.readlines(path, chomp: true).map { |line| line.split("\t", -1) }.group_by(&:first)
  abort "Unexpected workloads in #{path}" unless rows.keys.sort == names.sort
  rows.to_h do |name, group|
    abort "Wrong sample count for #{name} in #{path}" unless group.size == config["warmup"] + config["samples"]
    times = group.map do |row|
      answers[name] ||= row[1]
      abort "Invalid result for #{name} in #{path}" unless row.size == 3 && row[1] == answers[name]
      ns = Integer(row[2], 10)
      abort "Invalid duration in #{path}" unless ns.positive?
      ns
    end
    [name, median(times.drop(config["warmup"]))]
  end
end

def read_results(dir)
  config = JSON.parse(File.read("#{dir}/config.json"))
  startups = File.readlines("#{dir}/startup.tsv").map(&:split).group_by(&:first)
  answers = {}
  config.fetch("engines").to_h do |label, engine|
    starts = startups.fetch(label).each_with_index.map do |row, i|
      abort "Invalid startup for #{label}" unless row.size == 3 && Integer(row[1]) == i + 1 && Integer(row[2]) > 0
      Integer(row[2]) / 1e6
    end
    abort "Incomplete startups for #{label}" unless starts.size == config.fetch("starts")
    times = Hash.new { |h, k| h[k] = [] }
    rss = []
    config.fetch("order").each_index do |i|
      engine.fetch("groups").each do |group, names|
        path = "#{dir}/#{i + 1}-#{label}-#{group}"
        rss << peak_mib("#{path}.time") if group == "common"
        read_samples("#{path}.tsv", names, config, answers).each { |name, ns| times[name] << ns }
      end
    end
    [label, {startup: starts, rss: rss, times: times}]
  end
end

def relative_time(baseline, engine, names)
  Math.exp(names.sum { |key| Math.log(baseline.fetch(key) / engine.fetch(key)) } / names.size)
end

def report(results)
  medians = results.transform_values { |data| data[:times].transform_values { |values| median(values) } }
  first = medians.keys.first
  puts ["engine", "startup_ms", "peak_MiB", "#{first}_over_engine", *(COMMON + EXTRA).map { |k| "#{k}_us" }].join("\t")
  results.each do |label, data|
    times = medians.fetch(label)
    ratio = relative_time(medians.fetch(first), times, COMMON)
    row = [median(data[:startup]), median(data[:rss]), ratio].map { |n| format("%.3f", n) }
    durations = (COMMON + EXTRA).map { |k| times.key?(k) ? format("%.4f", times[k] / 1000) : "NA" }
    puts [label, *row, *durations].join("\t")
  end
end

if $PROGRAM_NAME == __FILE__
  replay = ARGV.first == "--report"
  ARGV.shift if replay
  dir = ARGV.shift or abort "Usage: ruby bench_suite.rb DIR label=command ... | --report DIR"
  collect(dir, ARGV) unless replay
  report(read_results(dir))
end

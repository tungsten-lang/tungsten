# Run under CRuby after bench_wire.rb. Measure calls from a Ruby while
# loop, including dispatch and accumulation. Warm both levels by default.
# "boundary" returns a pair after the native loop. "prefix" also does
# setup in bytecode. "fallback" has a conditional exit before the loop.
# "paths" alternates two loops. "exits" alternates return and fallthrough.
# "breaks" consumes a loop value, "locals" carries two Ruby values out of
# the loop and "combined" uses the saved object as the break value.
# "original" reproduces the earlier single warmup batch for external Rubies.
require_relative "bench_suite"

BATCH = 4096
WARM_BATCH = 32
WARM_ROUNDS = 100
VALUE_CASES = %w[breaks locals combined].freeze
SCENARIOS = (%w[warm boundary prefix fallback paths exits original] + VALUE_CASES).freeze
FACTOR = <<~RUBY
  class Factor
    def initialize
      @factor = 2
    end
    def apply(i)
      i * @factor + 1
    end
  end
  x = Factor.new
RUBY

# Setup, iteration count, initial value, loop body, expected batch sum.
JOBS = {
  "zero"     => ["x = 1", 0, "x", "s += i", "count"],
  "integer"  => ["x = 1", 4, "x", "s += i", "count * 7"],
  "longer"   => ["x = 1", 32, "x", "s += i", "count * 497"],
  "float"    => ["x = 1.0", 4, "x", "s += 0.25", "count + 1.0"],
  "array"    => ["x = [1, 2, 3, 4]", 4, "0", "s += x[i]", "count * 10"],
  "receiver" => [FACTOR, 4, "0", "s += x.apply(i)", "count * 16"],
  "hash"     => ["x = {}\n1024.times { |k| x[k] = 0 }", 4, "0",
                 "v = x[i] + 1; x[i] = v; s += v", "2 * count * (2 * first + count + 1)"]
}.freeze

def program(name, scenario)
  setup, n, seed, body, expected = JOBS.fetch(name)
  # Feed the previous Float directly to work. Otherwise dynamic Float#+
  # in the bytecode caller dominates the boundary we want to measure.
  initial, update = name == "float" ? ["x", "total = work(total, #{n})"] : ["0", "total += work(x, #{n})"]
  verify = '1024.times { |k| raise "state" unless x[k] == (k < 4 ? first : 0) }' if name == "hash"
  pair = !%w[warm original].include?(scenario)
  valued = %w[breaks combined].include?(scenario)
  locals = %w[locals combined].include?(scenario)
  alternate = valued || %w[paths exits].include?(scenario)
  prefix = case scenario
           when "prefix" then "count = [count][0]"
           when "fallback" then "return [0, 0] if count < 0"
           when "exits", "breaks", "combined" then "stop = route ? count : -1"
           end
  if scenario == "paths"
    prefix = <<~RUBY
      if route
        last = count - 1
        i = 0
        total = #{initial}
        while i <= last
          #{update}
          i += 1
        end
        return [total, i]
      end
    RUBY
  end
  result = ["total", "i"]
  answer = [expected, "count"]
  if locals
    update += "\n    first_iteration = i == 0\n    saved = x if first_iteration"
    result.push("first_iteration", "saved.equal?(x)")
    answer.push("false", "true")
  end
  if valued
    result << (locals ? "value.equal?(route ? x : nil)" : "value")
    answer << (locals ? "true" : "(route ? #{expected} : nil)")
  end
  result = pair ? "[#{result.join(', ')}]" : "total"
  answer = pair ? "[#{answer.join(', ')}]" : expected
  exit_test = case scenario
              when "exits" then "return [total, i] if i == stop"
              when "breaks" then "break total if i == stop"
              when "combined" then "break saved if i == stop"
              end
  <<~GUEST
    def work(x, n)
      i = 0
      s = #{seed}
      while i < n
        #{body}
        i += 1
      end
      s
    end

    def drive(x, count#{", route" if alternate})
      #{prefix}
      i = 0
      total = #{initial}
      #{"value = " if valued}while i < count
        #{update}
        i += 1
        #{exit_test}
      end
      #{result}
    end

    #{setup}
    rounds, warmup, batch, samples = ARGV.map { |v| Integer(v) }
    first = 0
    count = warmup
    rounds.times do |round|
      #{"route = round.even?" if alternate}
      raise "warmup" unless drive(x, count#{", route" if alternate}) == #{answer}
      first += count
    end
    count = batch
    samples.times do |sample|
      #{"route = sample.even?" if alternate}
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond)
      sum = drive(x, count#{", route" if alternate})
      elapsed = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond) - start
      raise "checksum" unless sum == #{answer}
      #{"sum = sum.first" if pair}
      puts [sample, sum, elapsed].join("\\t")
      first += count
    end
    #{verify}
  GUEST
end

dir, main, scenario = ARGV
scenario ||= "warm"
unless main && !File.exist?(dir) && SCENARIOS.include?(scenario)
  abort "Usage: ruby bench_wire_entry.rb NEW_DIR WIRE_RESULTS_DIR [#{SCENARIOS.join('|')}]"
end
config = JSON.parse(File.read(File.join(main, "config.json")))
commands = config.fetch("commands")
samples = config.fetch("samples") + 3
FileUtils.mkdir_p(dir)
warmups = config.fetch("warmups").transform_values do |n|
  scenario == "original" ? [n.zero? ? 0 : 1, n] : [WARM_ROUNDS, WARM_BATCH]
end
settings = {scenario: scenario, batch: BATCH, warmups: warmups}
File.write("#{dir}/settings.json", JSON.pretty_generate(settings) + "\n")
JOBS.each_key { |name| File.write("#{dir}/#{name}.rb", program(name, scenario)) }
times = JOBS.transform_values { commands.transform_values { [] } }
env = {"RUBY_YJIT_ENABLE"=>nil, "RUBY_ZJIT_ENABLE"=>nil, "RUBYOPT"=>nil, "TUNGSTEN_RUBY_MAX_STEPS"=>nil}
env["TUNGSTEN_RUBY_WIRE_THRESHOLD"] = nil
config.fetch("runs").times do |pass|
  JOBS.keys.rotate(pass).each do |name|
    order = commands.keys.rotate(pass + JOBS.keys.index(name))
    order.reverse! if pass.odd?
    order.each do |key|
      mode = config.fetch("modes").fetch(key)
      rounds, warmup = warmups.fetch(key)
      out, log = capture(env.merge("TUNGSTEN_RUBY_WIRE"=>mode), *commands.fetch(key),
                         "#{dir}/#{name}.rb", rounds.to_s, warmup.to_s, BATCH.to_s, samples.to_s)
      file = "#{dir}/#{pass + 1}-#{name}-#{key}"
      File.write("#{file}.tsv", out)
      File.write("#{file}.log", log) unless log.empty?
      if mode == "stats"
        partial = !%w[warm original].include?(scenario)
        regions = partial ? (scenario == "paths" ? 2 : 1) : 0
        # Once the driver compiles, its inlined work subsumes all inner
        # calls. A zero-trip helper never compiles on its own in adaptive mode.
        batch = rounds.zero? ? BATCH : warmup
        hot_calls, small_calls = 16, 63
        delay = batch == 32 ? hot_calls : 2
        trips = JOBS.fetch(name)[1]
        helper = trips.zero? ? 0 : 1
        inner_delay = trips == 32 ? hot_calls : small_calls
        returns = rounds + samples - delay
        calls = helper * (delay * batch - inner_delay) + returns
        drivers = [regions, 1].max
        expected = "compiled=#{drivers + helper} calls=#{calls} misses=0 rejected=0 "
        sites = name == "receiver" ? 2 * drivers + 1 : drivers
        abort "#{file}: #{log}" unless log.match?(/\binlined=#{sites}\b/)
        abort "#{file}: #{log}" unless log.match?(/\bregions=#{regions}\b/)
        returns = 0 unless partial
        exits = scenario == "exits" ? (returns + 1) / 2 : 0
        abort "#{file}: #{log}" unless log.match?(/\bregion_calls=#{returns} early_exits=#{exits}\b/)
        if key == "wire"
          loops = %w[breaks combined].include?(scenario) ? 1 : 0
          breaks = loops * ((returns + 1) / 2)
          boxed = %w[locals combined].include?(scenario) ? 2 : 0
          abort "#{file}: #{log}" unless log.include?("value_loops=#{loops} break_exits=#{breaks} boxed_locals=#{boxed}")
        end
        abort "#{file}: #{log}" unless log.include?(expected)
      end
      values = out.lines.map { |line| Integer(line.split("\t").last) }
      abort "Bad timing in #{file}" unless values.size == samples && values.all?(&:positive?)
      times[name][key] << median(values.drop(3)) / BATCH
    end
  end
  warn "pass #{pass + 1}/#{config.fetch('runs')}"
end

write_paired_ratios(dir, times, "wire")
puts ["workload", *commands.keys.map { |k| "#{k}_ns" }].join("\t")
times.each do |name, by_engine|
  puts [name, *by_engine.values.map { |v| median(v) }].join("\t")
end

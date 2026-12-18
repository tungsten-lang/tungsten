# Cold batches, including warmup and all compilation. One fresh process
# per batch. Report the median of the entire batch, in CPU microseconds.
require_relative "bench_suite"

dir, runner, previous, *extra = ARGV
abort "Usage: ruby bench_wire_warmup.rb NEW_DIR RUNNER PREVIOUS [label=command ...]" unless previous && !File.exist?(dir)
runs = Integer(ENV.fetch("RUNS", "7"))
abort "RUNS must be positive" unless runs.positive?
Dir.mkdir(dir)
program = File.join(dir, "cold.rb")
File.write(program, <<~'GUEST')
  def sum(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end

  n, rounds = ARGV.map(&:to_i)
  total = 0
  start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond)
  rounds.times { total += sum(n) }
  elapsed = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond) - start
  puts [n, rounds, total, elapsed].join("\t")
GUEST

# Trips, calls, native returns and late deferrals. Both releases use the
# same remaining-work estimate.
jobs = [[0, 40, 0, 0], [4, 6, 0, 0], [32, 6, 0, 0], [32, 10, 0, 0],
        [4, 40, 0, 0], [32, 18, 0, 2], [4, 72, 0, 9], [32, 64, 0, 48],
        [32, 512, 496, 0], [4, 512, 449, 0], [50_000, 6, 4, 0]]
modes = {"vm"=>[[runner], "0", nil], "previous"=>[[previous], "stats", nil],
         "fixed"=>[[runner], "stats", "3"], "adaptive"=>[[runner], "stats", nil]}
extra.each do |arg|
  key, command = arg.split("=", 2)
  abort "Bad engine #{arg}" if !command || !key.match?(/\A[\w-]+\z/) || modes.key?(key)
  modes[key] = [Shellwords.split(command), nil, nil]
end
env = {"RUBY_YJIT_ENABLE"=>nil, "RUBY_ZJIT_ENABLE"=>nil, "RUBYOPT"=>nil, "TUNGSTEN_RUBY_MAX_STEPS"=>nil,
       "TUNGSTEN_RUBY_WIRE"=>nil, "TUNGSTEN_RUBY_WIRE_THRESHOLD"=>nil}
versions = modes.transform_values { |command,| capture(env, *command, "--version").join.strip }
File.write("#{dir}/config.json", JSON.pretty_generate(runs: runs, jobs: jobs, modes: modes, versions: versions) + "\n")
times = jobs.to_h { |job| [job, modes.transform_values { [] }] }
runs.times do |pass|
  jobs.rotate(pass).each_with_index do |job, i|
    n, rounds, expected, late = job
    order = modes.keys.rotate(pass + i)
    order.reverse! if pass.odd?
    order.each do |key|
      command, mode, threshold = modes.fetch(key)
      settings = env.merge("TUNGSTEN_RUBY_WIRE"=>mode, "TUNGSTEN_RUBY_WIRE_THRESHOLD"=>threshold)
      out, log = capture(settings, *command, program, n.to_s, rounds.to_s)
      file = "#{dir}/#{pass + 1}-#{n}-#{rounds}-#{key}"
      File.write("#{file}.tsv", out)
      File.write("#{file}.log", log) unless log.empty?
      trips, count, result, ns = out.split.map { |value| Integer(value) }
      abort "Invalid result #{file}" unless trips == n && count == rounds &&
        result == rounds * n * (n - 1) / 2 && ns.positive?
      if mode == "stats"
        calls = key == "fixed" ? rounds - 2 : expected
        path = "compiled=#{calls.zero? ? 0 : 1} calls=#{calls} misses=0 rejected=0 "
        abort "Unexpected path #{file}: #{log}" unless log.include?(path)
        deferred = key == "fixed" ? 0 : late
        abort "Unexpected deferrals #{file}: #{log}" unless log.match?(/\blate=#{deferred}\b/)
      end
      times[job][key] << ns
    end
  end
end

write_paired_ratios(dir, times, "adaptive")
puts ["trips", "rounds", "native_returns", "late", *modes.keys.map { |key| "#{key}_us" }].join("\t")
times.each do |job, timings|
  puts [*job, *timings.values.map { |v| median(v) / 1000 }].join("\t")
end

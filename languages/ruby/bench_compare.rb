# Run on CRuby. Every engine executes the same portable guest program.
# ruby languages/ruby/bench_compare.rb 'Tungsten=build/tungsten-ruby' 'YJIT=ruby --yjit'
require "open3"
require "shellwords"

program = File.expand_path("bench_runtime.rb", __dir__)
samples = Integer(ENV.fetch("SAMPLES", "21"))
warmup = Integer(ENV.fetch("WARMUP", "100"))
runs = Integer(ENV.fetch("RUNS", "3"))
abort "Use positive sample and run counts, and a nonnegative warmup" if samples < 1 || runs < 1 || warmup < 0
abort "Supply one or more 'label=command' arguments" if ARGV.empty?

commands = {}
ARGV.each do |arg|
  label, command = arg.split("=", 2)
  abort "Expected label=command" if label.to_s.empty? || command.to_s.strip.empty?
  abort "Duplicate label #{label}" if commands.key?(label)

  commands[label] = Shellwords.split(command)
end

def median(times)
  sorted = times.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

results = commands.transform_values { Hash.new { |h, k| h[k] = [] } }
reference = nil
random = Random.new(42)
runs.times do |pass|
  # Reverse the first pass, then vary engine order deterministically.
  order = commands.keys
  order.reverse! if pass == 1
  order.shuffle!(random: random) if pass > 1
  order.each do |label|
    command = commands.fetch(label)
    warn "#{label} (#{pass + 1}/#{runs})"
    output, errors, status = Open3.capture3(*command, program, samples.to_s, warmup.to_s)
    warn errors unless errors.empty?
    abort "#{label} failed (#{status})" unless status.success?

    groups = output.lines.map { |line| line.chomp.split("\t") }.group_by(&:first)
    abort "#{label} produced no samples" if groups.empty?
    answers = groups.transform_values do |rows|
      abort "#{label} produced invalid samples" unless rows.size == samples && rows.all? { |row| row.size == 3 }
      rows.map { |row| Integer(row[1]) }.uniq
    end
    reference ||= answers
    abort "#{label} returned different answers" unless answers == reference

    groups.each do |name, rows|
      times = rows.map { |row| Integer(row[2]) }
      abort "#{label} produced invalid timings" unless times.all?(&:positive?)
      results[label][name] << median(times)
    end
  end
end

puts (["Engine (ms)"] + reference.keys).join("\t")
results.each do |label, workloads|
  times = reference.keys.map { |key| format("%.3f", median(workloads.fetch(key)) / 1_000_000) }
  puts ([label] + times).join("\t")
end

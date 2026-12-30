# frozen_string_literal: true

require "csv"
require "open3"

# Run every release in each round so drift between separate paired runs
# cannot change the relative ranking. Each elapsed time comes from a new
# process, whose timer starts inside the driver.
versions = ARGV.size == 3 ? %w[earlier start final] : %w[start final]
abort "pass a directory for each build in order, #{versions.join(', ')}" unless ARGV.size == versions.size
programs = {}
versions.zip(ARGV).each do |name, dir|
  programs["#{name}_cinder"] = File.join(dir, "w")
  programs["#{name}_clang"] = File.join(dir, "llvm")
end
programs["blood"] = File.join(ARGV.last, "b")

steps = 500_000
expected = (1 << 4096) + steps
puts CSV.generate_line(["round", "order", "iterations", *programs.keys, "checksum"])
rounds = Integer(ENV.fetch("RUNS", versions.size == 3 ? 700 : 200))
random = Random.new(42_304)
order = programs.keys
rounds.times do |round|
  order = order.shuffle(random: random) if (round % order.size).zero?
  order = order.rotate
  elapsed = order.to_h do |key|
    text, status = Open3.capture2(programs.fetch(key), "increment", steps.to_s, "131", "a")
    ns, answer = text.split.map { |x| Integer(x) }
    raise "#{key} failed in round #{round + 1}" unless status.success? && ns.positive? && answer == expected

    [key, ns]
  end
  puts CSV.generate_line([round + 1, order.join("/"), steps, *elapsed.values_at(*programs.keys), expected % 1_000_000_007])
end

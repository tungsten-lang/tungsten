# frozen_string_literal: true

# Run the cold increment in fresh processes, controlling argv[0] in
# every pair. Rotate the execution order at each launch position.
require "csv"
require "open3"

previous, current = ARGV
abort "supply the previous and current release directories" unless current
programs = { "start_cinder" => File.join(previous, "w"), "start_clang" => File.join(previous, "llvm"),
             "final_cinder" => File.join(current, "w"), "final_clang" => File.join(current, "llvm"),
             "blood" => File.join(current, "b") }
steps = 500_000
expected = (1 << 4096) + steps
puts CSV.generate_line(["round", "bytes", "order", "iterations", *programs.keys, "checksum"])
rng = Random.new(7109)
round = 0
(4...1024).step(16).to_a.shuffle(random: rng).each do |length|
  name = "a" * length
  order = programs.keys.shuffle(random: rng)
  programs.size.times do
    round += 1
    order = order.rotate
    elapsed = order.to_h do |key|
      text, status = Open3.capture2([programs.fetch(key), name], "increment", steps.to_s, "131", "a")
      ns, answer = text.split.map { |x| Integer(x) }
      raise "#{key} failed in round #{round}" unless status.success? && ns.positive? && answer == expected

      [key, ns]
    end
    puts CSV.generate_line([round, length, order.join("/"), steps, *elapsed.values_at(*programs.keys),
                            expected % 1_000_000_007])
  end
end

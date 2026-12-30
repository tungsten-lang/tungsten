# frozen_string_literal: true

# Use the unmodified render loop. Check the observed width and first
# byte against Ruby for short inputs, powers of ten, and longer widths.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
programs = { "w" => "#{root}/w", "llvm" => "#{root}/llvm", "b" => "#{root}/b", "old" => "#{ENV.fetch('BASELINE')}/w" }
orders = [programs.keys, programs.keys.reverse, %w[b w old llvm]].flat_map { |a| 4.times.map { |i| a.rotate(i) } }
count = 800_000
starts = [131, 9_600_000, 99_600_000, 1_234_567_890, 99_999_999_600_000, 1_234_567_890_123_456_789]
expected = starts.to_h do |seed|
  checksum = (seed...(seed + count)).sum do |x|
    text = x.to_s
    text.bytesize + text.getbyte(0)
  end
  [seed, checksum]
end
rng = Random.new(107)
puts "case,round,order,iterations,w_ns,llvm_ns,b_ns,checksum,old_ns"
[programs.keys, *orders].each_with_index do |order, round|
  starts.shuffle(random: rng).each do |seed|
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), "render", count.to_s, seed.to_s, "a")
      ns, checksum = out.split.map(&:to_i)
      raise "#{name} from #{seed} got #{out}" unless status.success? && ns.positive? && checksum == expected.fetch(seed)

      [name, ns]
    end
    next if round.zero?

    puts ["from#{seed}", round, order.join("/"), count, *times.values_at("w", "llvm", "b"), expected[seed], times["old"]].join(",")
  end
end

# frozen_string_literal: true

# Each directory has w and a resident/clang/measure executable or symlink.
require "open3"
require "csv"

abort "Supply armfront, armspill and current release directories" unless ARGV.size == 3
programs = %w[armfront armspill current].zip(ARGV).to_h
rng = Random.new(7194)
random = Random.new(107 + 1024)
xs = Array.new(4) { (3 << 1022) | random.rand(1 << 1022) }
y = (2 << 1022) | random.rand(1 << 1022) | 1
count = 1_200_000
sum = xs.sum { |x| (x + y) & 0xffffff } * (count / 4)
tests = [
  ["add-1024", "w", count, ["add", count, y, *xs], sum],
  ["increment-zero", "w", 1, %w[increment 0 131 a], 1 << 4096],
  ["increment", "w", 1, %w[increment 500000 131 a], (1 << 4096) + 500_000],
  ["resident-64-clang", "resident/clang/measure", 50_000, [64, 50_000], 3_200_000]
]
puts CSV.generate_line(%w[case round iterations order argv_bytes] + programs.keys + ["checksum"])
# Cold-only sweep covers all six orders at every launch name length.
# Use a fresh process and check the complete 4,097-bit answer each time.
cold = ENV["COLD"] == "1"
lengths = cold ? Array.new(3) { (4...1024).step(16).to_a.shuffle(random: rng) }.flatten : Array.new(20)
tests = tests.select { |row| row.first.start_with?("increment") } if cold
lengths.each_with_index do |length, i|
  programs.keys.permutation.to_a.shuffle(random: rng).each_with_index do |order, j|
    tests.shuffle(random: rng).each do |label, path, n, args, expected|
      name = "a" * (length || 4 + 16 * rng.rand(64))
      times = order.to_h do |key|
        exe = File.join(programs.fetch(key), path)
        out, ok = Open3.capture2([exe, name], *args.map(&:to_s))
        elapsed, result = out.split.map { |v| Integer(v) }
        raise "#{label} #{key}" unless ok.success? && elapsed.positive? && result == expected

        [key, elapsed]
      end
      puts CSV.generate_line([label, i * 6 + j + 1, n, order.join("/"), name.size, *times.values_at(*programs.keys),
                              expected % 1_000_000_007])
    end
  end
end

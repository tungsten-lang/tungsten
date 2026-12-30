# frozen_string_literal: true

# Pass paths to the release drivers. The last two path components
# identify each variant in the report, e.g. new/llvm and unaligned/llvm.
require "open3"

def workload(op, bits)
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  b = (2 << (bits - 2)) | rng.rand(1 << (bits - 2)) | 1
  results = xs.map do |x|
    case op
    when "mul" then x * b
    when "square" then x * x
    when "xor" then x ^ b
    when "add" then x + b
    when "parse" then x
    else raise op
    end
  end
  n = if bits > 5000
        300_000
      elsif op == "parse"
        400_000
      else
        1_200_000
      end
  [op, n, [b, *xs].map(&:to_s), results]
end

cases = %w[square-128 square-256 mul-128 mul-256 add-256 xor-256 xor-1024 xor-4096 xor-16384 parse-256]
jobs = cases.to_h do |key|
  op, bits = key.split("-")
  [key, workload(op, Integer(bits))]
end

variants = ARGV.to_h { |exe| [exe.split("/").last(2).join("/"), exe] }
abort "supply at least two distinct variant paths" unless variants.size >= 2 && variants.size == ARGV.size

rng = Random.new(4952)
puts "case,round,variant,order,iterations,elapsed_ns,checksum"
(0..Integer(ENV.fetch("TRIALS", 13))).each do |round|
  jobs.to_a.shuffle(random: rng).each do |key, (op, n, args, results)|
    variants.to_a.shuffle(random: rng).each_with_index do |(variant, exe), order|
      if round.zero?
        out, status = Open3.capture2(exe, op, "4", *args)
        raise "#{exe} #{key}" unless status.success? && out.lines.first(4).map(&:to_i) == results
      end
      out, status = Open3.capture2(exe, op, n.to_s, *args)
      ns, checksum = out.split.map(&:to_i)
      expected = results.sum { |x| x & 0xffffff } * (n / 4)
      raise "#{exe} #{key} checksum" unless status.success? && ns.positive? && checksum == expected
      next if round.zero?

      puts [key, round, variant, order, n, ns, checksum].join(",")
    end
  end
end

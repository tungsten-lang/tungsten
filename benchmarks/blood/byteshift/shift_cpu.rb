# frozen_string_literal: true

require "open3"

previous, current = ARGV
abort "pass the previous and current release directories" unless current

# Reuse the full-width operands from run.rb. Time the single-threaded
# child, including startup, independently of its own elapsed timer.
bits = 1024
rng = Random.new(107 + bits)
xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
divisor = (2 << (bits - 2)) | rng.rand(1 << (bits - 2)) | 1
args = [divisor, *xs].map(&:to_s)
loops = 2_000_000
want = xs.map { |x| x << 13 }
expected = want.sum { |x| x & 0xffffff } * (loops / 4)
programs = { "w" => [current, "w"], "llvm" => [current, "llvm"],
             "old" => [previous, "w"], "old_llvm" => [previous, "llvm"] }
puts "case,round,order,iterations,w_user_ns,llvm_user_ns,old_user_ns,old_llvm_user_ns,w_ns,llvm_ns,old_ns,old_llvm_ns,checksum"
$stdout.sync = true
(0..Integer(ENV.fetch("RUNS", 40))).each do |round|
  order = programs.keys.rotate(round)
  order.reverse! if (round / 4).odd?
  times = order.to_h do |name|
    exe = File.join(*programs.fetch(name))
    start = Process.times.cutime
    text, status = Open3.capture2(exe, "shl", round.zero? ? "4" : loops.to_s, *args)
    user = ((Process.times.cutime - start) * 1e9).round
    lines = text.lines
    ns, checksum = lines.pop.split.map(&:to_i)
    raise "#{name} failed" unless status.success? && ns.positive?
    if round.zero?
      raise "wrong shift" unless lines.map(&:to_i) == want
    elsif expected != checksum || user <= 0
      raise "invalid measurement"
    end
    [name, [user, ns]]
  end
  next if round.zero?

  puts ["shl-1024-1024", round, order.join("/"), loops, *times.values_at(*programs.keys).transpose.flatten, expected].join(",")
end

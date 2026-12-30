# frozen_string_literal: true

# Same launch name and one of each program order per permutation block.
require "csv"
require "open3"

suite = ARGV.shift
programs = ARGV.to_h { |arg| arg.split("=", 2) }
names = programs.keys
abort "need two to five executables" unless (2..5).cover?(names.size)
rng = Random.new(4321)
orders = names.permutation.to_a
rounds = Integer(ENV.fetch("ROUNDS", "120"))
cases = []
tests = [["xor",256,256,1600000], ["rem",1024,63,480000], ["xor",1024,1024,1200000]]
tests += [["rem",1024,512,160000],["mul",1024,256,480000],["div",16384,16352,3000000],["xor",16384,16384,180000]] if suite == "wide"
tests.each do |op, bits, width, n|
  r = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | r.rand(1 << (bits - 2)) }
  y = (2 << (width - 2)) | r.rand(1 << (width - 2)) | 1
  method = { "div" => :/, "rem" => :%, "xor" => :^, "mul" => :* }.fetch(op)
  qs = xs.map { |x| x.public_send(method, y) }
  programs.each_value do |exe|
    out, ok = Open3.capture2([exe, "probe"], op, "4", y.to_s, *xs.map(&:to_s))
    raise exe unless ok.success? && out.lines(chomp: true).take(4) == qs.map(&:to_s)
  end
  cases << ["#{op}-#{bits}-#{width}", [op, n, y, *xs], n, qs.sum { |q| q & 0xffffff } * (n / 4)]
end

$stdout.sync = true
puts CSV.generate_line(%w[case round order iterations checksum] + names)
rounds.times do |i|
  orders.shuffle!(random: rng) if (i % orders.size).zero?
  order = orders.fetch(i % orders.size)
  cases.shuffle(random: rng).each do |label, args, n, check|
    times = order.to_h do |name|
      out, ok = Open3.capture2([programs.fetch(name), "probe"], *args.map(&:to_s))
      ns, sum = out.split.map { |v| Integer(v) }
      raise [name, label, out[0, 80]].inspect unless ok.success? && ns.positive? && sum == check
      [name, ns]
    end
    puts CSV.generate_line([label, i + 1, order.join("/"), n, check % 1_000_000_007, *times.values_at(*names)])
  end
end

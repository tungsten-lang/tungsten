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
case suite
when "div"
  [[1024, 512, 160_000], [16_384, 16_352, 3_000_000]].each do |bits, width, n|
    r = Random.new(107 + bits)
    xs = Array.new(4) { (3 << (bits - 2)) | r.rand(1 << (bits - 2)) }
    y = (2 << (width - 2)) | r.rand(1 << (width - 2)) | 1
    qs = xs.map { |x| x / y }
    programs.each_value do |exe|
      out, ok = Open3.capture2([exe, "probe"], "div", "4", y.to_s, *xs.map(&:to_s))
      raise exe unless ok.success? && out.lines(chomp: true).take(4) == qs.map(&:to_s)
    end
    cases << ["div-#{bits}-#{width}", ["div", n, y, *xs], n, qs.sum { |q| q & 0xffffff } * (n / 4)]
  end
when "parse"
  bits = 256
  n = 600_000
  r = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | r.rand(1 << (bits - 2)) }
  y = (2 << (bits - 2)) | r.rand(1 << (bits - 2)) | 1
  programs.each_value do |exe|
    out, ok = Open3.capture2([exe, "probe"], "parse", "4", y.to_s, *xs.map(&:to_s))
    raise exe unless ok.success? && out.lines(chomp: true).take(4) == xs.map(&:to_s)
  end
  cases << ["parse-256", ["parse", n, y, *xs], n, xs.sum { |x| x & 0xffffff } * (n / 4)]
  n = 800_000
  total = n.times.sum do |i|
    text = (i + 131).to_s
    text.size + text.getbyte(0)
  end
  cases << ["render", ["render", n, 131, "a"], n, total]
when "inc"
  [0, 500_000].each { |n| cases << ["inc-#{n}", ["increment", n, 131, "a"], 1, (1 << 4096) + n] }
when "byte", "short"
  counts = suite == "short" ? [400_000] : [400_000, 4_000_000]
  counts.each { |n| cases << ["append-#{n}", [1, n], n, n + 291] }
else
  abort "specify div, inc, parse, short or byte"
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

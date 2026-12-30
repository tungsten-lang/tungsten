# frozen_string_literal: true

# Time independently linked variants. Pad the measured function at entry,
# before the timer and outside the loop. Check the actual linked backedge.
require "open3"

def loop_body(exe, shift)
  line = File.readlines("#{exe}.map").find { |l| l.end_with?(" _w:measure\n") }
  addr, size = line.split.first(2).map(&:hex)
  text, status = Open3.capture2(ENV.fetch("LLVM_OBJDUMP", "llvm-objdump"), "-d",
                               "--start-address=#{addr}", "--stop-address=#{addr + size}", exe)
  raise "cannot read #{exe}" unless status.success?

  rows = text.scan(/^([0-9a-f]+): ([0-9a-f]{8})\s+([^\n]+)/)
  start = rows.index { |_, _, asm| asm.match?(/\bubfx\s+x\d+, x\d+, ##{shift}, #6\b/) }
  raise "no sparse key in #{exe}" unless start

  address = rows[start][0].hex
  tail = rows.index { |_, _, asm| asm.match?(/^b\.lt\s+0x#{address.to_s(16)}\b/) }
  raise "no backedge in #{exe}" unless tail && tail > start

  [address, rows[start..tail].map { |row| row[1] }]
end

def reference(n, seed, shift)
  values = Array.new(64, 83)
  [0, 7, 12, 23, 37, 45, 61].zip([17, 233, 47, 313, 7, 199, 139]) { |i, x| values[i] = x }
  x = seed
  n.times { x = (x * 1_664_525 + values[(x >> shift) & 63]) & 2_147_483_647 }
  x
end

shifts = [4, 15, 25]
count = Integer(ENV.fetch("TRANSITIONS", 4_000_000))
seeds = [91, 7429, 31_337, 818_281]
runs = Integer(ENV.fetch("SAMPLES", 16))
rng = Random.new(4310)
abort "pass one or more directories containing variants" if ARGV.empty?

jobs = ARGV.product(shifts).flat_map do |dir, shift|
  variants = 0.step(14, 2).map do |prefix|
    exe = File.join(dir, "#{shift}-#{prefix}")
    address, body = loop_body(exe, shift)
    [exe, File.basename(dir), shift, prefix, address, body]
  end
  raise "code changed at #{shift}" unless variants.map(&:last).uniq.one?
  raise "missing offsets at #{shift}" unless variants.map { |v| v[4] % 64 }.sort == 0.step(56, 8).to_a

  variants
end

results = shifts.product(seeds).to_h { |shift, seed| [[shift, seed], reference(count, seed, shift)] }
puts "variant,shift,prefix,round,order,seed,iterations,address,offset,words,elapsed_ns,checksum"
(0..runs).each do |round|
  seed = seeds[round % seeds.size]
  jobs.shuffle(random: rng).each_with_index do |(exe, kind, shift, prefix, addr, body), index|
    out, status = Open3.capture2(exe, "sparse", count.to_s, seed.to_s)
    ns, check = out.split.map(&:to_i)
    raise "#{exe} failed" unless status.success? && ns.positive? && check == results.fetch([shift, seed])
    next if round.zero?

    puts [kind, shift, prefix, round, index, seed, count, addr.to_s(16), addr % 64, body.size, ns, check].join(",")
  end
end

# frozen_string_literal: true

# Compare two unstripped Cinder direct links compiled from the same .ll.
# The side maps contain an address, size in bytes and a name. Count each
# address once, including private functions but excluding alignment filler.
require "csv"

def counts(code)
  [code.length,
   code.count { |op, args| op == "mov" && args.match?(/^[wx]\d+, [wx]\d+$/) },
   code.count { |op, args| op.start_with?("st") && args.include?("[sp") },
   code.count { |op, args| op.start_with?("ld") && args.include?("[sp") },
   code.count { |op, _| op.start_with?("b.", "cb", "tb") }]
end

def inspect_program(path)
  symbols = {}
  File.foreach("#{path}.map") do |line|
    address, size, name = line.split(" ", 3)
    entry = symbols[address.hex] ||= [size.hex, name.strip]
    entry[0] = [entry.first, size.hex].max
    entry[1] = name.strip if name.start_with?("_w:")
  end
  totals = [0] * 5
  current = []
  receiver = nil
  finish = 0
  IO.popen([ENV.fetch("X", "llvm-objdump"), "-d", path]) do |stream|
    stream.each_line do |line|
      match = line.match(/^([0-9a-f]+): [0-9a-f]{8}\s+(\S+)\s*(.*)$/)
      next unless match

      pos = match[1].hex
      if symbols.key?(pos)
        # Distinct addresses can have the same private symbol name.
        totals = totals.zip(counts(current.map(&:last))).map { |x, y| x + y }
        n, label = symbols.fetch(pos)
        current = []
        receiver = current if label == "_w:receiver_loop"
        finish = pos + n
      end
      next if pos >= finish || %w[udf nop].include?(match[2])

      ins = [match[2], match[3].split(" <").first.to_s]
      current << [pos, ins]
    end
  end
  raise "disassembly" unless $?.success?

  totals = totals.zip(counts(current.map(&:last))).map { |x, y| x + y }
  [totals, receiver]
end

def send_paths(rows)
  body = rows.to_h
  first = rows.find { |_, (op, args)| op == "mov" && args.start_with?("x1, x19") }.first
  # From the two outgoing argument moves to and including the call.
  # Receiver is an object and its cached method has arity one. On a
  # key miss it takes the ordinary selector and cache setup path.
  paths = {}
  %w[way1 way2 miss].each do |way|
    pc = first
    seq = []
    branches = 0
    loop do
      op, args = body.fetch(pc)
      seq << [op, args]
      break if %w[bl blr].include?(op)
      raise "unexpected dispatch" if seq.length > 50

      pc += 4
      next unless op.start_with?("b.", "cb", "tb")

      branches += 1
      take = (branches == 2 && way == "way1") || (branches == 3 && way == "miss")
      pc = args.split.last.hex if take
    end
    raise way unless seq.last.first == (way == "miss" ? "bl" : "blr")
    paths[way] = counts(seq)
  end
  paths
end

raise "supply disabled and enabled directories" unless ARGV.length == 2
puts CSV.generate_line(%w[input machine_ir region instructions reg_moves stack_stores stack_loads conditional_branches])
%w[flow match].each do |name|
  paths = []
  %w[off on].zip(ARGV).each do |setting, dir|
    totals, receiver = inspect_program(File.join(dir, name))
    puts CSV.generate_line([name, setting, "mapped_text", *totals])
    next unless name == "flow"
    raise "missing receiver loop" unless receiver

    paths << send_paths(receiver)
    paths.last.each { |region, row| puts CSV.generate_line([name, setting, region, *row]) }
  end
  raise "dispatch changed" if paths.uniq.size > 1
end

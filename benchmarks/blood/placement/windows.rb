# frozen_string_literal: true

# For the release binaries used in this comparison. Refuse to time a
# placement sweep if the hot instruction sequence changes with padding.
require "csv"
require "open3"

def instructions(path, kind)
  options = if kind == "div"
              ["--disassemble-symbols=_w:big_ops"]
            else
              name = kind == "match" ? "_w:other" : "_w:measure"
              line = File.foreach("#{path}.map").find { |row| row.split.last == name }
              start, size = line.split.take(2).map(&:hex)
              ["-d", "--start-address=#{start}", "--stop-address=#{start + size}"]
            end
  text, status = Open3.capture2(ENV.fetch("LLVM_OBJDUMP", "llvm-objdump"), *options, path)
  raise path unless status.success?

  text.scan(/^([0-9a-f]+): [0-9a-f]{8}\s+(.+)$/).map { |a, op| [a.hex, op.split(";").first.strip] }
end

def window(code, kind)
  case kind
  when "flow"
    first = code.index { |_, op| op.match?(/^ubfx\s+.+#15, #6$/) }
    last = (first...code.size).find { |i| code[i].last.start_with?("b.lt\t") }
    [first, first, last]
  when "match"
    marker = code.index { |_, op| op == "adds\tx9, x9, #0x1" }
    return [marker - 24, marker, marker + 9] if marker

    marker = code.each_index.find { |i| code[i].last.include?("#0x7ffd") && code[i - 1].last.end_with?("#49") }
    [marker - 1, marker, marker + 20]
  when "div"
    marker = code.rindex { |_, op| op.start_with?("bl\t") && op.include?("bigint_div_src") }
    last = (marker...code.size).find do |i|
      op = code[i].last
      op.start_with?("b.ne\t") && op.split[1].hex < code[marker].first
    end
    first = code.index { |addr, _| addr == code[last].last.split[1].hex }
    [first, marker, last]
  end
end

def normalized(rows, path)
  range = rows.first.first..rows.last.first
  # Cinder's stripped binaries show calls as _main+offset. Resolve
  # them through the map so that changing the callee is detectable.
  symbols = {}
  if File.exist?("#{path}.map")
    File.foreach("#{path}.map") do |line|
      address, _, name = line.split
      symbols[address.hex] = name
    end
  end
  rows.map do |address, op|
    next op unless op.match?(/\A(?:b\s|bl\s|b\.|cb|tb)/)

    op.split(" <").first.gsub(/0x1[0-9a-f]{8}/) do |target|
      if range.cover?(target.hex)
        (target.hex - address).to_s
      elsif op.start_with?("bl\t")
        symbols.fetch(target.hex) { op[/<([^>]+)>/, 1] || raise("unresolved call in #{path}") }
      else
        "outside"
      end
    end
  end
end

dir = ARGV.fetch(0)
puts "kind,prefix,address,marker,offset,length"
%w[match flow div].each do |kind|
  reference = nil
  offsets = 16.times.map do |prefix|
    path = File.join(dir, "#{kind}-#{prefix}")
    code = instructions(path, kind)
    first, marker, last = window(code, kind)
    ops = normalized(code[first..last], path)
    reference ||= ops
    raise "instruction difference in #{kind}-#{prefix}" unless ops == reference

    addr = code[first].first
    puts CSV.generate_line([kind, prefix, "0x#{addr.to_s(16)}", "0x#{code[marker].first.to_s(16)}", addr % 64, ops.size])
    addr % 64
  end
  raise "incomplete sweep for #{kind}" unless offsets.uniq.size == 16
end

# frozen_string_literal: true

# Check complete leaf functions, including the result and RET,
# in the linked Mach-O images. Cinder's direct linker writes a side map.
require "open3"
require "json"

cinder, symbols, clang, *extra = ARGV
abort "usage: inspect.rb CINDER_BINARY CINDER_MAP CLANG_BINARY [LEAF ...]" unless clang
addresses = File.readlines(symbols).to_h do |line|
  addr, _, name = line.strip.split(" ", 3)
  [name, addr.hex]
end

def instructions(exe)
  out, status = Open3.capture2(ENV.fetch("OBJDUMP", "llvm-objdump"), "-d", exe)
  raise "disassembly failed for #{exe}" unless status.success?
  labels = {}
  code = {}
  out.each_line do |line|
    case line
    when /^(\h+) <(.+)>:/
      labels[Regexp.last_match(2)] = Regexp.last_match(1).hex
    when /^(\h+):\s+(\h{8})\s+(.+)/
      code[Regexp.last_match(1).hex] = [Regexp.last_match(2), Regexp.last_match(3)]
    end
  end
  [labels, code]
end

def leaf(code, start)
  words = []
  128.times do |i|
    word = code.fetch(start + 4 * i)
    words << word
    return words if word.first == "d65f03c0"
  end
  raise "missing ret"
end

def leaf_address(exe, symbols, name)
  return symbols.fetch(name) if symbols.key?(name)

  # Whole-function assembly has no LLVM profiler alias. Resolve the
  # content-based symbol through this binary's own source map.
  method = name.delete_prefix("_w:")
  entries = JSON.parse(File.read("#{exe}.sidemap")).fetch("hashes").values
  entry = entries.find do |item|
    item.fetch("originals").any? { |source| source["method"] == method }
  end
  raise "missing source map entry for #{method}" unless entry
  symbols.fetch("_#{entry.fetch('symbol')}")
end

_, native = instructions(cinder)
labels, reference = instructions(clang)
names = %w[_w:__bigint_add16_equal_exact _w:__bigint_sub16_equal_exact]
(names + extra).each do |name|
  a = leaf(native, leaf_address(cinder, addresses, name))
  b = leaf(reference, leaf_address(clang, labels, name))
  puts "#{name}  Cinder #{a.size} instructions  Clang #{b.size} instructions"
  raise "different machine code for #{name}" unless a.map(&:first) == b.map(&:first)
  a.each { |word, asm| puts "  #{word}  #{asm}" }
end

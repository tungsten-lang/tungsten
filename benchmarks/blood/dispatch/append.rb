# frozen_string_literal: true

# Generate matching compile-time literals. Choose the loop once, outside
# its backedge. Timers exclude reservation and observing the final bytes.
require "fileutils"
require "open3"
require_relative "paired"

root = File.expand_path("../../..", __dir__)
# Separate bulk fills, adjacent writes, and one observable write per trip.
pairs = ARGV.include?("--pairs")
alternating = ARGV.include?("--alternating")
abort "choose either --pairs or --alternating" if pairs && alternating
copies = pairs ? 2 : 1
group = alternating ? "alternating" : (pairs ? "pairs" : "append")
dir = "#{root}/build/blood/#{group}"
widths = alternating ? [1] : [1, 5, 6, 10, 23, 24, 40]
unless ARGV.include?("--run-only")
  FileUtils.mkdir_p(dir)
  FileUtils.cp("#{__dir__}/package.blood", dir)
  prefix = "abcdefghijklmnopqrstuvwxyz" * 2
  branches = widths.map do |width|
    body = Array.new(copies, %(buf << "#{prefix[0, width]}")).join("\n      ")
    body = "if (i & 1) == 0\n        buf << \"a\"\n      else\n        buf << \"b\"" if alternating
    "if width == #{width}\n    while i < n\n      #{body}\n      i += 1"
  end
  File.write("#{dir}/literal.w", <<~W)
    -> measure(width, n) (i64 i64)
      buf = StringBuffer(n * width#{pairs ? " * 2" : ""} + 16)
      i = 0 ## i64
      start = clock()
      #{branches.join("\n  els")}
      elapsed = clock() - start
      s = buf.to_s()
      sum = s.size() + s.byte_at(0) + s.byte_at(-1) + s.byte_at(width + 1)
      << "[((elapsed * ~1000000000.0) ## i64)] [sum]"

    args = argv()
    measure(args[0].to_i(), args[1].to_i())
  W
  branches = widths.map do |width|
    body = Array.new(copies, %(buf.push_str("#{prefix[0, width]}"))).join("\n            ")
    body = 'if (i & 1) == 0 { buf.push_str("a") } else { buf.push_str("b") }' if alternating
    "if width == #{width} {\n        for #{alternating ? 'i' : '_'} in 0..n { #{body} }\n    }"
  end
  File.write("#{dir}/main.blood", <<~BLOOD)
    namespace duel

    @overflow(wrap)
    pub fn main() needs { std.sys.Env, std.sys.Stdio } fails { std.sys.IoError, std.Malformed, std.Overflow } {
        let args = std.os.args()
        let width = args[0].parse_u64()?
        let n = args[1].parse_u64()?
        let buf = std.bytes.Bytes.with_capacity(n * width#{pairs ? " * 2" : ""} + 16)
        let start = std.perf.now_ns()
        #{branches.join(" else ")}
        let elapsed = std.perf.now_ns() - start
        let sum = buf.len() + buf.byte(0).to_u64() + buf.byte(buf.len() - 1).to_u64() + buf.byte(width + 1).to_u64()
        std.sys.Stdio.write_out("$elapsed $sum\\n")?
    }
  BLOOD
  blood = ENV.fetch("BLOOD", "#{root}/build/blood/toolchain/blood")
  %w[check lint].each { |cmd| system(blood, cmd, chdir: dir, out: $stderr, exception: true) }
  system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/blood",
         chdir: dir, out: $stderr, exception: true)
  %w[cinder clang].each do |backend|
    system({ "TUNGSTEN_BACKEND" => backend }, "#{root}/bin/tungsten", "--release", "-o", "#{dir}/#{backend}",
           "#{dir}/literal.w", out: $stderr, exception: true)
  end
end
exit if ARGV.include?("--build-only")

programs = DispatchPrograms.new(dir)
backends = programs.names
# Repeat the one-byte case for longer without changing the linked code.
long_byte = ARGV.include?("--long-byte")
widths = [1] if long_byte
n = long_byte ? 4_000_000 : 400_000
puts "case,round,order,iterations,#{backends.join("_ns,")}_ns,checksum"
programs.rounds.each do |round|
  widths.rotate(round).each do |width|
    order = programs.order(round)
    expected = width * n + 3 * 97 + (width - 1) % 26 + (1 % width)
    expected += 1 if alternating # the last byte is 'b'
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), width.to_s, (n / copies).to_s)
      ns, check = out.split.map { |field| Integer(field) }
      raise "#{name} #{width} expected #{expected}, got #{out}" unless status.success? && ns.positive? && check == expected

      [name, ns]
    end
    puts ["#{pairs ? 'pair' : group}-#{width}", round, order.join("/"), n, *times.values_at(*backends), expected].join(",") unless round.zero?
  end
end

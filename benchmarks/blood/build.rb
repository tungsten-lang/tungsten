# frozen_string_literal: true

require "fileutils"

# Generate straight-line kernels so operation selection is outside both timers.
# The same expression is used for a full-value check (n=4) and timed runs.
OPS = {
  read: ["xs[j]", "xs[j]"],
  add: ["xs[j] + b", "xs[j].add(b)"],
  sub: ["xs[j] - b", "xs[j].sub(b)"],
  mul: ["xs[j] * b", "xs[j].mul(b)"],
  square: ["xs[j] * xs[j]", "xs[j].mul(xs[j])"],
  div: ["xs[j] / b", "xs[j].div(b)?"],
  rem: ["xs[j] % b", "xs[j].rem(b)?"],
  xor: ["xs[j] ^ b", "xs[j].bit_xor(b)"],
  shl: ["xs[j] << 13", "xs[j].shl(13)"],
  pow5: ["xs[j] ** 5", "xs[j].pow(5)"],
  parse: ["texts[j].to_i()", "std.bigint.BigInt.parse(texts[j])?"],
  format: ["xs[j].to_s()", "xs[j].to_str()"]
}.freeze

def tungsten_case(name, expr, release: false)
  observe = name == :format ? "v.size() + v.byte_at(0)" : "(v ## i64) & 16777215"
  load = name == :parse ? "" : "a = xs[j] ## big"
  expr = expr.gsub("xs[j]", "a")
  <<~W.gsub(/^/, "  ")
    if op == "#{name}"
      if n == 4
        j = 0 ## i64
        while j < 4
          #{load}
          << (#{expr})
          j += 1
      total = 0 ## i64
      i = 0 ## i64
      start = clock()
      while i < n
        j = i & 3
        #{load}
        v = #{expr}
        total += #{observe}
        #{'ccall_nobox("w_bigint_release_dead_raw", v)' if release}
        i += 1
      elapsed = clock() - start
      << "[((elapsed * ~1000000000.0) ## i64)] [total]"
      return
  W
end

def blood_case(name, expr)
  observe = name == :format ? "v.len() + v.byte(0).to_u64()" : "v.to_u64_wrapping() & 16777215"
  binding = name == :read ? "" : "let v = #{expr}"
  observe = observe.gsub("v.", "xs[j].") if name == :read
  print_value = name == :read ? "xs[j]" : "v"
  <<~BLOOD.gsub(/^/, "    ")
    if op == "#{name}" {
        if n == 4 {
            for j in 0..4 {
                #{binding}
                std.sys.Stdio.write_out("${#{print_value}}\\n")?
            }
        }
        let total: u64 = 0
        let i: u64 = 0
        let before = std.perf.heap_allocs()
        let start = std.perf.now_ns()
        while i < n {
            let j = i & 3
            #{binding}
            total += #{observe}
            i += 1
        }
        let elapsed = std.perf.now_ns() - start
        let allocs = std.perf.heap_allocs() - before
        std.sys.Stdio.write_out("$elapsed $total $allocs\\n")?
        return
    }
  BLOOD
end

root = File.expand_path("../..", __dir__)
dir = File.join(root, "build/blood")
tungsten = ENV.fetch("TUNGSTEN", File.join(root, "bin/tungsten"))
blood = ENV.fetch("BLOOD", File.join(dir, "toolchain/blood"))
divisors = ENV["DIVISORS"] == "1"
dir += "/divisors" if divisors
FileUtils.mkdir_p("#{dir}/match")
File.write("#{dir}/match/package.blood", <<~BLOOD)
  Package {
      name: "duel"
      version: "0.1.0"
      entry: "duel.main"
  }
BLOOD
bsrc = File.read("#{__dir__}/kernels.blood")
wsrc = File.read("#{__dir__}/kernels.w")
ops = OPS
if divisors
  # Identical code for both cases. Only the four divisors supplied by the
  # harness change. A fixed divisor can hit Tungsten's reciprocal cache.
  ops = { div: ["xs[j] / (ys[j] ## big)", "xs[j].div(ys[j])?"],
          rem: ["xs[j] % (ys[j] ## big)", "xs[j].rem(ys[j])?"] }
  bsrc = bsrc.sub("    let b = std.bigint.BigInt.parse(args[2])?", <<~BLOOD)
    let ys: Vec<std.bigint.BigInt> = []
    for k in 7..11 { ys.push(std.bigint.BigInt.parse(args[k])?) }
  BLOOD
  wsrc = wsrc.sub("args.size == 7", "args.size == 11").sub("  b = args[2].to_i() ## big", <<~W.gsub(/^/, "  "))
    ys = []
    index = 7 ## i64
    while index < 11
      ys.push(args[index].to_i())
      index += 1
  W
end
File.write("#{dir}/match/main.blood", bsrc.sub("// BIGINT") {
  ops.map { |name, (_, expr)| blood_case(name, expr) }.join.rstrip
})
File.write("#{dir}/match.w", wsrc.sub("# BIGINT") {
  ops.map { |name, (expr, _)| tungsten_case(name, expr) }.join.rstrip
})

if ARGV.empty? || ARGV.include?("blood")
  Dir.chdir("#{dir}/match") do
    system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/b", exception: true)
  end
end
if !divisors && (ARGV.empty? || ARGV.include?("fma"))
  # Match the fused multiply-add that Tungsten's typed expression allows.
  FileUtils.mkdir_p("#{dir}/fma")
  FileUtils.cp("#{dir}/match/package.blood", "#{dir}/fma")
  plain = "f * 0.999755859375 + (i & 1023).to_f64()"
  fused = "std.f64.fma(f, 0.999755859375, (i & 1023).to_f64())"
  code = File.read("#{dir}/match/main.blood")
  raise "missing float recurrence" unless code.include?(plain)
  File.write("#{dir}/fma/main.blood", code.sub(plain, fused))
  Dir.chdir("#{dir}/fma") do
    system(blood, "build", "--release", "--opt", "3", "--lto", "full", "-o", "#{dir}/b_fma", exception: true)
  end
end
# One separate diagnostic binary for the positive, nonzero, fresh-result
# fixtures in memory.py. Never manually release arbitrary BigInt operations.
if !divisors && (ARGV.empty? || ARGV.include?("reuse"))
  File.write("#{dir}/reuse.w", File.read("#{__dir__}/kernels.w").sub("# BIGINT") {
    OPS.slice(:add, :mul, :xor).map { |name, (expr, _)| tungsten_case(name, expr, release: true) }.join.rstrip
  })
end
{ "w" => "cinder", "llvm" => "clang", "reuse" => "cinder" }.each do |exe, backend|
  next if divisors && exe == "reuse"
  next unless ARGV.empty? || ARGV.include?(exe)

  env = { "TUNGSTEN_CACHE_DIR" => "#{root}/build/blood/compile", "TUNGSTEN_BACKEND" => backend }
  source = exe == "reuse" ? "reuse" : "match"
  system(env, tungsten, "-o", "#{dir}/#{exe}", "--release", "-v", "#{dir}/#{source}.w",
         out: "#{dir}/#{exe}.log", err: [:child, :out], exception: true)
end

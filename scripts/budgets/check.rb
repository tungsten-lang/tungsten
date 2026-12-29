# frozen_string_literal: true

# Test-only instrumentation of the program AND its native runtime. No changes
# to the production compiler, calling convention, or shared runtime archive.
require "json"
require "tmpdir"
require "open3"

ROOT = File.expand_path(ENV.fetch("TUNGSTEN_ROOT", "../.."), __dir__)
COMPILER = "#{ROOT}/bin/tungsten-compiler"
CC = IO.popen(["#{ROOT}/bin/commands/toolchain.sh", "cc"], &:read).strip
SOURCE = File.expand_path(ARGV.shift || abort("usage: ruby scripts/budgets/check.rb FILE.w [args]"))
ANNOTATION = /^\s*##\s*(allocations|copies):\s*(\S+)\s*$/

def budgets
  requests = {}
  pending = {}
  File.readlines(SOURCE).each_with_index do |line, index|
    if (match = ANNOTATION.match(line))
      key, value = match.captures
      abort "Invalid #{key} budget on line #{index + 1}" unless value.match?(/\A(none|[0-9]+)\z/)
      abort "Duplicate #{key} on line #{index + 1}" if pending.key?(key)
      pending[key] = value == "none" ? 0 : Integer(value, 10)
    elsif !pending.empty? && !line.match?(/^\s*(#|$)/)
      abort "Expected a function on line #{index + 1}" unless line.match?(/^\s*(?:fn|->)\s+/)
      requests[index + 1] = pending
      pending = {}
    end
  end
  abort "Budget without a function" unless pending.empty?
  abort "No budget declarations in #{SOURCE}" if requests.empty?
  requests
end

def resolve(sidemap, requests)
  functions = {}
  JSON.parse(File.read(sidemap)).fetch("hashes").each_value do |record|
    record.fetch("originals").each do |definition|
      file, line = definition.values_at("file", "line")
      next unless file && requests.key?(line) && File.expand_path(file, ROOT) == SOURCE

      name = "#{File.basename(SOURCE)}:#{line} #{definition.fetch("method")}"
      functions[record.fetch("symbol")] = [line, name, requests.fetch(line)]
    end
  end
  missing = requests.keys - functions.values.map(&:first)
  abort "No emitted function at line(s) #{missing.join(", ")}" unless missing.empty?
  functions
end

def emit(dir, name, source, runtime: false)
  env = { "TUNGSTEN_WIRE_INLINE" => "0", "TUNGSTEN_INCREMENTAL" => "0", "TUNGSTEN_LL_PATH" => "#{dir}/#{name}.ll",
          "TUNGSTEN_ROOT" => runtime ? nil : ROOT, "TUNGSTEN_RUNTIME_SLICE" => runtime ? "1" : nil }
  system(env, COMPILER, "compile", "--emit-ll", "--release", "--no-debug", source,
         "--out", "#{dir}/#{name}", chdir: ROOT, exception: true)
end

# Snapshot counters in SSA values, so nested and recursive calls compose.
# This counts work requested by Tungsten, before LLVM can elide small copies.
def instrument(dir, name, functions = {})
  seen = []
  current = nil
  entry = false
  File.open("#{dir}/#{name}.test.ll", "w") do |out|
    File.foreach("#{dir}/#{name}.ll") do |line|
      if (match = /^define .*?@([^(]+)\(/.match(line))
        current = functions.keys.index(match[1])
        entry = !current.nil?
        seen << match[1] if entry
      elsif entry && line.match?(/^\S+:\s*$/)
        out << line
        out << "  %budget.a = call i64 @tw_budget_allocations()\n"
        out << "  %budget.c = call i64 @tw_budget_copies()\n"
        entry = false
        next
      elsif current && line.match?(/^\s+ret /)
        out << "  call void @tw_budget_return(i64 #{current}, i64 %budget.a, i64 %budget.c)\n"
      elsif line.match?(/\bcall \w+ @(malloc|calloc|realloc|aligned_alloc|posix_memalign)\(/)
        out << "  call void @tw_budget_alloc()\n"
      elsif line.match?(/\bcall \w+ @(llvm\.)?mem(cpy|move)[.(]/)
        out << "  call void @tw_budget_copy()\n"
      end
      out << line
    end
    out << <<~IR
      declare i64 @tw_budget_allocations()
      declare i64 @tw_budget_copies()
      declare void @tw_budget_alloc()
      declare void @tw_budget_copy()
      declare void @tw_budget_return(i64, i64, i64)
    IR
  end
  abort "Unresolved functions #{functions.keys - seen}" unless (functions.keys - seen).empty?
end

requests = budgets
Dir.mktmpdir("tungsten-budgets") do |dir|
  emit(dir, "program", SOURCE)
  functions = resolve("#{dir}/program.sidemap", requests)
  emit(dir, "runtime", "core/runtime/program_slice.w", runtime: true)
  instrument(dir, "runtime")
  instrument(dir, "program", functions)
  exe = "#{dir}/test"
  system(CC, "-O1", "-DTW_BUDGET_COUNT=#{functions.size}", "-Wno-override-module", "#{dir}/program.test.ll", "#{dir}/runtime.test.ll",
         "#{__dir__}/counters.c", "-lm", "-lpthread", "-ldl", "-o", exe, exception: true)
  seen = {}
  failures = []
  Open3.popen2e(exe, *ARGV) do |input, output, process|
    input.close
    output.each_line do |line|
      if (match = /^TW_BUDGET (\d+) (\d+) (\d+) (\d+)$/.match(line))
        id, count, allocations, copies = match.captures.map(&:to_i)
        _, name, limits = functions.values.fetch(id)
        seen[name] ||= [0, 0, 0]
        stats = seen[name]
        stats[0] += count
        stats[1] = [allocations, stats[1]].max
        stats[2] = [copies, stats[2]].max
        { "allocations" => allocations, "copies" => copies }.each do |key, value|
          failures << "#{name} exceeded #{key} budget (#{value} > #{limits[key]})" if limits[key] && value > limits[key]
        end
      else
        print line
      end
    end
    abort "Test failed: #{process.value}" unless process.value.success?
  end
  functions.values.map { |_, name, _| name }.uniq.each do |name|
    failures << "#{name} never returned" unless seen.key?(name)
  end
  seen.each do |name, (count, allocations, copies)|
    puts "#{name} (#{count} calls) peak per call #{allocations} allocations, #{copies} copies"
  end
  abort failures.uniq.join("\n") unless failures.empty?
end

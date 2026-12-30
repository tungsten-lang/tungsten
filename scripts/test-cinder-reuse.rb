# frozen_string_literal: true

# Run from the checkout root. Require a native ARM64 Cinder with forked workers.
require "tmpdir"
require "open3"

exit 0 unless RUBY_PLATFORM.match?(/arm64|aarch64/)

def program(value, other: 7, target: "mid", flag: 5, extra: false)
  # Keep the functions live under LTO, including an unchanged branch of
  # the dependency graph. A changed call count can affect inline heuristics.
  padding = ";" + ("0" * 4500)
  helpers = 64.times.map do |i|
    <<~IR
      define i32 @independent#{i}() noinline {
      entry:
      #{padding}
        ret i32 #{i}
      }
    IR
  end
  <<~IR
    @value = global i32 #{flag}
    @llvm.used = appending global [64 x ptr] [#{64.times.map { |i| "ptr @independent#{i}" }.join(", ")}], section "llvm.metadata"
    @picked = hidden alias i32 (), ptr @#{target}
    define i32 @leaf() {
    entry:
      ret i32 #{value}
    }
    define i32 @mid() {
    entry:
      %x = call i32 @leaf()
      %y = add i32 %x, 1
      ret i32 %y
    }
    define i32 @other() {
    entry:
      ret i32 #{other}
    }
    #{helpers.join}
    define i32 @main() {
    entry:
      %z = call i32 @picked()
      #{extra ? "%discard = call i32 @other()" : ""}
      %a = load i32, ptr @value
      %b = add i32 %z, %a
      ret i32 %b
    }
  IR
end

# The changed leaf is reached through a quoted name, a mutually recursive
# pair, an ordinary caller and a public alias. Only the unrelated functions
# should be available to reuse after the edit.
def recursive_program(value)
  program(value).sub("@leaf()", '@"a:leaf"()').sub("  %x = call i32 @leaf()", "  %x = call i32 @left(i32 2)")
                .sub("define i32 @mid()", <<~IR.chomp)
                  define i32 @left(i32 %n) noinline {
                  entry:
                    %stop = icmp eq i32 %n, 0
                    br i1 %stop, label %base, label %step
                  base:
                    %v = call i32 @"a:leaf"()
                    ret i32 %v
                  step:
                    %next = sub i32 %n, 1
                    %r = call i32 @right(i32 %next)
                    ret i32 %r
                  }
                  define i32 @right(i32 %n) noinline {
                  entry:
                    %next = sub i32 %n, 1
                    %r = call i32 @left(i32 %next)
                    ret i32 %r
                  }
                  define i32 @mid()
                IR
end

# The same mode-6 immediate always names slot one. The optimizer folds
# its length or the number of "a"s in leaf and can inline that result
# into mid. Neither body contains a reference to the slab symbol.
def slab_program(text, slots: 2, count: false)
  bytes = ("\0" * 32 + [9, text.bytesize].pack("CC") + text).ljust(32 * slots, "\0")
  encoded = bytes.each_byte.map { |byte| "\\%02X" % byte }.join
  query = count ? "w_string_count" : "w_string_byte_length"
  needle = count ? ", i64 u0xfff9000000000612" : ""
  declarations = <<~IR
    @__static_slab = private constant [#{bytes.bytesize} x i8] c"#{encoded}", align 32
    declare void @w_slab_init_static(ptr, i32)
    declare i64 @#{query}(i64#{count ? ", i64" : ""})
  IR
  leaf = <<~IR
    %answer = call i64 @#{query}(i64 u0xfff900000000001c#{needle})
    %result = trunc i64 %answer to i32
    ret i32 %result
  IR
  init = "  call void @w_slab_init_static(ptr @__static_slab, i32 #{slots})"
  declarations + program(0).sub("  ret i32 0\n", leaf).sub("  %z = call", "#{init}\n  %z = call")
end

def generated_data(pool: 1, string: 9, sites: 1)
  globals = <<~IR
    @.ic = internal thread_local global [#{sites} x [24 x i8]] zeroinitializer, align 8
    @.str.#{string} = private unnamed_addr constant [2 x i8] c"A\\00"
    @.arr_pool.main.0 = private unnamed_addr constant [2 x i64] [i64 #{pool}, i64 0], align 8
  IR
  globals + program(0).sub("  ret i32 0\n", <<~IR)
    %word = load i64, ptr @.arr_pool.main.0
    %x = trunc i64 %word to i32
    %ch = load i8, ptr @.str.#{string}
    %y = zext i8 %ch to i32
    %ic = load i8, ptr @.ic
    %z = zext i8 %ic to i32
    %sum = add i32 %x, %y
    %total = add i32 %sum, %z
    ret i32 %total
  IR
end

def provider_calls(count)
  calls = count.times.map { |i| "  %v#{i} = call i32 @__w_counted()\n" }.join
  program(1).sub("  ret i32 1\n", calls + "  ret i32 1\n") + <<~IR
    define i32 @__w_counted() noinline {
    entry:
      ret i32 7
    }
  IR
end

def compile(source, want, *args, reuse: true)
  File.write("edit.ll", source)
  flags = { "TUNGSTEN_SHARD_CACHE" => reuse ? "1" : "0" }
  log, status = Open3.capture2e(flags, ENV.fetch("CINDER"), "compile", "-j", "3", "-O3", "--no-debug",
                              "--lto", *args, "edit.ll", "-o", "app")
  raise log unless status.success?

  _, status = Open3.capture2e("./app")
  raise "expected #{want}, got #{status.inspect}" unless status.exitstatus == want

  [File.binread("app.cinder.o"), File.binread("app"), log]
end

def check(source, expected, kind, *args)
  obj, app, log = compile(source, expected, *args)
  count = log[/function cache: reused=(\d+)/, 1]
  case kind
  when :cold then raise log unless count == "0"
  when :edit then raise log unless count && count.to_i >= 60 && !log.include?("built=0\n")
  when :cycle then raise log unless log.match?(/function cache: reused=\d+ available=65 built=5\b/)
  when :slab then raise log unless log.match?(/function cache: reused=\d+ available=65 built=3\b/)
  when :all then raise log unless log.match?(/function cache: reused=[1-9]\d* available=68 built=0\b/)
  when :exact then raise log unless log.include?("reused LTO object")
  end
  cold_obj, cold_app, bypass = compile(source, expected, *args, reuse: false)
  raise "bypass hit" if bypass.include?("function cache:") || bypass.include?("reused LTO object")
  raise "stale object" unless obj == cold_obj
  raise "stale executable" unless app == cold_app
end

ENV["TUNGSTEN_ROOT"] = Dir.pwd
ENV["CINDER"] = File.expand_path(ENV.fetch("CINDER", "bits/tungsten-cinder/bin/cinder"))
ENV.update("TUNGSTEN_INCREMENTAL" => "1", "CINDER_FUNCTION_CACHE" => "1",
           "CINDER_PROFILE" => "1", "CINDER_KEEP_OBJ" => "1")
Dir.mktmpdir("cinder-reuse") do |work|
  ENV["TUNGSTEN_CACHE_DIR"] = work
  Dir.chdir(work) do
    check(program(1), 7, :cold)
    check(program(2), 8, :edit)
    check(program(2), 8, :exact)
    check(program(18), 24, :edit)
    check(program(18, extra: true), 24, :edit)
    check(program(19), 25, :cold, "-fno-machine-ir")
    check(program(3, target: "other"), 12, :cold)
    check(program(3, target: "other", other: 11), 16, :edit)
    check(program(4, flag: 11), 16, :cold)
    Dir.glob("irshard-cinder-functions-*.bin").each { |path| File.truncate(path, 303) }
    check(program(30), 36, :cold)
    check(program(34), 40, :edit)
    Dir.glob("irshard-cinder-functions-*.bin").each do |path|
      File.open(path, "r+b") { |file| file.seek(-128, IO::SEEK_END); file.write("corrupt") }
    end
    check(program(40), 46, :cold)
    check(recursive_program(8), 14, :cold)
    check(recursive_program(9), 15, :cycle)
    check(program(9).sub("define i32 @leaf()", "define i32 @leaf() noinline"), 15, :cold)
    check(slab_program("banana"), 12, :cold)
    check(slab_program("apricots"), 14, :slab)
    check(slab_program("berries", slots: 3), 13, :slab)
    check(slab_program("banana", count: true), 9, :cold)
    check(slab_program("cherry", count: true), 6, :slab)
    check(generated_data, 72, :cold)
    check(generated_data(pool: 3), 74, :slab)
    check(generated_data(pool: 3, string: 10), 74, :slab)
    check(generated_data(pool: 3, string: 10, sites: 2), 74, :all)
    check(generated_data(pool: 3, string: 10, sites: 2).sub("align 8", "align 16"), 74, :cold)
    check(provider_calls(8), 7, :cold)
    check(provider_calls(9), 7, :cold)
    check(provider_calls(10), 7, :edit)
  end
end
puts "Cinder dependency and cache checks passed"

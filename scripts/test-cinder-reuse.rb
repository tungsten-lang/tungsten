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
  end
end
puts "Cinder dependency and cache checks passed"

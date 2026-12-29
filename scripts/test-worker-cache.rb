# frozen_string_literal: true

# Check the emitted IR even if this particular execution makes no steals.
require "tmpdir"
require "timeout"

Dir.chdir(File.expand_path("..", __dir__))
Dir.mktmpdir("tungsten-worker-cache") do |dir|
  env = { "TUNGSTEN_LL_DIR" => dir, "TUNGSTEN_INCREMENTAL" => "0" }
  compile = lambda do |name|
    exe = File.join(dir, name)
    system(env, "bin/tungsten", "--release", "-o", exe, "spec/compiler/#{name}_spec.w", exception: true)
    pid = spawn(exe)
    begin
      status = Timeout.timeout(30) { Process.wait2(pid).last }
      raise "#{name} failed" unless status.success?
    rescue Timeout::Error
      Process.kill("KILL", pid)
      Process.wait(pid)
      raise
    end
    File.read(File.join(dir, "#{name}_spec.ll"))
  end

  workers = compile.call("worker_cache")
  %w[.ic reuse.site.0].each do |slot|
    getter = "@__w_current_#{slot}()"
    body = workers[/^define internal ptr #{Regexp.escape(getter)} noinline optnone .*?^\}/m]
    tls = "call ptr @llvm.threadlocal.address.p0(ptr @#{slot})"
    raise "unguarded #{slot}" unless body&.include?(tls) && body.include?("load volatile i8")
    raise "stale #{slot}" unless workers.scan(tls).size == 1 && workers.include?("call ptr #{getter}")
  end
  calls = workers.split("call i64 @w_rt_get_p_current()")
  sequence = calls.fetch(1).scan(/call (?:ptr @__w_current_\.ic|i64 @w_method_call_pic_0)\(/)
  expected = ["call ptr @__w_current_.ic(", "call i64 @w_method_call_pic_0("] * 3
  raise "missing worker lookup across pause" unless calls.size == 3 && sequence == expected

  ordinary = compile.call("polymorphic_inline_cache")
  raise "unexpected worker overhead" if ordinary.include?("@__w_current_")
  raise "ordinary cache missing" unless ordinary.include?("@llvm.threadlocal.address.p0(ptr @.ic)")
end
puts "PASS worker and ordinary TLS paths"

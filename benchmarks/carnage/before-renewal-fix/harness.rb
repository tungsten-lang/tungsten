# frozen_string_literal: true

ENV["BASELINE"] ||= File.expand_path("../../../build/carnage/previous/bin/tungsten", __dir__)
require_relative "../compare"
require "timeout"

class Session
  def initialize(root, control)
    @root = root
    @control = control
  end

  def request(command)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    unless @input
      env = { "TUNGSTEN_CACHE_DIR" => "#{@root}/cache", "TUNGSTEN_SESSION_OBJECTS" => @control ? "0" : "1" }
      args = [W, "run", "--release", "--session"]
      # This ablation executes 12 full native links. Keep the same compiler
      # for the full series. The object runner always uses the CLI defaults.
      args += ["--batch-worker-memory-mb", "8192"] if @control
      @input, @out, @wait = Open3.popen2e(env, *args, "test.w", chdir: "#{@root}/tungsten")
      msg = @out.gets
      raise msg.inspect unless msg == "session ready\n"
    end
    @input.puts(command)
    body = +""
    response = Timeout.timeout(240) do
      loop do
        line = @out.gets or raise "early EOF #{body}"
        break line if line.start_with?("session done ")
        body << line
      end
    end
    elapsed = 1000 * (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)
    warn [@wait.pid, command, response.strip, body.strip, elapsed.round(3)].join("\t")
    parts = response.split
    @need_check = @need_link = true if parts.last == "renew"
    [elapsed, parts[2].to_i, parts[3..].join(" "), body]
  end

  def measure(scenario, value, pure)
    failed = scenario == "negative"
    Dir.chdir(@root) do
      if failed && pure
        file = "tungsten/points.w"
        File.write(file, File.read(file).sub("x * 3", "x * 4"))
      elsif %w[test check check_then_test negative].include?(scenario)
        edit("tungsten", value)
      end
    end
    modes = []
    total = 0
    if %w[first_check check unchanged check_then_test].include?(scenario)
      cold_check = @need_check
      @need_check = false
      ms, status, mode, body = request("check report.w")
      expect = { "first_check" => "check-full", "unchanged" => "check-hit" }.fetch(scenario, "check-edit leaves=1")
      expect = "check-full" if cold_check
      raise [body, mode].inspect unless status.zero? && body.strip == "200 OK" && mode.delete_suffix(" renew") == expect
      modes << mode
      total += ms
    end
    if %w[first_test test check_then_test unchanged_test negative].include?(scenario)
      cold_link = @need_link
      @need_link = false
      ms, status, mode, body = request("run")
      raise [status, body].inspect unless status == (failed ? 1 : 0)
      raise body unless pure ? body.empty? : (failed ? body.include?("wrong score") : body.strip == ((21 + value) * 2 + 5).to_s)
      if @control
        raise mode unless mode.include?("slots=0") && (scenario == "first_test" || mode.include?("core=memory"))
      else
        runner = mode[/runner=(\d+)/, 1]
        @runner = nil if cold_link
        @runner ||= runner
        want = { "first_test" => "link", "unchanged_test" => "reuse" }.fetch(scenario, "patch objects=1")
        want = "link" if cold_link
        raise mode unless runner && runner == @runner && mode.start_with?(want)
      end
      modes << mode.sub(/ runner=\d+/, "") + " tests=4"
      total += ms
    end
    [total.round(3), modes.join("+")]
  end

  def memory_kib
    Integer(IO.popen(["ps", "-o", "rss=", "-p", @wait.pid.to_s], &:read))
  end

  def close
    return unless @input

    @input.puts("quit") if @wait.alive?
    @input.close
    @out.close
    raise "session failed" unless @wait.value.success? || $!
  end
end

def resident_series(work, pure)
  sessions = {}
  names = %w[before after session core carnage cargo after-interpret]
  names = %w[session carnage] if ARGV.include?("--pair")
  expected = "#{work}/expected"
  File.write(expected, "121")
  names.each { |name| prepare(work, name, expected, pure) }
  ENV["CARNAGE_CACHE_DIR"] = "#{work}/caches"
  value = 100
  %w[first_test first_check test check unchanged check_then_test unchanged_test negative].each do |scenario|
    tools = names.dup
    tools.delete("core") unless %w[first_test test].include?(scenario)
    tools.delete("after-interpret") if %w[first_check check unchanged].include?(scenario)
    tools -= %w[cargo carnage] if scenario == "unchanged_test"
    single = scenario.start_with?("first") || scenario == "negative"
    results = Hash.new { |h, k| h[k] = [] }
    (single ? 1 : SAMPLES + 2).times do |i|
      if %w[test check check_then_test negative].include?(scenario)
        value += 1
        File.write(expected, (21 + value).to_s) unless scenario == "negative"
      end
      tools.rotate(i).each do |name|
        ms, mode = if %w[core session].include?(name)
                     sessions[name] ||= Session.new("#{work}/#{name}", name == "core")
                     sessions[name].measure(scenario, value, pure)
                   else
                     measure_tool(work, name, scenario, value, pure)
                   end
        next if !single && i < 2

        results[name] << [ms, mode]
      end
    end
    results.each do |name, observations|
      samples, modes = observations.transpose
      mode = modes.uniq.size == 1 ? modes.first : modes.tally.map { |label, n| "#{n}x #{label}" }.join(", ")
      raise [name, mode, samples].inspect unless samples.length == (single ? 1 : SAMPLES)
      puts [pure ? "pure" : "oracle", scenario, name, mode, samples.sort[samples.size / 2], *samples].join("\t")
    end
    sessions.delete("core")&.close if scenario == "test"
  end
  Dir.chdir("#{work}/carnage") { warn invoke("carnage", "status").last.slice("rss_mb", "driver_ready", "hot_runner_ready").inspect }
ensure
  sessions.each_value(&:close)
  system(TOOL, "stop", "-w", "#{work}/carnage/carnage", out: File::NULL)
end

def fresh
  %w[first_check first_test].each do |scenario|
    samples = Hash.new { |h, k| h[k] = [] }
    SAMPLES.times do |i|
      %w[before session carnage cargo].rotate(i).each do |name|
        Dir.mktmpdir("fresh-") do |work|
          expected = "#{work}/expected"
          File.write(expected, "121")
          prepare(work, name, expected, false)
          if name == "session"
            client = Session.new("#{work}/session", false)
            begin
              ms, mode = client.measure(scenario, 100, false)
            ensure
              client.close
            end
          else
            ms, mode = measure_tool(work, name, scenario, 100, false)
          end
          samples[[name, mode]] << ms
        ensure
          system(TOOL, "stop", "-w", "#{work}/carnage/carnage", out: File::NULL) if name == "carnage"
        end
      end
    end
    samples.each { |(name, mode), times| row("oracle\t#{scenario}", name, mode, times) }
  end
end

def stress(work)
  expected = "#{work}/expected"
  File.write(expected, "121")
  prepare(work, "session", expected, false)
  client = Session.new("#{work}/session", false)
  puts %w[edit mode elapsed_ms compiler_rss_kib].join("\t")
  %w[first_test first_check].each do |step|
    ms, mode = client.measure(step, 100, false)
    puts [0, mode, ms, client.memory_kib].join("\t")
  end
  1.upto(120) do |i|
    File.write(expected, (121 + i).to_s)
    ms, mode = client.measure("check_then_test", 100 + i, false)
    puts [i, mode, ms, client.memory_kib].join("\t")
  end
ensure
  client&.close
end

ENV.update("CARGO_NET_OFFLINE" => "true", "CARGO_TARGET_DIR" => nil)
if ARGV.include?("--stress")
  Dir.mktmpdir("growth-") { |work| stress(work) }
  exit
end
puts ["fixture", "scenario", "tool", "mode", "median_ms", *(1..SAMPLES).map { |i| "ms#{i}" }].join("\t")
if ARGV.include?("--cold")
  fresh
else
  (ARGV.include?("--oracle") ? [false] : [false, true]).each do |pure|
    Dir.mktmpdir("resident-") { |work| resident_series(work, pure) }
  end
end

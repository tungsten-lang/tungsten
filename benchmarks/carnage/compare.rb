# frozen_string_literal: true

require_relative "feedback"

BEFORE = ENV.fetch("BASELINE", "#{ROOT}/build/carnage/baseline/bin/tungsten")
abort "Set BASELINE to the original bin/tungsten" unless File.executable?(BEFORE) || ARGV.include?("--stress")
$stdout.sync = true

# The original test reads an independent oracle on every run. The pure
# fixture instead checks finite differences, with byte-identical guards
# across edits. Changing the multiplier must fail every downstream guard.
def prepare(work, name, expected, pure)
  FileUtils.mkdir_p("#{work}/#{name}")
  Dir.chdir("#{work}/#{name}") do
    kind = %w[cargo carnage].include?(name) ? name : "tungsten"
    fixture(kind, expected)
    next unless pure

    if kind == "tungsten"
      File.write("tungsten/test.w", <<~W)
        use report
        exit(1) if score(7) - score(6) != 3
        exit(1) if twice(7) - twice(6) != 6
        exit(1) if result(7) - result(6) != 6
        exit(1) if unrelated(7) != 49
      W
    else
      Dir["#{kind}/*/src/lib.rs"].each do |path|
        source = File.read(path)
        source.sub!(/let n: i64 = .*;/, "let n: i64 = 3;")
        source.sub!(/let actual = (\w+)\(7\);/, 'let actual = \1(7) - \1(6);')
        source.sub!("n * 2 + 5", "n * 2")
        File.write(path, source)
      end
    end
  end
end

def measure_tool(work, name, scenario, value, pure)
  rust = %w[carnage cargo].include?(name)
  kind = rust ? name : "tungsten"
  base = name.start_with?("before")
  interpreter = name.end_with?("interpret")
  w = base ? BEFORE : W
  ENV["TUNGSTEN_CACHE_DIR"] = "#{work}/#{base ? 'before' : 'after'}-cache"
  ENV["CARNAGE_CACHE_DIR"] = "#{work}/caches"
  Dir.chdir("#{work}/#{name}") do
    failed = scenario == "negative"
    if failed && pure
      file = rust ? "#{kind}/points/src/lib.rs" : "tungsten/points.w"
      File.write(file, File.read(file).sub("x * 3", "x * 4"))
    elsif %w[test check check_then_test negative].include?(scenario)
      edit(kind, value)
    end
    mode = []
    total = 0
    if %w[check first_check unchanged check_then_test].include?(scenario)
      if rust
        ms, report = invoke(name, "check")
        if name == "carnage"
          mode << report.fetch("mode")
          if scenario == "unchanged"
            raise report.inspect unless mode.last == "daemon-no-change"
          elsif scenario != "first_check"
            raise report.inspect unless report.fetch("changed_fns").any? { |f| f.end_with?("::adjust") }
          end
        else
          mode << "check"
        end
      else
        ms, out, err = timed(kind, [w, "--release", "-c", "report.w"])
        raise [out, err].inspect unless out.strip == "200 OK"
        mode << "check"
      end
      total += ms
    end
    if %w[test first_test unchanged_test check_then_test negative].include?(scenario)
      if rust
        ms, report = invoke(name, "test", failure: failed)
        if name == "carnage"
          mode << report.fetch("mode")
          if failed
            raise report.inspect unless report.fetch("tests_failed").map { |f| f.split("::").last }.sort == IMPACTED
          else
            hot = report.fetch("mode") == "daemon-hot-patch"
            validate_test(name, report, value, hot: hot)
            mode << report.fetch("tests_passed").size.to_s
          end
        else
          validate_test(name, report, value, hot: false) unless failed
          mode << "test-4"
        end
      else
        cmd = [w, "run", "--release"]
        cmd << "--interpret" if interpreter
        cmd << "--affected" if name == "affected"
        cmd << "test.w"
        ms, out, err = timed(kind, cmd, failure: failed)
        if name == "affected"
          if pure
            count = { "first_test" => 4, "unchanged_test" => 0 }.fetch(scenario, 3)
            raise err unless err.include?("selected #{count}/4")
            raise err if count == 3 && !err.include?("guards 1,2,3")
            mode << "selected-#{count}"
          else
            raise err unless err.include?("running full file")
            mode << "fallback-4"
          end
        else
          mode << (interpreter ? "interpret-4" : "native-4")
        end
        validate_test(kind, out, value, hot: false) unless failed || pure
        raise [out, err].inspect if failed && !pure && !out.include?("wrong score")
        raise out unless !pure || out.empty?
      end
      total += ms
    end
    [total.round(3), mode.join("+")]
  end
end

def series(work, pure)
  names = %w[carnage cargo before after affected before-interpret after-interpret]
  expected = "#{work}/expected"
  File.write(expected, "121")
  names.each { |name| prepare(work, name, expected, pure) }
  value = 100
  # Each compiler has a fresh cache. Time the first native test BEFORE the
  # first check. The opt-in mode shares the updated runtime archive.
  %w[first_test first_check test check unchanged check_then_test unchanged_test negative].each do |scenario|
    tools = names.dup
    tools.select! { |n| %w[before after cargo carnage].include?(n) } if %w[first_check check unchanged].include?(scenario)
    tools = %w[before after affected] if scenario == "unchanged_test"
    single = scenario.start_with?("first") || scenario == "negative"
    results = Hash.new { |h, k| h[k] = [] }
    (single ? 1 : SAMPLES + 2).times do |i|
      if %w[test check check_then_test negative].include?(scenario)
        value += 1
        File.write(expected, (21 + value).to_s) unless scenario == "negative"
      end
      tools.rotate(i).each do |name|
        ms, mode = measure_tool(work, name, scenario, value, pure)
        next if !single && i < 2
        results[[name, mode]] << ms
      end
    end
    results.each do |(name, mode), samples|
      raise [name, mode, samples].inspect unless samples.length == (single ? 1 : SAMPLES)
      puts [pure ? "pure" : "oracle", scenario, name, mode, samples.sort[samples.size / 2], *samples].join("\t")
    end
  end
  %w[before after cargo carnage].each do |name|
    Dir.chdir("#{work}/#{name}") do
      rust = %w[carnage cargo].include?(name)
      path = rust ? "#{name}/points/src/lib.rs" : "tungsten/points.w"
      source = File.read(path).sub(/x \* [34] \+ \d+/, "score(x, x)")
      File.write(path, source)
      if rust
        _, report = invoke(name, "check", failure: true)
      else
        ENV["TUNGSTEN_CACHE_DIR"] = "#{work}/#{name}-cache"
        _, out, err = timed("tungsten", [name == "before" ? BEFORE : W, "--release", "-c", "report.w"], failure: true)
        report = out + err
      end
      raise report.inspect unless report.to_s.match?(/score|E0061/)
      warn "#{name} rejected bad arity"
    end
  end
  Dir.chdir("#{work}/carnage") { warn invoke("carnage", "status").last.slice("rss_mb", "driver_ready", "hot_runner_ready").inspect }
ensure
  system(TOOL, "stop", "-w", "#{work}/carnage/carnage", out: File::NULL)
end

return unless $PROGRAM_NAME == __FILE__

ENV.update("CARGO_NET_OFFLINE" => "true", "CARGO_TARGET_DIR" => nil)
puts ["fixture", "scenario", "tool", "mode", "median_ms", *(1..SAMPLES).map { |i| "ms#{i}" }].join("\t")
if ARGV == ["--cold"]
  # No warmup. Each command starts with a separate empty compiler cache,
  # Rust workspace and daemon. The OS page cache is not flushed.
  %w[first_check first_test].each do |scenario|
    results = Hash.new { |h, k| h[k] = [] }
    SAMPLES.times do |i|
      %w[before after carnage cargo].rotate(i).each do |name|
        Dir.mktmpdir("cold-") do |work|
          expected = "#{work}/expected"
          File.write(expected, "121")
          prepare(work, name, expected, false)
          ms, mode = measure_tool(work, name, scenario, 100, false)
          results[[name, mode]] << ms
        ensure
          system(TOOL, "stop", "-w", "#{work}/carnage/carnage", out: File::NULL) if name == "carnage"
        end
      end
    end
    results.each { |(name, mode), samples| row("oracle\t#{scenario}", name, mode, samples) }
  end
else
  fixtures = ARGV == ["--oracle"] ? [false] : [false, true]
  fixtures.each do |pure|
    Dir.mktmpdir("feedback-") { |work| series(work, pure) }
  end
end

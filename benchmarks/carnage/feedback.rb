# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"

ROOT = File.expand_path("../..", __dir__)
TOOL = ENV.fetch("CARNAGE", "#{ROOT}/build/carnage/tool/release/carnage")
W = "#{ROOT}/bin/tungsten"
SAMPLES = Integer(ENV.fetch("SAMPLES", "9"))
abort "Use an odd positive SAMPLES" unless SAMPLES.positive? && SAMPLES.odd?
TOOLS = %w[carnage cargo tungsten].freeze
IMPACTED = %w[verify_result verify_score verify_twice].freeze

# One source per crate, with two downstream callers. Both Rust workspaces
# are independent so Cargo cannot prime Carnage's target/ or vice versa.
def fixture(dir, expected)
  FileUtils.mkdir_p(dir)
  if dir == "tungsten"
    File.write("tungsten/points.w", <<~W)
      -> adjust(x) (i64) i64
        x * 3 + 100

      -> score(x) (i64) i64
        adjust(x)

      -> unrelated(x) (i64) i64
        x * 7
    W
    File.write("tungsten/scaled.w", "use points\n\n-> twice(x) (i64) i64\n  score(x) * 2\n")
    File.write("tungsten/report.w", "use scaled\n\n-> result(x) (i64) i64\n  twice(x) + 5\n")
    File.write("tungsten/test.w", <<~W)
      use report
      n = read_file("#{expected}").to_i() ## i64
      if score(7) != n
        << "wrong score"
        exit(1)
      exit(1) if twice(7) != n * 2
      exit(1) if result(7) != n * 2 + 5
      exit(1) if unrelated(7) != 49
      << result(7)
    W
    return
  end

  File.write("#{dir}/Cargo.toml", <<~TOML)
    [workspace]
    members = ["points", "scaled", "report"]
    resolver = "2"
  TOML
  sources = {
    "points" => [<<~RS, "score", "n"],
      fn adjust(x: i64) -> i64 { x * 3 + 100 }
      pub fn score(x: i64) -> i64 { adjust(x) }
      pub fn unrelated(x: i64) -> i64 { x * 7 }
    RS
    "scaled" => ["pub fn twice(x: i64) -> i64 { points::score(x) * 2 }", "twice", "n * 2"],
    "report" => ["pub fn result(x: i64) -> i64 { scaled::twice(x) + 5 }", "result", "n * 2 + 5"]
  }
  dep = nil
  sources.each do |name, (body, function, answer)|
    base = "#{dir}/#{name}"
    FileUtils.mkdir_p("#{base}/src")
    File.write("#{base}/Cargo.toml", <<~TOML)
      [package]
      name = "#{name}"
      version = "0.1.0"
      edition = "2024"
      [lib]
      doctest = false
      [dependencies]
      #{%Q(#{dep} = { path = "../#{dep}" }) if dep}
    TOML
    File.write("#{base}/src/lib.rs", <<~RS)
      #{body}
      #[cfg(test)]
      mod tests {
          use super::*;
          #[test]
          fn verify_#{function}() {
              let n: i64 = std::fs::read_to_string("#{expected}").unwrap().parse().unwrap();
              let actual = #{function}(7);
              assert_eq!(actual, #{answer});
          }
          #{'#[test] fn independent() { assert_eq!(unrelated(7), 49); }' unless dep}
      }
    RS
    dep = name
  end
end

def timed(dir, cmd, failure: false)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, err, status = Open3.capture3(*cmd, chdir: dir)
  ms = 1000 * (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start)
  raise "#{cmd} (#{status}): #{err} #{out}" unless status.exited? && status.success? == !failure

  [ms, out, err]
end

def invoke(tool, action, failure: false)
  cmd = case tool
        when "carnage" then [TOOL, action, "--json"]
        when "cargo" then ["cargo", action]
        when "tungsten"
          action == "check" ? [W, "--release", "-c", "report.w"] : [W, "--release", "test.w"]
        end
  ms, out, err = timed(tool, cmd, failure: failure)
  warn "#{tool} #{action} #{out} #{err}" if ENV["VERBOSE"]
  if tool == "carnage"
    report = JSON.parse(out)
    raise out if action != "status" && report.fetch("ok") != !failure
    [ms, report]
  else
    [ms, out + err]
  end
end

def edit(tool, value)
  path = tool == "tungsten" ? "tungsten/points.w" : "#{tool}/points/src/lib.rs"
  source = File.read(path)
  new_source = source.sub(/x \* 3 \+ \d+/, "x * 3 + #{value}")
  raise "unchanged edit" if source == new_source

  File.write(path, new_source)
end

def validate_test(tool, report, value, hot:)
  case tool
  when "carnage"
    passed = report.fetch("tests_passed").map { |f| f.split("::").last }.sort
    raise report.inspect unless passed == (hot ? IMPACTED : ["independent", *IMPACTED])
  when "cargo"
    raise report unless report.scan(/test tests::(\w+) \.\.\. ok/).flatten.sort == ["independent", *IMPACTED]
  when "tungsten"
    raise report unless report.strip == ((21 + value) * 2 + 5).to_s
  end
end

def negative_test
  TOOLS.each do |tool|
    edit(tool, 9999)
    _, report = invoke(tool, "test", failure: true)
    case tool
    when "carnage"
      raise report.inspect unless report.fetch("mode") == "daemon-hot-patch" &&
                                  report.fetch("tests_failed").map { |f| f.split("::").last }.sort == IMPACTED
    when "cargo" then raise report unless report.include?("verify_score ... FAILED")
    when "tungsten" then raise report unless report.include?("wrong score")
    end
    warn "#{tool} failed test as expected"
  end
end

def row(scenario, tool, mode, samples)
  raise "inconsistent mode: #{mode}" if samples.size != SAMPLES

  puts [scenario, tool, mode, samples.sort[samples.size / 2], *samples].join("\t")
end

# Two separate diagnostics. Neither is a native test build.
def controls
  expected = File.absolute_path("expected")
  fixture("tungsten", expected)
  cmd = [W, "run", "--release", "--interpret", "test.w"]
  tests = []
  probes = []
  (SAMPLES + 2).times do |i|
    value = 101 + i
    File.write(expected, (21 + value).to_s)
    edit("tungsten", value)
    ms, out, err = timed("tungsten", cmd)
    validate_test("tungsten", out + err, value, hot: false)
    tests << ms.round(3) if i >= 2
    next unless ENV["CARNAGE_DRIVER_BIN"]

    driver, version = timed(".", [ENV.fetch("CARNAGE_DRIVER_BIN"), "--version"])
    rustc, compiler = timed(".", ["rustc", "--version"])
    raise "mismatched Rust versions" unless version.strip == compiler.strip

    probes << (driver + rustc).round(3) if i >= 2
  end
  edit("tungsten", 9999)
  raise "failure not reported" unless timed("tungsten", cmd, failure: true)[1].include?("wrong score")

  row("test", "tungsten", "interpret", tests)
  row("versions", "driver+rustc", "--version", probes) unless probes.empty?
end

def run_feedback
  expected = File.absolute_path("expected")
  File.write(expected, "121")
  TOOLS.each { |tool| fixture(tool, expected) }
  TOOLS.each { |tool| validate_test(tool, invoke(tool, "test").last, 100, hot: false) }
  status = invoke("carnage", "status").last
  warn status.slice("driver_status", "driver_ready", "hot_runner_ready", "hot_runner_error").inspect
  raise "driver inactive" if ENV["CARNAGE_DRIVER_BIN"] && !status["driver_ready"]

  # Two untimed edits per scenario. Every timed edit has a distinct value.
  %w[test check unchanged check_then_test].each_with_index do |scenario, index|
    timings = Hash.new { |h, k| h[k] = [] }
    action = scenario == "test" ? "test" : "check"
    (SAMPLES + 2).times do |i|
      value = 101 + index * (SAMPLES + 2) + i
      File.write(expected, (21 + value).to_s) unless scenario == "unchanged"
      TOOLS.rotate(i).each do |tool|
        edit(tool, value) unless scenario == "unchanged"
        ms, report = invoke(tool, action)
        mode = "-"
        if tool == "carnage"
          mode = report.fetch("mode")
          if scenario == "unchanged"
            raise report.inspect unless mode == "daemon-no-change"
          else
            raise report.inspect unless report.fetch("changed_fns").any? { |f| f.end_with?("::adjust") }
            if action == "check"
              raise report.inspect unless report.fetch("skipped_rdeps").sort == %w[report scaled]
            end
          end
          internal = report.fetch("elapsed_ms")
        end
        if scenario == "check_then_test"
          test_ms, result = invoke(tool, "test")
          ms += test_ms
          if tool == "carnage"
            mode += "+" + result.fetch("mode")
            internal += result.fetch("elapsed_ms")
          end
          validate_test(tool, result, value, hot: false)
        elsif action == "test"
          validate_test(tool, report, value, hot: true)
        end
        next if i < 2

        timings[[tool, mode]] << ms.round(3)
        timings[["daemon", mode]] << internal.round(3) if tool == "carnage"
      end
    end
    timings.each { |(tool, mode), samples| row(scenario, tool, mode, samples) }
    negative_test if action == "test"
  end
  warn invoke("carnage", "status").last.slice("rss_mb", "clif_cache_hits", "clif_cache_misses").inspect
  # Reject an invalid call outside the timed series.
  TOOLS.each do |tool|
    edit(tool, "score(x, x)")
    _, report = invoke(tool, "check", failure: true)
    raise report.inspect unless report.to_s.match?(/score|E0061/)
    warn "#{tool} rejected bad arity"
  end
ensure
  system(TOOL, "stop", "-w", "carnage", out: File::NULL) if File.directory?("carnage")
end

return unless $PROGRAM_NAME == __FILE__

Dir.mktmpdir("feedback-") do |work|
  ENV.update("CARGO_NET_OFFLINE" => "true", "CARGO_TARGET_DIR" => nil,
             "CARNAGE_CACHE_DIR" => "#{work}/caches", "TUNGSTEN_CACHE_DIR" => "#{work}/compile")
  puts ["scenario", "tool", "mode", "median_ms", *(1..SAMPLES).map { |i| "ms#{i}" }].join("\t")
  Dir.chdir(work) { ARGV == ["--controls"] ? controls : run_feedback }
end

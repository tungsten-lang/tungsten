# frozen_string_literal: true

# Build in disposable checkouts. Vary the scheduler and network code
# while keeping the compiler, libraries and simulated lookup identical.
require "csv"
require "fileutils"
require "open3"
require "tmpdir"

previous = File.expand_path(ARGV.fetch(0))
current = File.expand_path("../../..", __dir__)
source = File.join(__dir__, "resolver.w")

Dir.mktmpdir("tungsten-resolver-") do |tmp|
  bins = {}
  %w[before after].each do |version|
    root = File.join(tmp, version)
    FileUtils.mkdir_p(File.join(root, "bits"))
    %w[bin compiler core data languages runtime Bitfile VERSION bits/tungsten-cinder].each do |path|
      FileUtils.cp_r(File.join(current, path), File.join(root, path))
    end
    if version == "before"
      %w[sched.w net_tls_zstd.w].each do |name|
        file = File.join("core/runtime", name)
        FileUtils.cp(File.join(previous, file), File.join(root, file))
      end
    end

    sys = File.join(root, "core/runtime/sys.w")
    code = File.read(sys)
    # Override the private wrapper, since the direct linker can bind
    # calls inside its runtime archive straight to the system resolver.
    code.sub!(/^(fn getaddrinfo\([^\n]+\n).*?(?=^fn freeaddrinfo\()/m) do
      "#{$1}  __sched_nanosleep_ns(0, 20_000_000)\n  -2\n\n"
    end or raise "missing resolver"
    File.write(sys, code)
    %w[cinder clang].each do |backend|
      env = { "TUNGSTEN_BACKEND" => backend, "TUNGSTEN_INCREMENTAL" => "0" }
      path = File.join(root, backend)
      system(env, "bin/tungsten", "--release", "-o", path, source, chdir: root, out: $stderr, exception: true)
      bins[[version, backend]] = path
    end
  end

  puts "round,version,backend,jobs,budget_ms,first_runnable_us,median_response_us,last_response_us"
  10.times do |i|
    bins.keys.rotate(i).each do |key|
      stdout, status = Open3.capture2(bins.fetch(key))
      rows = stdout.lines.map { |line| line.split.map { |v| Integer(v) } }
      raise stdout unless status.success? && rows.size == 39

      [[16, 0], [16, 3], [4, 0]].each do |count, budget|
        batch = rows.shift(count + 1)
        raise key.inspect unless batch.all? { |row| row[0, 2] == [count, budget] }
        idle, replies = batch.partition { |r| r[2].zero? }
        raise key.inspect unless idle.one? && replies.size == count
        times = replies.map(&:last).sort
        raise "delay missing" if budget.zero? && times.first < 20_000
        puts CSV.generate_line([i + 1, *key, count, budget, idle.first.last,
                                (times[count / 2 - 1] + times[count / 2]) / 2.0, times.last])
      end
    end
  end
end
